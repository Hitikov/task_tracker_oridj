import '../http/api_exception.dart';
import 'llm_client.dart';

class AgentTools {
  static const String listProjects = 'list_projects';
  static const String listMetadata = 'list_project_metadata';
  static const String listTasks = 'list_project_tasks';
  static const String createTask = 'create_task';
  static const String updateTask = 'update_task';
  static const String changeStatus = 'change_task_status';

  static const List<String> writable = <String>[
    createTask,
    updateTask,
    changeStatus,
  ];

  static const Set<String> taskFields = <String>{
    'title',
    'description',
    'kind',
    'typeId',
    'statusId',
    'priority',
    'assigneeId',
    'parentId',
    'dueDate',
  };

  static List<Map<String, Object?>> definitions() => <Map<String, Object?>>[
    _tool(
      listProjects,
      'Список проектов, доступных пользователю',
      <String, Object?>{},
      const <String>[],
    ),
    _tool(
      listMetadata,
      'Участники, типы и статусы проекта. Вернуть перед созданием или изменением задачи.',
      <String, Object?>{'projectId': _string('Идентификатор или ключ проекта')},
      const <String>['projectId'],
    ),
    _tool(
      listTasks,
      'Задачи проекта с ключами ARIJ-N и текущими полями',
      <String, Object?>{
        'projectId': _string('Идентификатор или ключ проекта'),
        'title': _string('Подстрока названия'),
      },
      const <String>['projectId'],
    ),
    _tool(
      createTask,
      'Создать задачу в проекте. Использовать только идентификаторы из контекста.',
      <String, Object?>{
        'projectId': _string('Идентификатор или ключ проекта'),
        'kind': _enum('epic, task или subtask', <String>[
          'epic',
          'task',
          'subtask',
        ]),
        'title': _string('Название задачи от 1 до 200 символов'),
        'typeId': _string('Идентификатор типа из контекста'),
        'statusId': _string('Идентификатор статуса из контекста'),
        'priority': _enum('low, medium, high или critical', <String>[
          'low',
          'medium',
          'high',
          'critical',
        ]),
        'description': _string('Описание до 5000 символов'),
        'assigneeId': _string('Идентификатор участника из контекста'),
        'parentId': _string('Идентификатор задачи-родителя из контекста'),
        'dueDate': _string('Дата в формате YYYY-MM-DD'),
      },
      const <String>['projectId', 'kind', 'title'],
    ),
    _tool(
      updateTask,
      'Изменить поля существующей задачи',
      <String, Object?>{
        'taskId': _string('Идентификатор или ключ задачи ARIJ-N'),
        'kind': _enum('epic, task или subtask', <String>[
          'epic',
          'task',
          'subtask',
        ]),
        'title': _string('Новое название'),
        'description': _string('Новое описание'),
        'typeId': _string('Идентификатор типа из контекста'),
        'statusId': _string('Идентификатор статуса из контекста'),
        'priority': _enum('low, medium, high или critical', <String>[
          'low',
          'medium',
          'high',
          'critical',
        ]),
        'assigneeId': _string('Идентификатор участника из контекста'),
        'parentId': _string('Идентификатор задачи-родителя из контекста'),
        'dueDate': _string('Дата в формате YYYY-MM-DD'),
      },
      const <String>['taskId'],
    ),
    _tool(
      changeStatus,
      'Перевести задачу в другой статус проекта',
      <String, Object?>{
        'taskId': _string('Идентификатор или ключ задачи ARIJ-N'),
        'statusId': _string('Идентификатор статуса из контекста'),
      },
      const <String>['taskId', 'statusId'],
    ),
  ];

  static List<Map<String, Object?>> chatDefinitions() {
    return definitions()
        .where(
          (tool) =>
              writable.contains((tool['function'] as Map)['name'] as String) ||
              (tool['function'] as Map)['name'] == listTasks ||
              (tool['function'] as Map)['name'] == listProjects,
        )
        .toList();
  }

