import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../api/api_error.dart';
import '../models/agent_plan.dart' show AgentChatMessage, AgentPlan;
import 'auth_providers.dart';
import 'tasks_providers.dart';

enum AgentMessageStatus { sending, sent, error }

enum AgentPlanStatus { pending, applying, applied, cancelled }

class AgentMessage {
  const AgentMessage({
    required this.id,
    required this.text,
    required this.isUser,
    this.plan,
    this.status = AgentMessageStatus.sent,
    this.planStatus = AgentPlanStatus.pending,
    this.time,
    this.retryText,
  });

  final String id;
  final String text;
  final bool isUser;
  final AgentPlan? plan;
  final AgentMessageStatus status;
  final AgentPlanStatus planStatus;
  final DateTime? time;
  final String? retryText;

  bool get error => status == AgentMessageStatus.error;
  bool get sending => status == AgentMessageStatus.sending;

  AgentMessage copyWith({
    String? text,
    AgentMessageStatus? status,
    AgentPlanStatus? planStatus,
    AgentPlan? plan,
    String? retryText,
  }) {
    return AgentMessage(
      id: id,
      text: text ?? this.text,
      isUser: isUser,
      plan: plan ?? this.plan,
      status: status ?? this.status,
      planStatus: planStatus ?? this.planStatus,
      time: time,
      retryText: retryText ?? this.retryText,
    );
  }
}

final agentChatProvider = AsyncNotifierProvider.family<AgentChatController,
    List<AgentMessage>, String>(
  AgentChatController.new,
);

class AgentChatController extends AsyncNotifier<List<AgentMessage>> {
  AgentChatController(this.projectId);

  final String projectId;
  static const Uuid _uuid = Uuid();

  @override
  Future<List<AgentMessage>> build() async => const <AgentMessage>[];

  List<AgentMessage> get _messages => state.value ?? const <AgentMessage>[];

  bool get isSending => _messages.any((message) => message.sending);

  bool get isApplying => _messages.any(
        (message) => message.planStatus == AgentPlanStatus.applying,
      );

  Future<void> send(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || isSending) {
      return;
    }
    final messageId = _uuid.v4();
    state = AsyncValue<List<AgentMessage>>.data([
      ..._messages,
      AgentMessage(
        id: messageId,
        text: trimmed,
        isUser: true,
        time: DateTime.now(),
      ),
    ]);
    await _request(trimmed, excludedMessageId: messageId);
  }

  Future<void> retry(AgentMessage failed) async {
    if (isSending || failed.retryText == null) {
      return;
    }
    final messages = _messages;
    final failedIndex =
        messages.indexWhere((message) => message.id == failed.id);
    final excludedId = failedIndex > 0 && messages[failedIndex - 1].isUser
        ? messages[failedIndex - 1].id
        : null;
    state = AsyncValue<List<AgentMessage>>.data(
      messages.where((message) => message.id != failed.id).toList(),
    );
    await _request(failed.retryText!, excludedMessageId: excludedId);
  }

  Future<void> _request(String text, {String? excludedMessageId}) async {
    final history = <AgentChatMessage>[
      for (final message in _messages)
        if (message.id != excludedMessageId &&
            !message.sending &&
            !message.error &&
            message.text.isNotEmpty)
          AgentChatMessage(
            role: message.isUser ? 'user' : 'assistant',
            content: message.text,
          ),
    ];
    final safeHistory =
        history.length > 20 ? history.sublist(history.length - 20) : history;
    final pendingId = _uuid.v4();
    state = AsyncValue<List<AgentMessage>>.data([
      ..._messages,
      AgentMessage(
        id: pendingId,
        text: '',
        isUser: false,
        status: AgentMessageStatus.sending,
        time: DateTime.now(),
      ),
    ]);

    try {
      final data = await ref.read(apiClientProvider).createAgentPlan(
            text,
            projectId: projectId,
            history: safeHistory,
          );
      final plan = AgentPlan.fromJson(data);
      final replied = plan.isReplied;
      state = AsyncValue<List<AgentMessage>>.data([
        for (final message in _messages)
          if (message.id == pendingId)
            AgentMessage(
              id: pendingId,
              text: replied
                  ? (plan.reply ?? 'Не удалось получить ответ.')
                  : 'Подготовил изменения. Подтвердите, чтобы сохранить.',
              isUser: false,
              plan: replied ? null : plan,
              time: DateTime.now(),
            )
          else
            message,
      ]);
    } catch (error) {
      state = AsyncValue<List<AgentMessage>>.data([
        for (final message in _messages)
          if (message.id == pendingId)
            AgentMessage(
              id: pendingId,
              text: _errorText(error),
              isUser: false,
              status: AgentMessageStatus.error,
              time: DateTime.now(),
              retryText: text,
            )
          else
            message,
      ]);
    }
  }

  Future<void> apply(AgentPlan plan) async {
    if (isApplying || !_canChangePlan(plan)) {
      return;
    }
    state = AsyncValue<List<AgentMessage>>.data([
      for (final message in _messages)
        if (message.plan?.planId == plan.planId)
          message.copyWith(planStatus: AgentPlanStatus.applying)
        else
          message,
    ]);
    try {
      final data =
          await ref.read(apiClientProvider).applyAgentPlan(plan.planId);
      final applied = AgentPlan.fromJson(data);
      ref.invalidate(tasksProvider(projectId));
      ref.invalidate(boardProvider(projectId));
      if (!_hasPlan(plan)) {
        return;
      }
      state = AsyncValue<List<AgentMessage>>.data([
        for (final message in _messages)
          if (message.plan?.planId == plan.planId)
            message.copyWith(planStatus: AgentPlanStatus.applied)
          else
            message,
        AgentMessage(
          id: _uuid.v4(),
          text: 'Готово: применено изменений — ${applied.operations.length}.',
          isUser: false,
          time: DateTime.now(),
        ),
      ]);
    } catch (error) {
      if (!_hasPlan(plan)) {
        return;
      }
      state = AsyncValue<List<AgentMessage>>.data([
        for (final message in _messages)
          if (message.plan?.planId == plan.planId)
            message.copyWith(planStatus: AgentPlanStatus.pending)
          else
            message,
        AgentMessage(
          id: _uuid.v4(),
          text: _errorText(error),
          isUser: false,
          status: AgentMessageStatus.error,
          time: DateTime.now(),
        ),
      ]);
    }
  }

  void cancel(AgentPlan plan) {
    if (!_canChangePlan(plan)) {
      return;
    }
    state = AsyncValue<List<AgentMessage>>.data([
      for (final message in _messages)
        if (message.plan?.planId == plan.planId)
          message.copyWith(planStatus: AgentPlanStatus.cancelled)
        else
          message,
      AgentMessage(
        id: _uuid.v4(),
        text: 'Изменения отменены.',
        isUser: false,
        time: DateTime.now(),
      ),
    ]);
  }

  bool _hasPlan(AgentPlan plan) =>
      _messages.any((message) => message.plan?.planId == plan.planId);

  bool _canChangePlan(AgentPlan plan) {
    if (plan.planId.isEmpty) {
      return false;
    }
    final matching =
        _messages.where((message) => message.plan?.planId == plan.planId);
    return matching.isNotEmpty &&
        matching.every(
          (message) => message.planStatus == AgentPlanStatus.pending,
        );
  }

  void clear() => state = const AsyncValue<List<AgentMessage>>.data([]);

  String _errorText(Object error) {
    if (error is ApiException) {
      return error.message;
    }
    return 'Ошибка сети. Проверьте соединение и попробуйте снова.';
  }
}
