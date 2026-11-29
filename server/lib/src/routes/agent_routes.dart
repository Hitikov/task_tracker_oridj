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
      final plan = await service.createPlan(
        userId: user.id,
        message: message,
        projectId: projectId as String?,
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
          details: const <String, Object?>{'field': 'confirm'},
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
    throw error;
  }

  Response _unauthorized() =>
      errorResponse(401, 'unauthorized', 'Требуется аутентификация');
}