  static List<Map<String, Object?>> writableDefinitions() {
    return definitions()
        .where(
          (tool) =>
              writable.contains((tool['function'] as Map)['name'] as String),
        )
        .toList();
  }

  static void validate(AgentToolCall call) {
    if (!<String>{
      ...writable,
      listProjects,
      listMetadata,
      listTasks,
    }.contains(call.name)) {
      throw const LlmInvalidResponseException(
        'Модель предложила неизвестное действие.',
      );
    }
    for (final entry in call.arguments.entries) {
      if (entry.value != null &&
          entry.value is! String &&
          entry.value is! int) {
        throw const LlmInvalidResponseException(
          'Модель передала некорректное значение поля.',
        );
      }
    }
    switch (call.name) {
      case listProjects:
        _rejectUnknown(call, const <String>{});
      case listMetadata:
      case listTasks:
        _rejectUnknown(call, const <String>{'projectId', 'title'});
        _require(call, 'projectId');
      case createTask:
        _rejectUnknown(call, <String>{
          'projectId',
          'kind',
          'title',
          'typeId',
          'statusId',
          'priority',
          'description',
          'assigneeId',
          'parentId',
          'dueDate',
        });
        _require(call, 'projectId');
        _require(call, 'kind');
        _require(call, 'title');
        _checkEnum(call, 'kind', const <String>['epic', 'task', 'subtask']);
        _checkEnum(call, 'priority', const <String>[
          'low',
          'medium',
          'high',
          'critical',
        ]);
      case updateTask:
        _rejectUnknown(call, <String>{'taskId', ...taskFields});
        _require(call, 'taskId');
        if (taskFields.every((field) => call.arguments[field] == null)) {
          throw const LlmInvalidResponseException(
            'Не указано ни одного поля для изменения задачи.',
          );
        }
        _checkEnum(call, 'kind', const <String>['epic', 'task', 'subtask']);
        _checkEnum(call, 'priority', const <String>[
          'low',
          'medium',
          'high',
          'critical',
        ]);
      case changeStatus:
        _rejectUnknown(call, const <String>{'taskId', 'statusId'});
        _require(call, 'taskId');
        _require(call, 'statusId');
    }
  }

  static Map<String, Object?> _tool(
    String name,
    String description,
    Map<String, Object?> properties,
    List<String> required,
  ) {
    return <String, Object?>{
      'type': 'function',
      'function': <String, Object?>{
        'name': name,
        'description': description,
        'parameters': <String, Object?>{
          'type': 'object',
          'properties': properties,
          'required': required,
          'additionalProperties': false,
        },
      },
    };
  }

  static Map<String, Object?> _string(String description) => <String, Object?>{
    'type': 'string',
    'description': description,
  };

  static Map<String, Object?> _enum(String description, List<String> values) =>
      <String, Object?>{
        'type': 'string',
        'description': description,
        'enum': values,
      };

  static void _rejectUnknown(AgentToolCall call, Set<String> allowed) {
    for (final key in call.arguments.keys) {
      if (!allowed.contains(key)) {
        throw ApiException(
          400,
          'validation_error',
          'Модель передала недопустимое поле $key',
          details: <String, Object?>{'field': key},
        );
      }
    }
  }

  static void _require(AgentToolCall call, String field) {
    final value = call.arguments[field];
    if (value is! String || value.trim().isEmpty) {
      throw ApiException(
        400,
        'validation_error',
        'Модель не указала обязательное поле $field',
        details: <String, Object?>{'field': field},
      );
    }
  }

  static void _checkEnum(
    AgentToolCall call,
    String field,
    List<String> values,
  ) {
    final value = call.arguments[field];
    if (value == null) {
      return;
    }
    if (value is! String || !values.contains(value)) {
      throw ApiException(
        400,
        'validation_error',
        'Модель передала недопустимое значение поля $field',
        details: <String, Object?>{'field': field},
      );
    }
  }
}
