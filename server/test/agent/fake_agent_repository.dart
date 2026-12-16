import 'package:arij_server/src/models/agent_plan.dart';
import 'package:arij_server/src/repositories/agent_repository.dart';

class FakeAgentRepository implements AgentRepository {
  final Map<String, AgentPlan> plans = <String, AgentPlan>{};
  final List<Map<String, Object?>> operations = <Map<String, Object?>>[];

  @override
  Future<void> insertPlan(AgentPlan plan) async {
    plans[plan.id] = plan;
  }

  @override
  Future<AgentPlan?> findPlan(String planId, String userId) async {
    final plan = plans[planId];
    if (plan == null || plan.userId != userId) {
      return null;
    }
    return plan;
  }

  @override
  Future<void> markPlan(String planId, String status, Object? result) async {
    final plan = plans[planId];
    if (plan == null) {
      return;
    }
    plans[planId] = AgentPlan(
      id: plan.id,
      userId: plan.userId,
      projectId: plan.projectId,
      message: plan.message,
      operations: plan.operations,
      status: status,
      expiresAt: plan.expiresAt,
      result: result,
    );
  }

  @override
  Future<bool> claimPlan(String planId, String userId) async {
    final plan = plans[planId];
    if (plan == null || plan.userId != userId || plan.status != 'pending') {
      return false;
    }
    plans[planId] = AgentPlan(
      id: plan.id,
      userId: plan.userId,
      projectId: plan.projectId,
      message: plan.message,
      operations: plan.operations,
      status: 'applied',
      expiresAt: plan.expiresAt,
      result: plan.result,
    );
    return true;
  }

  @override
  Future<void> saveResult(String planId, Object? result) async {
    final plan = plans[planId];
    if (plan == null) {
      return;
    }
    plans[planId] = AgentPlan(
      id: plan.id,
      userId: plan.userId,
      projectId: plan.projectId,
      message: plan.message,
      operations: plan.operations,
      status: plan.status,
      expiresAt: plan.expiresAt,
      result: result,
    );
  }

  @override
  Future<void> recordOperation({
    required String planId,
    required String userId,
    String? projectId,
    required String tool,
    String? taskId,
    required String status,
    String? errorCode,
  }) async {
    operations.add(<String, Object?>{
      'planId': planId,
      'userId': userId,
      'projectId': projectId,
      'tool': tool,
      'taskId': taskId,
      'status': status,
      'errorCode': errorCode,
    });
  }
}
