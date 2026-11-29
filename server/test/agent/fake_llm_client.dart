import 'package:arij_server/src/ai/llm_client.dart';

class FakeLlmClient implements LlmClient {
  FakeLlmClient(this.calls);

  final List<AgentToolCall> calls;

  String lastMessage = '';
  String lastContext = '';
  Exception? error;

  @override
  Future<List<AgentToolCall>> plan({
    required String message,
    required String context,
    required List<Map<String, Object?>> tools,
  }) async {
    final failure = error;
    if (failure != null) {
      throw failure;
    }
    lastMessage = message;
    lastContext = context;
    return calls;
  }
}
