import 'dart:convert';

import 'package:arij_server/src/ai/llm_client.dart';
import 'package:arij_server/src/middleware/auth_middleware.dart';
import 'package:arij_server/src/models/user.dart';
import 'package:arij_server/src/routes/agent_routes.dart';
import 'package:arij_server/src/services/agent_service.dart';
import 'package:arij_server/src/services/board_service.dart';
import 'package:arij_server/src/services/project_service.dart';
import 'package:arij_server/src/services/task_service.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import '../auth/fake_user_repository.dart';
import '../kanban/fake_board_repository.dart';
import '../projects/fake_project_repository.dart';
import '../tasks/fake_task_repository.dart';
import 'fake_agent_repository.dart';
import 'fake_llm_client.dart';

void main() {
  const typeId = 'type-00000000-0000-4000-8000-000000000300';
  const statusId = 'status-00000000-0000-4000-8000-000000000400';

  late FakeUserRepository users;
  late ProjectService projects;
  late FakeTaskRepository taskRepository;
  late FakeAgentRepository agentRepository;
  late FakeLlmClient llm;
  late AgentRoutes routes;
  late User owner;
  late User member;
  late String projectId;

  setUp(() async {
    users = FakeUserRepository();
    final projectRepository = FakeProjectRepository(users);
    projects = ProjectService(repository: projectRepository);
    taskRepository = FakeTaskRepository();
    final tasks = TaskService(repository: taskRepository);
    final boardRepository = FakeBoardRepository();
    final board = BoardService(repository: boardRepository);
    agentRepository = FakeAgentRepository();
    llm = FakeLlmClient(<AgentToolCall>[]);
    final service = AgentService(
      llmClient: llm,
      repository: agentRepository,
      projectService: projects,
      taskService: tasks,
      boardService: board,
    );
    routes = AgentRoutes(service);

    owner = (await users.create(
      email: 'lead@example.com',
      name: 'Lead',
      passwordHash: 'hash',
    )).user;
    member = (await users.create(
      email: 'member@example.com',
      name: 'Member',
      passwordHash: 'hash',
    )).user;
    final project = await projects.createProject(
      userId: owner.id,
      key: 'ARIJ',
      name: 'Arij',
    );
    projectId = project.id;
    await projects.addMember(
      userId: owner.id,
      projectId: projectId,
      email: member.email,
    );

    taskRepository
      ..seedProject(
        id: projectId,
        key: 'ARIJ',
        ownerId: owner.id,
        memberIds: <String>[member.id],
      )
      ..seedTaskType(id: typeId, projectId: projectId, name: 'feature')
      ..seedStatus(
        id: statusId,
        projectId: projectId,
        name: 'To Do',
        key: 'todo',
        position: 1,
        isDefault: true,
      );
    boardRepository
      ..seedProject(
        id: projectId,
        key: 'ARIJ',
        ownerId: owner.id,
        memberIds: <String>[member.id],
      )
      ..seedStatus(
        id: statusId,
        projectId: projectId,
        name: 'To Do',
        key: 'todo',
        position: 1,
        isDefault: true,
      );
  });

  Future<Response> send(
    Handler handler,
    String method,
    String path, {
    Object? body,
    User? user,
    Map<String, String>? pathParams,
  }) async {
    final headers = <String, String>{};
    if (body != null) {
      headers['content-type'] = 'application/json; charset=utf-8';
    }
    final context = <String, Object>{};
    if (user != null) {
      context[authenticatedUserContextKey] = user;
    }
    if (pathParams != null) {
      context['shelf_router/params'] = pathParams;
    }
    return handler(
      Request(
        method,
        Uri.parse('http://localhost$path'),
        headers: headers,
        body: body == null ? null : (body is String ? body : jsonEncode(body)),
        context: context,
      ),
    );
  }

  Future<Map<String, dynamic>> json(Response response) async =>
      jsonDecode(await response.readAsString()) as Map<String, dynamic>;

  Map<String, dynamic> errorOf(Map<String, dynamic> body) =>
      body['error'] as Map<String, dynamic>;

  void enqueueCreateTask() {
    llm.calls.addAll(<AgentToolCall>[
      const AgentToolCall(
        name: 'create_task',
        arguments: <String, Object?>{
          'projectId': 'ARIJ',
          'kind': 'task',
          'title': 'Задача',
        },
      ),
    ]);
  }

  group('POST /api/v1/agent/plans (createPlan)', () {
    test('creates a pending plan → 201', () async {
      enqueueCreateTask();
      final response = await send(
        routes.createPlan,
        'POST',
        '/api/v1/agent/plans',
        user: owner,
        body: const <String, Object?>{'message': 'Создай задачу'},
      );
      expect(response.statusCode, 201);
      final plan = await json(response);
      expect(plan['status'], 'pending');
      expect(plan['planId'], isA<String>());
    });

    test('missing message → 400 validation_error', () async {
      final response = await send(
        routes.createPlan,
        'POST',
        '/api/v1/agent/plans',
        user: owner,
        body: const <String, Object?>{},
      );
      expect(response.statusCode, 400);
      final error = errorOf(await json(response));
      expect(error['code'], 'validation_error');
      expect(error['details'], <String, Object?>{'field': 'message'});
    });

    test('LLM unavailable → 503 llm_unavailable', () async {
      llm.error = const LlmUnavailableException('offline');
      final response = await send(
        routes.createPlan,
        'POST',
        '/api/v1/agent/plans',
        user: owner,
        body: const <String, Object?>{'message': 'Создай задачу'},
      );
      expect(response.statusCode, 503);
      expect(errorOf(await json(response))['code'], 'llm_unavailable');
    });

    test('LLM invalid response → 400 llm_invalid_response', () async {
      llm.error = const LlmInvalidResponseException('garbage');
      final response = await send(
        routes.createPlan,
        'POST',
        '/api/v1/agent/plans',
        user: owner,
        body: const <String, Object?>{'message': 'Создай задачу'},
      );
      expect(response.statusCode, 400);
      expect(errorOf(await json(response))['code'], 'llm_invalid_response');
    });

    test('another user\'s projectId → 404 project_not_found', () async {
      final outsider = (await users.create(
        email: 'outsider@example.com',
        name: 'Outsider',
        passwordHash: 'hash',
      )).user;
      await projects.createProject(
        userId: outsider.id,
        key: 'OTHER',
        name: 'Other project',
      );
      final response = await send(
        routes.createPlan,
        'POST',
        '/api/v1/agent/plans',
        user: outsider,
        body: <String, Object?>{
          'message': 'Создай задачу',
          'projectId': projectId,
        },
      );
      expect(response.statusCode, 404);
      expect(errorOf(await json(response))['code'], 'project_not_found');
    });
  });

  group('POST /api/v1/agent/plans/{id}/apply (applyPlan)', () {
    test('another user cannot apply someone else\'s plan → 404', () async {
      enqueueCreateTask();
      final created = await send(
        routes.createPlan,
        'POST',
        '/api/v1/agent/plans',
        user: owner,
        body: const <String, Object?>{'message': 'Создай задачу'},
      );
      final planId = (await json(created))['planId'] as String;

      final response = await send(
        routes.applyPlan,
        'POST',
        '/api/v1/agent/plans/$planId/apply',
        user: member,
        pathParams: <String, String>{'id': planId},
        body: const <String, Object?>{'confirm': true},
      );
      expect(response.statusCode, 404);
      expect(errorOf(await json(response))['code'], 'plan_not_found');
      expect(await taskRepository.findTasks(projectId: projectId), isEmpty);
    });

    test('removed member gets 403 forbidden, not 500', () async {
      enqueueCreateTask();
      final created = await send(
        routes.createPlan,
        'POST',
        '/api/v1/agent/plans',
        user: member,
        body: const <String, Object?>{'message': 'Создай задачу'},
      );
      expect(created.statusCode, 201);
      final planId = (await json(created))['planId'] as String;

      await projects.removeMember(
        userId: owner.id,
        projectId: projectId,
        userIdToRemove: member.id,
      );

      final response = await send(
        routes.applyPlan,
        'POST',
        '/api/v1/agent/plans/$planId/apply',
        user: member,
        pathParams: <String, String>{'id': planId},
        body: const <String, Object?>{'confirm': true},
      );
      expect(response.statusCode, 403);
      expect(errorOf(await json(response))['code'], 'forbidden');
      expect(await taskRepository.findTasks(projectId: projectId), isEmpty);
    });

    test('missing confirm → 400 validation_error', () async {
      final response = await send(
        routes.applyPlan,
        'POST',
        '/api/v1/agent/plans/00000000-0000-4000-8000-000000000000/apply',
        user: owner,
        pathParams: <String, String>{
          'id': '00000000-0000-4000-8000-000000000000',
        },
        body: const <String, Object?>{},
      );
      expect(response.statusCode, 400);
      final error = errorOf(await json(response));
      expect(error['code'], 'validation_error');
      expect(error['details'], <String, Object?>{'field': 'confirm'});
    });
  });
}
