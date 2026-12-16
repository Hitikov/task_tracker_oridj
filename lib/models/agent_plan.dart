final _internalIdPattern = RegExp(
  r'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}',
);

String _cleanText(String value) {
  if (!_internalIdPattern.hasMatch(value)) {
    return value;
  }
  return value
      .replaceAll(_internalIdPattern, '')
      .replaceAll(RegExp(r'\(\s*(?:id\s*)?\)', caseSensitive: false), '')
      .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
      .replaceAll(RegExp(r'\s+([,.;:!?])'), r'$1')
      .trim();
}

class AgentOperation {
  const AgentOperation({
    required this.tool,
    required this.arguments,
    required this.preview,
  });

  factory AgentOperation.fromJson(Map<String, dynamic> json) {
    final raw = json['arguments'];
    final tool = json['tool'] as String? ?? '';
    var preview = json['preview'] as String? ?? '';
    final prefix = tool.isEmpty ? '' : '$tool: ';
    if (prefix.isNotEmpty && preview.startsWith(prefix)) {
      preview = preview.substring(prefix.length);
    }
    return AgentOperation(
      tool: tool,
      arguments: raw is Map<String, dynamic>
          ? raw
          : raw is Map
              ? Map<String, dynamic>.from(raw)
              : <String, dynamic>{},
      preview: _cleanText(preview),
    );
  }

  final String tool;
  final Map<String, dynamic> arguments;
  final String preview;
}

class AgentChatMessage {
  const AgentChatMessage({required this.role, required this.content});

  factory AgentChatMessage.fromJson(Map<String, dynamic> json) {
    return AgentChatMessage(
      role: json['role'] as String? ?? 'user',
      content: json['content'] as String? ?? '',
    );
  }

  final String role;
  final String content;

  Map<String, String> toJson() => <String, String>{
        'role': role,
        'content': content,
      };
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
    this.reply,
  });

  factory AgentPlan.fromJson(Map<String, dynamic> json) {
    final rawOperations = json['operations'];
    final rawReply = json['reply'] as String?;
    return AgentPlan(
      planId: json['planId'] as String? ?? '',
      projectId: json['projectId'] as String?,
      message: json['message'] as String? ?? '',
      status: json['status'] as String? ?? 'pending',
      operations: rawOperations is List
          ? <AgentOperation>[
              for (final entry in rawOperations)
                if (entry is Map)
                  AgentOperation.fromJson(Map<String, dynamic>.from(entry)),
            ]
          : const <AgentOperation>[],
      expiresAt: DateTime.tryParse(json['expiresAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      result: json['result'],
      reply: rawReply == null ? null : _cleanText(rawReply),
    );
  }

  final String planId;
  final String? projectId;
  final String message;
  final String status;
  final List<AgentOperation> operations;
  final DateTime expiresAt;
  final Object? result;
  final String? reply;

  bool get isApplied => status == 'applied';

  bool get isReplied => status == 'replied';
}
