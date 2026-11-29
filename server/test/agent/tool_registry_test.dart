import 'package:arij_server/src/ai/llm_client.dart';
import 'package:arij_server/src/ai/tool_registry.dart';
import 'package:arij_server/src/http/api_exception.dart';
import 'package:test/test.dart';

void main() {
  test('definitions expose six tools with strict schemas', () {
    final definitions = AgentTools.definitions();
    expect(definitions, hasLength(6));
    for (final definition in definitions) {
      final function = definition['function'] as Map;
      final parameters = function['parameters'] as Map;
      expect(parameters['additionalProperties'], isFalse);
      expect(parameters['type'], 'object');
    }
  });

  test('delete_task is not exposed', () {
    final names = AgentTools.definitions()
        .map((tool) => (tool['function'] as Map)['name'])
        .toList();
    expect(names, isNot(contains('delete_task')));
  });

  test('rejects unknown tool', () {
    expect(
      () => AgentTools.validate(
        const AgentToolCall(name: 'drop_database', arguments: {}),
      ),
      throwsA(isA<LlmInvalidResponseException>()),
    );
  });

  test('rejects invented field', () {
    expect(
      () => AgentTools.validate(
        const AgentToolCall(
          name: 'update_task',
          arguments: {'taskId': 'x', 'reporterId': 'y'},
        ),
      ),
      throwsA(isA<ApiException>()),
    );
  });

  test('update_task needs at least one editable field', () {
    expect(
      () => AgentTools.validate(
        const AgentToolCall(
          name: 'update_task',
          arguments: {'taskId': 'x'},
        ),
      ),
      throwsA(isA<LlmInvalidResponseException>()),
    );
  });

  test('create_task requires kind, title and projectId', () {
    expect(
      () => AgentTools.validate(
        const AgentToolCall(
          name: 'create_task',
          arguments: {'kind': 'task', 'title': 'T'},
        ),
      ),
      throwsA(isA<ApiException>()),
    );
  });
}
