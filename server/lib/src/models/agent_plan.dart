class AgentOperation {
  const AgentOperation({
    required this.tool,
    required this.arguments,
    required this.preview,
  });

  factory AgentOperation.fromJson(Map<String, Object?> json) {
    final rawArguments = json['arguments'];
    return AgentOperation(
      tool: json['tool'] as String? ?? '',
      arguments: rawArguments is Map<String, Object?>
          ? rawArguments
          : rawArguments is Map
          ? Map<String, Object?>.from(rawArguments)
          : <String, Object?>{},
      preview: json['preview'] as String? ?? '',
    );
  }

  final String tool;
  final Map<String, Object?> arguments;

  /// Описание изменения для пользователя: «было → стало».
  final String preview;

  Map<String, Object?> toJson() => <String, Object?>{
    'tool': tool,
    'arguments': arguments,
    'preview': preview,
  };
}

class AgentPlan {
  const AgentPlan({
    required this.id,
    required this.userId,
    required this.projectId,
    required this.message,
    required this.operations,
    required this.status,
    required this.expiresAt,
    this.result,
    this.reply,
  });

  final String id;
  final String userId;
  final String? projectId;
  final String message;
  final List<AgentOperation> operations;
  final String status;
  final DateTime expiresAt;
  final Object? result;
  final String? reply;

  bool get isApplied => status == 'applied';

  bool get isReplied => status == 'replied';

  bool get isExpired => DateTime.now().toUtc().isAfter(expiresAt);

  Map<String, Object?> toJson() => <String, Object?>{
    'planId': id,
    'projectId': projectId,
    'message': message,
    'status': status,
    'operations': operations.map((operation) => operation.toJson()).toList(),
    'expiresAt': expiresAt.toIso8601String(),
    'result': result,
    'reply': reply,
  };
}
