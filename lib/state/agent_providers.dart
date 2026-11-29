import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/agent_plan.dart';
import 'auth_providers.dart';
import 'tasks_providers.dart';

final agentControllerProvider =
    AsyncNotifierProvider.family<AgentController, AgentPlan?, String>(
      AgentController.new,
    );

class AgentController extends AsyncNotifier<AgentPlan?> {
  AgentController(this.projectId);

  final String projectId;

  @override
  Future<AgentPlan?> build() async => null;

  Future<void> preview(String message) async {
    state = const AsyncValue<AgentPlan?>.loading();
    try {
      final data = await ref.read(apiClientProvider).createAgentPlan(
        message,
        projectId: projectId,
      );
      state = AsyncValue<AgentPlan?>.data(AgentPlan.fromJson(data));
    } catch (error, stackTrace) {
      state = AsyncValue<AgentPlan?>.error(error, stackTrace);
    }
  }

  Future<void> apply() async {
    final plan = state.value;
    if (plan == null || plan.planId.isEmpty) {
      return;
    }
    state = const AsyncValue<AgentPlan?>.loading();
    try {
      final data = await ref
          .read(apiClientProvider)
          .applyAgentPlan(plan.planId);
      state = AsyncValue<AgentPlan?>.data(AgentPlan.fromJson(data));
      ref.invalidate(tasksProvider(projectId));
      ref.invalidate(boardProvider(projectId));
    } catch (error, stackTrace) {
      state = AsyncValue<AgentPlan?>.error(error, stackTrace);
    }
  }

  void reset() {
    state = const AsyncValue<AgentPlan?>.data(null);
  }
}
