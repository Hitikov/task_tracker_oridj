import 'package:arij_server/src/ai/llm_client.dart';
import 'package:arij_server/src/http/api_exception.dart';
import 'package:arij_server/src/models/agent_plan.dart';
import 'package:arij_server/src/services/agent_service.dart';
import 'package:arij_server/src/services/board_service.dart';
import 'package:arij_server/src/services/project_service.dart';
import 'package:arij_server/src/services/task_service.dart';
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
  late FakeProjectRepository projectRepository;
  late FakeTaskRepository taskRepository;
  late FakeBoardRepository boardRepository;
  late FakeAgentRepository agentRepository;
  late FakeLlmClient llm;
  late AgentService service;
  late String userId;
  late String projectId;

  setUp(() async {
    users = FakeUserRepository();
    projectRepository = FakeProjectRepository(users);
    final projects = ProjectService(repository: projectRepository);
    taskRepository = FakeTaskRepository();
    final tasks = TaskService(repository: taskRepository);
    boardRepository = FakeBoardRepository();
    final board = BoardService(repository: boardRepository);
    agentRepository = FakeAgentRepository();
    llm = FakeLlmClient(<AgentToolCall>[]);
    service = AgentService(
      llmClient: llm,
      repository: agentRepository,
      projectService: projects,
      taskService: tasks,
      boardService: board,
    );

    final record = await users.create(
      email: 'lead@example.com',
      name: 'Lead',
      passwordHash: 'hash',
    );
    userId = record.user.id;
    final project = await projects.createProject(
      userId: userId,
      key: 'ARIJ',
      name: 'Arij',
      description: 'Тестовый проект',
    );
    projectId = project.id;

    for (final repository in <Object>[taskRepository, boardRepository]) {
      if (repository is FakeTaskRepository) {
        repository.seedProject(id: projectId, key: 'ARIJ', ownerId: userId);
        repository.seedTaskType(
          id: typeId,
          projectId: projectId,
          name: 'feature',
        );
        repository.seedStatus(
          id: statusId,
          projectId: projectId,
          name: 'To Do',
          key: 'todo',
          position: 1,
          isDefault: true,
        );
      }
      if (repository is FakeBoardRepository) {
        repository.seedProject(id: projectId, key: 'ARIJ', ownerId: userId);
        repository.seedStatus(
          id: statusId,
          projectId: projectId,
          name: 'To Do',
          key: 'todo',
          position: 1,
          isDefault: true,
        );
      }
    }
  });

  test('createPlan resolves names to ids without writing tasks', () async {
    llm.calls.addAll(<AgentToolCall>[
      const AgentToolCall(
        name: 'create_task',
        arguments: <String, Object?>{
          'projectId': 'ARIJ',
          'kind': 'task',
          'title': 'Исправить вход',
          'statusId': 'To Do',
          'typeId': 'feature',
        },
      ),
    ]);

    final plan = await service.createPlan(
      userId: userId,
      message: 'Создай задачу «Исправить вход» в статусе To Do',
    );

    expect(plan.status, 'pending');
    expect(plan.operations, hasLength(1));
    expect(plan.operations.first.arguments['projectId'], projectId);
    expect(plan.operations.first.arguments['statusId'], statusId);
    expect(plan.operations.first.arguments['typeId'], typeId);
    expect((await taskRepository.findTasks(projectId: projectId)), isEmpty);
  });

  test('applyPlan creates a task and records audit once', () async {
    llm.calls.addAll(<AgentToolCall>[
      const AgentToolCall(
        name: 'create_task',
        arguments: <String, Object?>{
          'projectId': 'ARIJ',
          'kind': 'task',
          'title': 'Исправить вход',
        },
      ),
    ]);
    final plan = await service.createPlan(
      userId: userId,
      message: 'Создай задачу «Исправить вход»',
    );

    final applied = await service.applyPlan(
      userId: userId,
      planId: plan.id,
      confirm: true,
    );

    expect(applied.status, 'applied');
    expect(
      (await taskRepository.findTasks(projectId: projectId)),
      hasLength(1),
    );
    expect(agentRepository.operations, hasLength(1));
    expect(agentRepository.operations.first['status'], 'success');

    final repeated = await service.applyPlan(
      userId: userId,
      planId: plan.id,
      confirm: true,
    );
    expect(repeated.status, 'applied');
    expect(agentRepository.operations, hasLength(1));
  });

  test('requires explicit confirmation and rejects invented ids', () async {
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
    final plan = await service.createPlan(
      userId: userId,
      message: 'Создай задачу',
    );

    await expectLater(
      service.applyPlan(userId: userId, planId: plan.id, confirm: false),
      throwsA(isA<ApiException>()),
    );

    llm.calls.clear();
    llm.calls.addAll(<AgentToolCall>[
      const AgentToolCall(
        name: 'create_task',
        arguments: <String, Object?>{
          'projectId': 'ARIJ',
          'kind': 'task',
          'title': 'Задача',
          'statusId': 'invented-status',
        },
      ),
    ]);
    await expectLater(
      service.createPlan(userId: userId, message: 'Ещё задача'),
      throwsA(isA<ApiException>()),
    );
  });

  test('createPlan trims projectId before resolving the project', () async {
    llm.calls.addAll(<AgentToolCall>[
      const AgentToolCall(
        name: 'create_task',
        arguments: <String, Object?>{
          'projectId': ' ARIJ ',
          'kind': 'task',
          'title': 'Задача',
        },
      ),
    ]);

    final plan = await service.createPlan(
      userId: userId,
      message: 'Создай задачу',
      projectId: ' ARIJ ',
    );

    expect(plan.projectId, projectId);
    expect(plan.operations.single.arguments['projectId'], projectId);
  });

  test('createPlan rejects a project owned by another user', () async {
    final other = await users.create(
      email: 'other@example.com',
      name: 'Other',
      passwordHash: 'hash',
    );
    final projects = ProjectService(repository: projectRepository);
    await projects.createProject(
      userId: other.user.id,
      key: 'OTHER',
      name: 'Other project',
    );

    await expectLater(
      service.createPlan(
        userId: other.user.id,
        message: 'Создай задачу',
        projectId: projectId,
      ),
      throwsA(
        isA<ApiException>().having((error) => error.statusCode, 'status', 404),
      ),
    );
  });

  test('applyPlan is not accessible to another user', () async {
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
    final plan = await service.createPlan(
      userId: userId,
      message: 'Создай задачу',
    );
    final other = await users.create(
      email: 'other2@example.com',
      name: 'Other',
      passwordHash: 'hash',
    );

    await expectLater(
      service.applyPlan(userId: other.user.id, planId: plan.id, confirm: true),
      throwsA(
        isA<ApiException>().having((error) => error.statusCode, 'status', 404),
      ),
    );
    expect(await taskRepository.findTasks(projectId: projectId), isEmpty);
  });

  test('concurrent apply executes the plan exactly once', () async {
    llm.calls.addAll(<AgentToolCall>[
      const AgentToolCall(
        name: 'create_task',
        arguments: <String, Object?>{
          'projectId': 'ARIJ',
          'kind': 'task',
          'title': 'Одна задача',
        },
      ),
    ]);
    final plan = await service.createPlan(
      userId: userId,
      message: 'Создай задачу',
    );

    final outcomes = await Future.wait(<Future<String>>[
      for (var index = 0; index < 2; index++)
        service
            .applyPlan(userId: userId, planId: plan.id, confirm: true)
            .then((_) => 'ok', onError: (Object _) => 'conflict'),
    ]);

    expect(outcomes.where((outcome) => outcome == 'ok'), hasLength(1));
    expect(outcomes.where((outcome) => outcome == 'conflict'), hasLength(1));
    expect(await taskRepository.findTasks(projectId: projectId), hasLength(1));
    expect(agentRepository.operations, hasLength(1));
  });

  test('failed apply marks the plan failed and blocks retries', () async {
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
    final created = await service.createPlan(
      userId: userId,
      message: 'Создай задачу',
    );
    agentRepository.plans[created.id] = AgentPlan(
      id: created.id,
      userId: created.userId,
      projectId: created.projectId,
      message: created.message,
      operations: const <AgentOperation>[
        AgentOperation(tool: 'drop_database', arguments: {}, preview: ''),
      ],
      status: 'pending',
      expiresAt: created.expiresAt,
    );

    await expectLater(
      service.applyPlan(userId: userId, planId: created.id, confirm: true),
      throwsA(isA<ApiException>()),
    );
    expect(agentRepository.plans[created.id]!.status, 'failed');
    expect(agentRepository.operations.single['status'], 'failed');

    await expectLater(
      service.applyPlan(userId: userId, planId: created.id, confirm: true),
      throwsA(isA<ApiException>()),
    );
    expect(agentRepository.operations, hasLength(1));
    expect(await taskRepository.findTasks(projectId: projectId), isEmpty);
  });
}
