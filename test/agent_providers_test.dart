import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:task_tracker_oridj/models/agent_plan.dart';
import 'package:task_tracker_oridj/state/agent_providers.dart';
import 'package:task_tracker_oridj/state/auth_providers.dart';

import 'fakes.dart';

void main() {
  const planJson = <String, dynamic>{
    'planId': 'plan-1',
    'projectId': 'proj-1',
    'message': 'Создай задачу',
    'status': 'pending',
    'expiresAt': '2099-01-01T00:00:00.000Z',
    'operations': <dynamic>[
      <String, dynamic>{
        'tool': 'create_task',
        'arguments': <String, dynamic>{'title': 'Тест'},
        'preview': 'create_task: «Тест»',
      },
    ],
  };

  test('preview keeps the plan pending and apply posts confirm', () async {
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
    final container = ProviderContainer(
      overrides: [apiClientProvider.overrideWithValue(api)],
    );
    addTearDown(container.dispose);

    final controller =
        container.read(agentControllerProvider('proj-1').notifier);
    await controller.preview('Создай задачу');

    var plan = container.read(agentControllerProvider('proj-1')).value;
    expect(plan, isA<AgentPlan>());
    expect(plan!.status, 'pending');
    expect(plan.operations, hasLength(1));

    await controller.apply();
    plan = container.read(agentControllerProvider('proj-1')).value;
    expect(plan!.status, 'applied');
    expect(
      api.calls.map((call) => call.path),
      contains('/api/v1/agent/plans/plan-1/apply'),
    );
  });
}
