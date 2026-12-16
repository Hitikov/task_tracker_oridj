import 'dart:math';

import '../ai/llm_client.dart';
import '../ai/tool_registry.dart';
import '../http/api_exception.dart';
import '../models/agent_plan.dart';
import '../models/project.dart';
import '../models/status.dart';
import '../models/task.dart';
import '../repositories/agent_repository.dart';
import '../services/board_service.dart';
import '../services/project_service.dart';
import '../services/task_service.dart';

/// Maps domain exceptions that can escape agent operations to client-safe
/// API errors, or returns `null` when [error] is not one of them.
ApiException? mapAgentDomainError(Object error) {
  if (error is ValidationException) {
    return ApiException(
      400,
      'validation_error',
      'Некорректные данные запроса',
      details: <String, Object?>{'field': error.field},
    );
  }
  if (error is ForbiddenException) {
    return const ApiException(403, 'forbidden', 'Недостаточно прав');
  }
  if (error is NotFoundException) {
    return ApiException(404, error.code, error.message, details: error.details);
  }
  return null;
}

class AgentService {
  AgentService({
    required this.llmClient,
    required this.repository,
    required this.projectService,
    required this.taskService,
    required this.boardService,
  });

  static const Duration planTtl = Duration(minutes: 10);
  static const int maxHistoryMessages = 20;
  static const int maxMessageChars = 4000;
  static const int maxHistoryChars = 12000;

  final LlmClient llmClient;
  final AgentRepository repository;
  final ProjectService projectService;
  final TaskService taskService;
  final BoardService boardService;

  Future<AgentPlan> createPlan({
    required String userId,
    required String message,
    String? projectId,
    List<AgentChatMessage> history = const <AgentChatMessage>[],
  }) async {
    if (message.trim().isEmpty) {
      throw const ApiException(
        400,
        'validation_error',
        'Введите запрос для агента',
        details: <String, Object?>{'field': 'message'},
      );
    }

    final normalized = <AgentChatMessage>[];
    var total = 0;
    for (final entry in history) {
      if (entry.role != 'user' && entry.role != 'assistant') {
        continue;
      }
      final text = entry.content.trim();
      if (text.isEmpty) {
        continue;
      }
      final clipped = text.length > maxMessageChars
          ? text.substring(0, maxMessageChars)
          : text;
      total += clipped.length;
      if (total > maxHistoryChars) {
        break;
      }
      normalized.add(AgentChatMessage(role: entry.role, content: clipped));
    }
    final safeHistory = normalized.length > maxHistoryMessages
        ? normalized.sublist(normalized.length - maxHistoryMessages)
        : normalized;

    final projects = await projectService.listProjects(userId);
    if (projects.isEmpty) {
      throw const ApiException(
        400,
        'validation_error',
        'Сначала создайте проект — агент работает внутри проекта',
        details: <String, Object?>{'field': 'projectId'},
      );
    }
    final requestedProjectId = projectId?.trim();
    final project = requestedProjectId == null || requestedProjectId.isEmpty
        ? projects.first
        : projects.firstWhere(
            (item) =>
                item.id == requestedProjectId ||
                item.key == requestedProjectId.toUpperCase(),
            orElse: () => throw const ApiException(
              404,
              'project_not_found',
              'Проект не найден или недоступен',
            ),
          );

    final members = await projectService.listMembers(
      userId: userId,
      projectId: project.id,
    );
    final statuses = await taskService.listStatuses(
      userId: userId,
      projectId: project.id,
    );
    final types = await taskService.listTaskTypes(
      userId: userId,
      projectId: project.id,
    );
    final tasks = await taskService.listTasks(
      userId: userId,
      projectId: project.id,
    );

    final statusNames = <String, String>{
      for (final status in statuses) status.id: status.name,
    };
    final context = StringBuffer()
      ..writeln('Проект: ${project.name} (ключ ${project.key})')
      ..writeln('Участники: ${members.map((member) => member.name).join('; ')}')
      ..writeln(
        'Статусы: ${statuses.map((status) => '${status.name}${status.isDefault ? ' [основной]' : ''}').join('; ')}',
      )
      ..writeln('Типы задач: ${types.map((type) => type.name).join('; ')}');
    if (tasks.isEmpty) {
      context.writeln('Задач в проекте пока нет.');
    } else {
      for (final task in tasks.take(50)) {
        context.writeln(
          'Задача ${task.key}: ${task.title} '
          '(статус: ${statusNames[task.statusId] ?? 'неизвестен'}, приоритет: ${task.priority})',
        );
      }
    }

    final response = await llmClient.plan(
      message: message,
      context: context.toString(),
      tools: AgentTools.chatDefinitions(),
      history: safeHistory,
    );

    if (response.calls.isEmpty) {
      final reply = _sanitizeReply(response.content ?? '');
      if (reply.isEmpty) {
        throw const LlmInvalidResponseException(
          'Не удалось понять запрос. Попробуйте переформулировать.',
        );
      }
      return AgentPlan(
        id: _newId(),
        userId: userId,
        projectId: project.id,
        message: message.trim(),
        operations: const <AgentOperation>[],
        status: 'replied',
        expiresAt: DateTime.now().toUtc().add(planTtl),
        reply: reply,
      );
    }

    final operations = <AgentOperation>[];
    final replies = <String>[];
    for (final call in response.calls) {
      AgentTools.validate(call);
      if (call.name == AgentTools.listTasks) {
        replies.add(_tasksReply(call, tasks, statuses));
        continue;
      }
      if (call.name == AgentTools.listProjects) {
        replies.add(_projectsReply(projects));
        continue;
      }
      if (!AgentTools.writable.contains(call.name)) {
        continue;
      }
      operations.add(
        _resolve(
          call,
          projectId: project.id,
          projectKey: project.key,
          projectName: project.name,
          members: members.map((member) => member.toJson()).toList(),
          statuses: statuses.map((status) => status.toJson()).toList(),
          types: types.map((type) => type.toJson()).toList(),
          tasks: tasks.map((task) => task.toJson()).toList(),
        ),
      );
    }
    if (operations.isEmpty) {
      final reply = _sanitizeReply(replies.join('\n\n'));
      if (reply.trim().isEmpty) {
        throw const LlmInvalidResponseException(
          'Не удалось понять запрос. Уточните, какую задачу создать или изменить.',
        );
      }
      return AgentPlan(
        id: _newId(),
        userId: userId,
        projectId: project.id,
        message: message.trim(),
        operations: const <AgentOperation>[],
        status: 'replied',
        expiresAt: DateTime.now().toUtc().add(planTtl),
        reply: reply,
      );
    }

    final plan = AgentPlan(
      id: _newId(),
      userId: userId,
      projectId: project.id,
      message: message.trim(),
      operations: operations,
      status: 'pending',
      expiresAt: DateTime.now().toUtc().add(planTtl),
    );
    await repository.insertPlan(plan);
    return plan;
  }

