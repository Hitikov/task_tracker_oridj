class AgentOperation {
  const AgentOperation({
    required this.tool,
    required this.arguments,
    required this.preview,
  });

  factory AgentOperation.fromJson(Map<String, dynamic> json) {
    final raw = json['arguments'];
    return AgentOperation(
      tool: json['tool'] as String? ?? '',
      arguments: raw is Map<String, dynamic>
          ? raw
          : raw is Map
              ? Map<String, dynamic>.from(raw)
              : <String, dynamic>{},
      preview: json['preview'] as String? ?? '',
    );
  }

  final String tool;
  final Map<String, dynamic> arguments;
  final String preview;
}

class AgentPlan {
  const AgentPlan({
    required this.planId,
    required this.message,
    required this.status,
    required this.operations,
    required this.expiresAt,
    this.projectId,
    this.result,
  });

  factory AgentPlan.fromJson(Map<String, dynamic> json) {
    final rawOperations = json['operations'];
    return AgentPlan(
      planId: json['planId'] as String? ?? '',
      projectId: json['projectId'] as String?,
      message: json['message'] as String? ?? '',
      status: json['status'] as String? ?? 'pending',
      operations: rawOperations is List
          ? <AgentOperation>[
              for (final entry in rawOperations)
                if (entry is Map<String, dynamic>)
                  AgentOperation.fromJson(entry),
            ]
          : const <AgentOperation>[],
      expiresAt: DateTime.tryParse(json['expiresAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      result: json['result'],
    );
  }

  final String planId;
  final String? projectId;
  final String message;
  final String status;
  final List<AgentOperation> operations;
  final DateTime expiresAt;
  final Object? result;

  bool get isApplied => status == 'applied';
}
