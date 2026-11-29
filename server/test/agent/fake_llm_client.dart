import 'package:arij_server/src/ai/llm_client.dart';

class FakeLlmClient implements LlmClient {
  FakeLlmClient(this.calls, {this.content});

  final List<AgentToolCall> calls;
  final String? content;

  String lastMessage = '';
  String lastContext = '';
  List<AgentChatMessage> lastHistory = const <AgentChatMessage>[];
  Exception? error;

  @override
  Future<AgentLlmResponse> plan({
    required String message,
    required String context,
    required List<Map<String, Object?>> tools,
    List<AgentChatMessage> history = const <AgentChatMessage>[],
  }) async {
    final failure = error;
    if (failure != null) {
      throw failure;
    }
    lastMessage = message;
    lastContext = context;
    lastHistory = history;
    return AgentLlmResponse(content: content, calls: calls);
  }
}