  Future<AgentPlan> applyPlan({
    required String userId,
    required String planId,
    required bool confirm,
  }) async {
    if (!confirm) {
      throw const ApiException(
        400,
        'confirmation_required',
        'Подтвердите применение плана',
        details: <String, Object?>{'field': 'confirm'},
      );
    }
    final plan = await repository.findPlan(planId, userId);
    if (plan == null) {
      throw const ApiException(404, 'plan_not_found', 'План не найден');
    }
    if (plan.isApplied) {
      return plan;
    }
    if (plan.status != 'pending') {
      throw const ApiException(409, 'plan_conflict', 'План уже обработан');
    }
    if (plan.isExpired) {
      await repository.markPlan(planId, 'failed', null);
      throw const ApiException(
        409,
        'plan_expired',
        'Срок действия плана истёк. Создайте запрос заново',
      );
    }

    final projectId = plan.projectId;
    if (projectId == null) {
      throw const ApiException(400, 'validation_error', 'План без проекта');
    }
    await projectService.getProject(userId: userId, projectId: projectId);

    // Atomically claim the pending plan so two concurrent confirmations
    // cannot execute the same operations twice.
    if (!await repository.claimPlan(planId, userId)) {
      throw const ApiException(409, 'plan_conflict', 'План уже обработан');
    }

    final results = <Map<String, Object?>>[];
    try {
      for (final operation in plan.operations) {
        try {
          final entity = await _execute(userId, operation);
          results.add(<String, Object?>{
            'tool': operation.tool,
            'result': entity,
          });
          await repository.recordOperation(
            planId: plan.id,
            userId: userId,
            projectId: projectId,
            tool: operation.tool,
            taskId: _taskIdOf(operation) ?? _createdTaskId(entity),
            status: 'success',
          );
        } on Object catch (error) {
          final mapped = _mapError(error);
          await repository.recordOperation(
            planId: plan.id,
            userId: userId,
            projectId: projectId,
            tool: operation.tool,
            taskId: _taskIdOf(operation),
            status: 'failed',
            errorCode: mapped.code,
          );
          throw mapped;
        }
      }
    } on Object {
      // The plan was already claimed: mark it failed so a partial run is not
      // silently retried and applied twice.
      await repository.markPlan(planId, 'failed', null);
      rethrow;
    }

    await repository.saveResult(planId, results);
    return AgentPlan(
      id: plan.id,
      userId: plan.userId,
      projectId: plan.projectId,
      message: plan.message,
      operations: plan.operations,
      status: 'applied',
      expiresAt: plan.expiresAt,
      result: results,
    );
  }

