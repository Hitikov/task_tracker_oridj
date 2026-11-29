import 'package:arij_server/src/ai/llm_client.dart';
import 'package:arij_server/src/http/api_exception.dart';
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
}
