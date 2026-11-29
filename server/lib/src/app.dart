import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

import 'ai/llm_client.dart';
import 'config/app_config.dart';
import 'db/database.dart';
import 'http/cors_middleware.dart';
import 'http/error_handler.dart';
import 'http/json_response.dart';
import 'http/request_id.dart';
import 'http/request_logging.dart';
import 'middleware/auth_middleware.dart';
import 'repositories/agent_repository.dart';
import 'repositories/board_repository.dart';
import 'repositories/project_repository.dart';
import 'repositories/task_repository.dart';
import 'repositories/user_repository.dart';
import 'routes/agent_routes.dart';
import 'routes/auth_routes.dart';
import 'routes/board_routes.dart';
import 'routes/health_routes.dart';
import 'routes/project_routes.dart';
import 'routes/task_routes.dart';
import 'services/agent_service.dart';
import 'services/auth_service.dart';
import 'services/board_service.dart';
import 'services/project_service.dart';
import 'services/task_service.dart';

/// Builds the HTTP handler for the Arij API.
///
/// The pipeline order is significant:
/// 1. request id — available to logging and error handling;
/// 2. request logging — records the final status and duration;
/// 3. CORS — adds headers to success and error responses;
/// 4. error handling — converts exceptions into the JSON error envelope;
/// 5. router.
///
/// Auth routes are always connected (stage 1). The projects stream mounts
/// more routes later; [AuthRoutes] is the boundary for auth-specific paths.
///
/// [userRepository]/[jwtSecret] exist for tests: when omitted, production
/// wiring is lazy — [AppConfig] is loaded from the environment only when an
/// auth route is actually hit, so `GET /health` keeps working without env
/// or a database.
Handler buildHandler({
  UserRepository? userRepository,
  String? jwtSecret,
  AppConfig? config,
  LlmClient? llmClient,
  AgentRepository? agentRepository,
  AgentService? agentService,
}) {
  late final AppConfig resolvedConfig =
      config ?? AppConfig.fromEnvironment(Platform.environment);
  late final Database database = Database(resolvedConfig);
  late final UserRepository repository =
      userRepository ?? PostgresUserRepository(database);
  late final AuthService authService = AuthService(
    repository: repository,
    jwtSecret: jwtSecret ?? resolvedConfig.jwtSecret,
  );
  late final ProjectRepository projectRepository = PostgresProjectRepository(
    database,
  );
  late final ProjectService projectService = ProjectService(
    repository: projectRepository,
  );
  late final ProjectRoutes projectRoutes = ProjectRoutes(projectService);
  late final TaskRepository taskRepository = PostgresTaskRepository(database);
  late final TaskService taskService = TaskService(repository: taskRepository);
  late final TaskRoutes taskRoutes = TaskRoutes(taskService);
  late final BoardService boardService = BoardService(
    repository: TaskBackedBoardRepository(taskRepository, database),
  );
  late final BoardRoutes boardRoutes = BoardRoutes(boardService);
  late final AgentRoutes? agentRoutes =
      resolvedConfig.aiEnabled
          ? AgentRoutes(
              agentService ??
                  AgentService(
                    llmClient:
                        llmClient ?? GemmaLlmClient(resolvedConfig),
                    repository:
                        agentRepository ?? PostgresAgentRepository(database),
                    projectService: projectService,
                    taskService: taskService,
                    boardService: boardService,
                  ),
            )
          : null;
  late final Middleware projectAuth = authMiddleware(
    jwtSecret: jwtSecret ?? resolvedConfig.jwtSecret,
    repository: repository,
  );
  // Routes are wrapped in closures: `AuthRoutes(authService)` must not
  // evaluate the lazy service, otherwise `GET /health` in tests would
  // require a configured environment.
  final router =
      Router(
          notFoundHandler: (Request request) => errorResponse(
            404,
            'not_found',
            'Маршрут не найден',
            details: <String, Object?>{'path': request.requestedUri.path},
          ),
        )
        ..get('/health', healthHandler)
        ..all('/health', _methodNotAllowed(const <String>['GET']))
        ..post(
          '/api/v1/auth/register',
          (Request request) => AuthRoutes(authService).register(request),
        )
        ..post(
          '/api/v1/auth/login',
          (Request request) => AuthRoutes(authService).login(request),
        )
        ..get(
          '/api/v1/auth/me',
          (Request request) => AuthRoutes(authService).me(request),
        )
        ..get(
          '/api/v1/projects',
          (Request request) => projectAuth(projectRoutes.list)(request),
        )
        ..post(
          '/api/v1/projects',
          (Request request) => projectAuth(projectRoutes.create)(request),
        )
        ..get(
          '/api/v1/projects/<id>',
          (Request request) => projectAuth(projectRoutes.getById)(request),
        )
        ..patch(
          '/api/v1/projects/<id>',
          (Request request) => projectAuth(projectRoutes.update)(request),
        )
        ..delete(
          '/api/v1/projects/<id>',
          (Request request) => projectAuth(projectRoutes.delete)(request),
        )
        ..get(
          '/api/v1/projects/<id>/members',
          (Request request) => projectAuth(projectRoutes.listMembers)(request),
        )
        ..post(
          '/api/v1/projects/<id>/members',
          (Request request) => projectAuth(projectRoutes.addMember)(request),
        )
        ..delete(
          '/api/v1/projects/<id>/members/<userId>',
          (Request request) => projectAuth(projectRoutes.removeMember)(request),
        )
        ..get(
          '/api/v1/projects/<id>/tasks',
          (Request request) => projectAuth(taskRoutes.list)(request),
        )
        ..post(
          '/api/v1/projects/<id>/tasks',
          (Request request) => projectAuth(taskRoutes.create)(request),
        )
        ..get(
          '/api/v1/tasks/<id>',
          (Request request) => projectAuth(taskRoutes.getById)(request),
        )
        ..patch(
          '/api/v1/tasks/<id>',
          (Request request) => projectAuth(taskRoutes.update)(request),
        )
        ..delete(
          '/api/v1/tasks/<id>',
          (Request request) => projectAuth(taskRoutes.delete)(request),
        )
        ..get(
          '/api/v1/projects/<id>/task-types',
          (Request request) => projectAuth(taskRoutes.listTypes)(request),
        )
        ..get(
          '/api/v1/projects/<id>/statuses',
          (Request request) => projectAuth(taskRoutes.listStatuses)(request),
        )
        ..patch(
          '/api/v1/tasks/<id>/status',
          (Request request) => projectAuth(boardRoutes.changeStatus)(request),
        )
        ..get(
          '/api/v1/tasks/<id>/history',
          (Request request) =>
              projectAuth(boardRoutes.getStatusHistory)(request),
        )
        ..get(
          '/api/v1/projects/<id>/board',
          (Request request) => projectAuth(boardRoutes.getBoard)(request),
        );

  final agent = agentRoutes;
  if (agent != null) {
    router
      ..post(
        '/api/v1/agent/plans',
        (Request request) => projectAuth(agent.createPlan)(request),
      )
      ..post(
        '/api/v1/agent/plans/<id>/apply',
        (Request request) => projectAuth(agent.applyPlan)(request),
      );
  }

  return const Pipeline()
      .addMiddleware(requestId())
      .addMiddleware(requestLogging())
      .addMiddleware(corsMiddleware())
      .addMiddleware(errorHandler())
      .addHandler(router.call);
}

Handler _methodNotAllowed(List<String> allowedMethods) {
  return (Request request) => errorResponse(
    405,
    'method_not_allowed',
    'Метод ${request.method} не поддерживается для этого маршрута',
    details: <String, Object?>{
      'method': request.method,
      'allowedMethods': allowedMethods,
    },
    headers: <String, String>{'allow': allowedMethods.join(', ')},
  );
}