  Future<Object?> _execute(String userId, AgentOperation operation) async {
    final args = operation.arguments;
    switch (operation.tool) {
      case AgentTools.createTask:
        final task = await taskService.createTask(
          userId: userId,
          projectId: _string(args, 'projectId'),
          title: _string(args, 'title'),
          kind: _string(args, 'kind'),
          typeId: _optional(args, 'typeId'),
          statusId: _optional(args, 'statusId') ?? '',
          priority: _optional(args, 'priority'),
          description: _optional(args, 'description'),
          assigneeId: _optional(args, 'assigneeId'),
          parentId: _optional(args, 'parentId'),
          dueDate: _date(_optional(args, 'dueDate')),
        );
        return task.toJson();
      case AgentTools.updateTask:
        final fields = <String, Object?>{};
        for (final field in AgentTools.taskFields) {
          final value = args[field];
          if (value != null) {
            fields[field] = field == 'dueDate' ? _date(value as String) : value;
          }
        }
        final task = await taskService.updateTask(
          userId: userId,
          taskId: _string(args, 'taskId'),
          fields: fields,
        );
        return task.toJson();
      case AgentTools.changeStatus:
        final task = await boardService.changeStatus(
          userId: userId,
          taskId: _string(args, 'taskId'),
          statusId: _string(args, 'statusId'),
        );
        return task.toJson();
      default:
        throw const ApiException(
          400,
          'validation_error',
          'Неизвестное действие',
        );
    }
  }

  String _sanitizeReply(String text) {
    const uuid =
        r'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}';
    return text.replaceAll(RegExp(uuid), '').trim();
  }

  String _projectsReply(List<Project> projects) {
    final buffer = StringBuffer('Доступные проекты (${projects.length}):');
    for (final project in projects) {
      buffer.writeln('\n${project.name} (ключ ${project.key})');
    }
    buffer.writeln(
      '\nЧтобы сменить проект, выберите его в списке в чате '
      'или назовите его по имени.',
    );
    return buffer.toString();
  }

  String _tasksReply(
    AgentToolCall call,
    List<Task> tasks,
    List<Status> statuses,
  ) {
    final filter = call.arguments['title'];
    final statusNames = <String, String>{
      for (final status in statuses) status.id: status.name,
    };
    var rows = tasks;
    if (filter is String && filter.trim().isNotEmpty) {
      final needle = filter.trim().toLowerCase();
      rows = rows
          .where((task) => task.title.toLowerCase().contains(needle))
          .toList();
    }
    if (rows.isEmpty) {
      return 'В проекте нет задач, подходящих под запрос.';
    }
    final buffer = StringBuffer('Задачи проекта (${rows.length}):');
    for (final task in rows.take(30)) {
      buffer.writeln(
        '\n${task.key} — ${task.title}; статус: '
        '${statusNames[task.statusId] ?? task.statusId}; приоритет: ${task.priority}',
      );
    }
    if (rows.length > 30) {
      buffer.writeln('\n… и ещё ${rows.length - 30} задач.');
    }
    return buffer.toString();
  }

