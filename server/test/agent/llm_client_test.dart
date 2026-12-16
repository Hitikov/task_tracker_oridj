import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:arij_server/src/ai/llm_client.dart';
import 'package:arij_server/src/config/app_config.dart';
import 'package:test/test.dart';

AppConfig _config({required int port, int timeoutMs = 2000}) => AppConfig(
  host: '127.0.0.1',
  port: port,
  dbHost: 'localhost',
  dbPort: 5432,
  dbName: 'db',
  dbUser: 'user',
  dbPassword: 'pass',
  jwtSecret: '01234567890123456789012345678901',
  aiEnabled: true,
  gemmaBaseUrl: 'http://127.0.0.1:$port/v1',
  gemmaModel: 'model',
  gemmaApiKey: '',
  gemmaTimeoutMs: timeoutMs,
);

void main() {
  test('throws LlmUnavailableException when the body stalls', () async {
    final gate = Completer<void>();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final response = request.response;
      response.headers.contentType = ContentType.json;
      response.write('{"choices":[');
      await response.flush();
      await gate.future;
      await response.close();
    });
    final client = HttpClient();
    final llm = GemmaLlmClient(
      _config(port: server.port, timeoutMs: 200),
      client: client,
    );
    try {
      await expectLater(
        llm.plan(message: 'hi', context: 'ctx', tools: const []),
        throwsA(isA<LlmUnavailableException>()),
      );
    } finally {
      if (!gate.isCompleted) {
        gate.complete();
      }
      client.close(force: true);
      await server.close(force: true);
    }
  });

  test('non-string content yields LlmInvalidResponseException', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode(<String, Object?>{
          'choices': <Object?>[
            <String, Object?>{
              'finish_reason': 'stop',
              'message': <String, Object?>{'content': 123},
            },
          ],
        }),
      );
      await request.response.close();
    });
    final client = HttpClient();
    final llm = GemmaLlmClient(_config(port: server.port), client: client);
    try {
      await expectLater(
        llm.plan(message: 'hi', context: 'ctx', tools: const []),
        throwsA(isA<LlmInvalidResponseException>()),
      );
    } finally {
      client.close(force: true);
      await server.close(force: true);
    }
  });

  test('parses tool call arguments', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode(<String, Object?>{
          'choices': <Object?>[
            <String, Object?>{
              'finish_reason': 'tool_calls',
              'message': <String, Object?>{
                'content': null,
                'tool_calls': <Object?>[
                  <String, Object?>{
                    'function': <String, Object?>{
                      'name': 'create_task',
                      'arguments': '{"title":"T"}',
                    },
                  },
                ],
              },
            },
          ],
        }),
      );
      await request.response.close();
    });
    final client = HttpClient();
    final llm = GemmaLlmClient(_config(port: server.port), client: client);
    try {
      final response = await llm.plan(
        message: 'hi',
        context: 'ctx',
        tools: const [],
      );
      expect(response.calls, hasLength(1));
      expect(response.calls.single.name, 'create_task');
      expect(response.calls.single.arguments['title'], 'T');
    } finally {
      client.close(force: true);
      await server.close(force: true);
    }
  });
}
