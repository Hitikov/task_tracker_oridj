import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';

import '../config/app_config.dart';
import 'prompts.dart';

final Logger _log = Logger('arij.ai.llm');

class AgentToolCall {
  const AgentToolCall({required this.name, required this.arguments});

  final String name;
  final Map<String, Object?> arguments;
}

class AgentChatMessage {
  const AgentChatMessage({required this.role, required this.content});

  final String role;
  final String content;
}

class AgentLlmResponse {
  const AgentLlmResponse({this.content, this.calls = const <AgentToolCall>[]});

  final String? content;
  final List<AgentToolCall> calls;
}

abstract interface class LlmClient {
  Future<AgentLlmResponse> plan({
    required String message,
    required String context,
    required List<Map<String, Object?>> tools,
    List<AgentChatMessage> history = const <AgentChatMessage>[],
  });
}

class LlmUnavailableException implements Exception {
  const LlmUnavailableException(this.message);

  final String message;

  @override
  String toString() => 'LlmUnavailableException: $message';
}

class LlmInvalidResponseException implements Exception {
  const LlmInvalidResponseException(this.message);

  final String message;

  @override
  String toString() => 'LlmInvalidResponseException: $message';
}

class GemmaLlmClient implements LlmClient {
  GemmaLlmClient(this._config, {HttpClient? client})
    : _client = client ?? HttpClient();

  final AppConfig _config;
  final HttpClient _client;

  @override
  Future<AgentLlmResponse> plan({
    required String message,
    required String context,
    required List<Map<String, Object?>> tools,
    List<AgentChatMessage> history = const <AgentChatMessage>[],
  }) async {
    final uri = Uri.parse(
      '${_config.gemmaBaseUrl.replaceAll(RegExp(r'/+$'), '')}/chat/completions',
    );
    final body = <String, Object?>{
      'model': _config.gemmaModel,
      'messages': <Map<String, Object?>>[
        <String, Object?>{
          'role': 'system',
          'content': ArijPrompts.system(context),
        },
        for (final entry in history)
          <String, Object?>{'role': entry.role, 'content': entry.content},
        <String, Object?>{'role': 'user', 'content': message},
      ],
      'tools': tools,
      'tool_choice': 'auto',
      'temperature': 0,
      'max_tokens': 4096,
    };

    final timeout = Duration(milliseconds: _config.gemmaTimeoutMs);

    HttpClientRequest request;
    try {
      request = await _client.postUrl(uri).timeout(timeout);
    } on TimeoutException {
      throw const LlmUnavailableException(
        'Локальная модель не ответила вовремя. Повторите запрос.',
      );
    } on Object catch (_) {
      throw const LlmUnavailableException(
        'Не удалось подключиться к локальной модели. Проверьте, что LM Studio '
        'запущена и сервер OpenAI-совместимого API включён.',
      );
    }
    request.headers.set('content-type', 'application/json; charset=utf-8');
    if (_config.gemmaApiKey.isNotEmpty) {
      request.headers.set('authorization', 'Bearer ${_config.gemmaApiKey}');
    }
    request.add(utf8.encode(jsonEncode(body)));

    HttpClientResponse response;
    try {
      response = await request.close().timeout(timeout);
    } on TimeoutException {
      request.abort();
      throw const LlmUnavailableException(
        'Локальная модель не ответила вовремя. Повторите запрос.',
      );
    } on Object catch (_) {
      throw const LlmUnavailableException(
        'Ошибка связи с локальной моделью. Проверьте настройки GEMMA_BASE_URL.',
      );
    }

    String text;
    try {
      text = await utf8.decoder.bind(response).join().timeout(timeout);
    } on TimeoutException {
      throw const LlmUnavailableException(
        'Локальная модель не ответила вовремя. Повторите запрос.',
      );
    } on Object catch (_) {
      throw const LlmUnavailableException(
        'Ошибка чтения ответа локальной модели.',
      );
    }
    if (response.statusCode != 200) {
      throw const LlmUnavailableException(
        'Локальная модель вернула ошибку. Проверьте имя модели в GEMMA_MODEL.',
      );
    }

    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      decoded = null;
    }
    if (decoded is! Map<String, Object?>) {
      throw const LlmInvalidResponseException(
        'Модель вернула ответ в неожидаемом формате.',
      );
    }
    final choices = decoded['choices'];
    if (choices is! List || choices.isEmpty || choices.first is! Map) {
      throw const LlmInvalidResponseException('Модель вернула пустой ответ.');
    }
    final messagePart = (choices.first as Map)['message'];
    if (messagePart is! Map) {
      throw const LlmInvalidResponseException(
        'Модель вернула ответ без сообщения.',
      );
    }
    final rawCalls = messagePart['tool_calls'];
    final names = <String>[];
    if (rawCalls is List) {
      for (final entry in rawCalls) {
        if (entry is Map && entry['function'] is Map) {
          final name = (entry['function'] as Map)['name'];
          if (name is String) {
            names.add(name);
          }
        }
      }
    }
    final calls = rawCalls is List ? rawCalls : const <Object>[];
    final rawContent = messagePart['content'];
    final content = rawContent is String && rawContent.trim().isNotEmpty
        ? rawContent.trim()
        : null;
    _log.info(
      'LLM ответ: finish=${(choices.first as Map)['finish_reason']}, '
      'tool_calls=$names, contentLen=${content?.length ?? 0}',
    );
    if (calls.isEmpty && content == null) {
      throw const LlmInvalidResponseException(
        'Модель вернула пустой ответ. Попробуйте переформулировать запрос.',
      );
    }

    final result = <AgentToolCall>[];
    for (final entry in calls) {
      if (entry is! Map) {
        continue;
      }
      final function = entry['function'];
      if (function is! Map) {
        continue;
      }
      final name = function['name'];
      final rawArguments = function['arguments'];
      if (name is! String || rawArguments is! String) {
        throw const LlmInvalidResponseException(
          'Модель вернула некорректный вызов инструмента.',
        );
      }
      Object? parsed;
      try {
        parsed = jsonDecode(rawArguments);
      } on FormatException {
        parsed = null;
      }
      if (parsed is! Map<String, Object?>) {
        parsed = parsed is Map
            ? Map<String, Object?>.from(parsed)
            : <String, Object?>{};
      }
      result.add(AgentToolCall(name: name, arguments: parsed));
    }
    return AgentLlmResponse(content: content, calls: result);
  }
}