  AgentOperation _resolve(
    AgentToolCall call, {
    required String projectId,
    required String projectKey,
    required String projectName,
    required List<Map<String, Object?>> members,
    required List<Map<String, Object?>> statuses,
    required List<Map<String, Object?>> types,
    required List<Map<String, Object?>> tasks,
  }) {
    final args = Map<String, Object?>.from(call.arguments);
    final preview = <String>[];

    if (args.containsKey('projectId')) {
      final value = _string(args, 'projectId').trim();
      if (value == projectId ||
          value.toUpperCase() == projectKey.toUpperCase() ||
          value.toLowerCase() == projectName.toLowerCase()) {
        args['projectId'] = projectId;
      } else {
        throw _badField('projectId');
      }
      preview.add('проект $projectName ($projectKey)');
    }
    if (args.containsKey('taskId')) {
      args['taskId'] = _resolveTask(_string(args, 'taskId'), tasks);
    }
    if (args.containsKey('parentId')) {
      args['parentId'] = _resolveTask(_string(args, 'parentId'), tasks);
    }
    if (args.containsKey('statusId')) {
      args['statusId'] = _resolveNamed(
        _string(args, 'statusId'),
        statuses,
        'id',
        'name',
        'statusId',
      );
    }
    if (args.containsKey('typeId')) {
      args['typeId'] = _resolveNamed(
        _string(args, 'typeId'),
        types,
        'id',
        'name',
        'typeId',
      );
    }
    if (args.containsKey('assigneeId')) {
      args['assigneeId'] = _resolveMember(_string(args, 'assigneeId'), members);
    }
    if (args.containsKey('dueDate')) {
      final date = _date(_string(args, 'dueDate'));
      if (date == null) {
        throw _badField('dueDate');
      }
      args['dueDate'] = date.toIso8601String().substring(0, 10);
    }

    final title = args['title'];
    if (title is String) {
      preview.add('«$title»');
    }
    final taskId = args['taskId'];
    if (taskId is String) {
      final taskKey = tasks
          .where((task) => task['id'] == taskId)
          .map((task) => task['key'])
          .firstWhere((value) => value != null, orElse: () => taskId);
      preview.add('задача $taskKey');
    }
    return AgentOperation(
      tool: call.name,
      arguments: args,
      preview: '${call.name}: ${preview.join(', ')}',
    );
  }

  String _resolveTask(String value, List<Map<String, Object?>> tasks) {
    for (final task in tasks) {
      if (task['id'] == value || task['key'] == value) {
        return task['id'] as String;
      }
    }
    throw _badField('taskId');
  }

  String _resolveNamed(
    String value,
    List<Map<String, Object?>> rows,
    String idField,
    String nameField,
    String field,
  ) {
    for (final row in rows) {
      if (row[idField] == value ||
          (row[nameField] is String &&
              (row[nameField] as String).toLowerCase() ==
                  value.toLowerCase())) {
        return row[idField] as String;
      }
    }
    throw _badField(field);
  }

  String _resolveMember(String value, List<Map<String, Object?>> members) {
    for (final member in members) {
      if (member['userId'] == value ||
          (member['name'] is String &&
              (member['name'] as String).toLowerCase() ==
                  value.toLowerCase()) ||
          (member['email'] is String &&
              (member['email'] as String).toLowerCase() ==
                  value.toLowerCase())) {
        return member['userId'] as String;
      }
    }
    throw _badField('assigneeId');
  }

  ApiException _badField(String field) => ApiException(
    400,
    'validation_error',
    'Модель указала неизвестный $field. Проверьте контекст проекта',
    details: <String, Object?>{'field': field},
  );

  ApiException _mapError(Object error) {
    if (error is ApiException) {
      return error;
    }
    return mapAgentDomainError(error) ??
        const ApiException(
          500,
          'internal_error',
          'Не удалось применить изменение агента',
        );
  }

  String _string(Map<String, Object?> args, String field) {
    final value = args[field];
    if (value is! String || value.trim().isEmpty) {
      throw _badField(field);
    }
    return value;
  }

  String? _optional(Map<String, Object?> args, String field) {
    final value = args[field];
    return value is String && value.isNotEmpty ? value : null;
  }

  DateTime? _date(Object? value) {
    if (value is! String || value.isEmpty) {
      return null;
    }
    return DateTime.tryParse(value);
  }

  String? _taskIdOf(AgentOperation operation) {
    final value = operation.arguments['taskId'];
    return value is String ? value : null;
  }

  String? _createdTaskId(Object? entity) {
    if (entity is Map<String, Object?>) {
      final id = entity['id'];
      return id is String ? id : null;
    }
    return null;
  }

  String _newId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }
}
