import 'package:flutter_test/flutter_test.dart';
import 'package:task_tracker_oridj/models/agent_plan.dart';

void main() {
  test('AgentOperation.fromJson strips tool prefix from preview', () {
    final operation = AgentOperation.fromJson(<String, dynamic>{
      'tool': 'create_task',
      'preview': 'create_task: Создать задачу',
      'arguments': <String, dynamic>{},
    });

    expect(operation.tool, 'create_task');
    expect(operation.preview, 'Создать задачу');
  });

  test('AgentPlan.fromJson cleans internal UUID from reply', () {
    final plan = AgentPlan.fromJson(<String, dynamic>{
      'planId': 'plan-1',
      'status': 'replied',
      'operations': <dynamic>[],
      'reply': 'Готово (550e8400-e29b-41d4-a716-446655440000)',
    });

    expect(plan.reply, 'Готово');
  });
}
