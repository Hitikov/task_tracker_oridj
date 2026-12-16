import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

import '../ai/llm_client.dart';
import '../http/api_exception.dart';
import '../http/json_body.dart';
import '../http/json_response.dart';
import '../middleware/auth_middleware.dart';
import '../services/agent_service.dart';

class AgentRoutes {
  const AgentRoutes(this.service);

  final AgentService service;

  Future<Response> createPlan(Request request) async {
    final user = authenticatedUser(request);
    if (user == null) {
      return _unauthorized();
    }
    try {
      final body = await readJsonBody(request);
      final message = body['message'];
      if (message is! String || message.trim().isEmpty) {
        throw const ApiException(
          400,
          'validation_error',
          'Введите запрос для агента',
          details: <String, Object?>{'field': 'message'},
        );
      }
      final projectId = body['projectId'];
      if (projectId != null && projectId is! String) {
        throw const ApiException(
          400,
          'validation_error',
          'Некорректный идентификатор проекта',
          details: <String, Object?>{'field': 'projectId'},
        );
      }
      final rawHistory = body['history'];
      if (rawHistory != null && rawHistory is! List) {
        throw const ApiException(
          400,
          'validation_error',
          'Некорректная история диалога',
          details: <String, Object?>{'field': 'history'},
        );
      }
      final history = <AgentChatMessage>[];
      final rawList = rawHistory is List ? rawHistory : const <Object>[];
      for (final entry in rawList) {
        if (entry is! Map ||
            (entry['role'] != 'user' && entry['role'] != 'assistant') ||
            entry['content'] is! String ||
            (entry['content'] as String).trim().isEmpty) {
          throw const ApiException(
            400,
            'validation_error',
            'Некорректное сообщение в истории',
            details: <String, Object?>{'field': 'history'},
          );
        }
        history.add(
          AgentChatMessage(
            role: entry['role'] as String,
            content: (entry['content'] as String).trim(),
          ),
        );
      }
      final plan = await service.createPlan(
        userId: user.id,
        message: message,
        projectId: projectId as String?,
        history: history,
      );
      return jsonResponse(plan.toJson(), statusCode: 201);
    } on Object catch (error) {
      return _errorResponse(error);
    }
  }

  Future<Response> applyPlan(Request request) async {
    final user = authenticatedUser(request);
    if (user == null) {
      return _unauthorized();
    }
    final planId = request.params['id'];
    if (planId == null || planId.isEmpty) {
      return errorResponse(
        400,
        'validation_error',
        'Некорректный идентификатор плана',
        details: const <String, Object?>{'field': 'planId'},
      );
    }
    try {
      final body = await readJsonBody(request);
      final confirm = body['confirm'];
      if (confirm is! bool) {
        throw const ApiException(
          400,
          'validation_error',
          'Подтвердите применение плана',
          details: <String, Object?>{'field': 'confirm'},
        );
      }
      final plan = await service.applyPlan(
        userId: user.id,
        planId: planId,
        confirm: confirm,
      );
      return jsonResponse(plan.toJson());
    } on Object catch (error) {
      return _errorResponse(error);
    }
  }

  Response _errorResponse(Object error) {
    if (error is ApiException) {
      return errorResponse(
        error.statusCode,
        error.code,
        error.message,
        details: error.details,
      );
    }
    if (error is LlmUnavailableException) {
      return errorResponse(503, 'llm_unavailable', error.message);
    }
    if (error is LlmInvalidResponseException) {
      return errorResponse(400, 'llm_invalid_response', error.message);
    }
    final mapped = mapAgentDomainError(error);
    if (mapped != null) {
      return errorResponse(
        mapped.statusCode,
        mapped.code,
        mapped.message,
        details: mapped.details,
      );
    }
    throw error;
  }

  Response _unauthorized() =>
      errorResponse(401, 'unauthorized', 'Требуется аутентификация');
}
