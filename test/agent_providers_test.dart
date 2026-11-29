import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:task_tracker_oridj/state/agent_providers.dart';
import 'package:task_tracker_oridj/state/auth_providers.dart';

import 'fakes.dart';

const replyJson = <String, dynamic>{
  'planId': 'plan-reply',
  'projectId': 'proj-1',
  'message': 'Что делает агент?',
  'status': 'replied',
  'reply': 'Агент отвечает на вопросы и меняет задачи.',
  'operations': <dynamic>[],
  'expiresAt': '2099-01-01T00:00:00.000Z',
};

const planJson = <String, dynamic>{
  'planId': 'plan-1',
  'projectId': 'proj-1',
  'message': 'Создай задачу Тест',
  'status': 'pending',
  'operations': <dynamic>[
    <String, dynamic>{
      'tool': 'create_task',
      'arguments': <String, dynamic>{'title': 'Тест'},
      'preview': 'create_task: «Тест»',
    },
  ],
  'expiresAt': '2099-01-01T00:00:00.000Z',
};

ProviderContainer containerFor(FakeApiClient api) {
  return ProviderContainer(
    overrides: [apiClientProvider.overrideWithValue(api)],
  );
}

void main() {
  test('sent question gets a text reply', () async {
    final api = FakeApiClient(
      postHandler: (path, body) async => replyJson,
    );
    final container = containerFor(api);
    addTearDown(container.dispose);

    await container.read(agentChatProvider('proj-1').future);
    final controller = container.read(agentChatProvider('proj-1').notifier);
    await controller.send('Что делает агент?');

    final messages = container.read(agentChatProvider('proj-1')).value!;
    expect(messages, hasLength(2));
    expect(messages.first.isUser, isTrue);
    expect(messages.last.isUser, isFalse);
    expect(messages.last.text, 'Агент отвечает на вопросы и меняет задачи.');
    expect(messages.last.plan, isNull);
  });

  test('proposed changes are applied after confirmation', () async {
    final api = FakeApiClient(
      postHandler: (path, body) async {
        if (path == '/api/v1/agent/plans') {
          return planJson;
        }
        return <String, dynamic>{
          ...planJson,
          'status': 'applied',
          'result': <dynamic>[],
        };
      },
    );
    final container = containerFor(api);
    addTearDown(container.dispose);

    await container.read(agentChatProvider('proj-1').future);
    final controller = container.read(agentChatProvider('proj-1').notifier);
    await controller.send('Создай задачу Тест');
    var messages = container.read(agentChatProvider('proj-1')).value!;
    expect(messages.last.plan, isNotNull);

    await controller.apply(messages.last.plan!);
    messages = container.read(agentChatProvider('proj-1')).value!;
    expect(messages, hasLength(3));
    expect(messages.last.text, contains('Готово'));
    expect(
      api.calls.map((call) => call.path),
      contains('/api/v1/agent/plans/plan-1/apply'),
    );
  });
}
