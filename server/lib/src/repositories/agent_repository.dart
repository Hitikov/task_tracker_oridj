import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../db/database.dart';
import '../models/agent_plan.dart';

abstract interface class AgentRepository {
  Future<void> insertPlan(AgentPlan plan);

  Future<AgentPlan?> findPlan(String planId, String userId);

  Future<void> markPlan(String planId, String status, Object? result);

  /// Atomically claims a pending plan for [userId] by moving it to `applied`.
  ///
  /// Returns `false` when the plan does not exist, belongs to another user or
  /// is no longer `pending` (compare-and-swap), so concurrent confirmations
  /// cannot execute the same plan twice.
  Future<bool> claimPlan(String planId, String userId);

  /// Stores the final [result] of a plan that was already claimed.
  Future<void> saveResult(String planId, Object? result);

  Future<void> recordOperation({
    required String planId,
    required String userId,
    String? projectId,
    required String tool,
    String? taskId,
    required String status,
    String? errorCode,
  });
}

class PostgresAgentRepository implements AgentRepository {
  const PostgresAgentRepository(this._database);

  final Database _database;

  @override
  Future<void> insertPlan(AgentPlan plan) {
    return _database.query(
      Sql.named(
        'INSERT INTO agent_plans '
        '(id, user_id, project_id, message, operations, status, expires_at) '
        'VALUES (@id, @userId, @projectId, @message, @operations, @status, '
        '@expiresAt)',
      ),
      parameters: <String, Object?>{
        'id': plan.id,
        'userId': plan.userId,
        'projectId': plan.projectId,
        'message': plan.message,
        'operations': jsonEncode(
          plan.operations.map((operation) => operation.toJson()).toList(),
        ),
        'status': plan.status,
        'expiresAt': plan.expiresAt.toUtc(),
      },
    );
  }

  @override
  Future<AgentPlan?> findPlan(String planId, String userId) async {
    final result = await _database.query(
      Sql.named(
        'SELECT id, user_id, project_id, message, operations, status, result, '
        'expires_at FROM agent_plans WHERE id = @id AND user_id = @userId',
      ),
      parameters: <String, Object?>{'id': planId, 'userId': userId},
    );
    if (result.isEmpty) {
      return null;
    }
    final row = result.first;
    return AgentPlan(
      id: row[0] as String,
      userId: row[1] as String,
      projectId: row[2] as String?,
      message: row[3] as String,
      operations: _decodeOperations(row[4]),
      status: row[5] as String,
      result: _decodeResult(row[6]),
      expiresAt: (row[7] as DateTime).toUtc(),
    );
  }

  @override
  Future<void> markPlan(String planId, String status, Object? result) {
    return _database.query(
      Sql.named(
        'UPDATE agent_plans SET status = @status, result = @result '
        'WHERE id = @id',
      ),
      parameters: <String, Object?>{
        'id': planId,
        'status': status,
        'result': result == null ? null : jsonEncode(result),
      },
    );
  }

  @override
  Future<bool> claimPlan(String planId, String userId) async {
    final result = await _database.query(
      Sql.named(
        "UPDATE agent_plans SET status = 'applied' "
        'WHERE id = @id AND user_id = @userId AND status = \'pending\'',
      ),
      parameters: <String, Object?>{'id': planId, 'userId': userId},
    );
    return result.affectedRows > 0;
  }

  @override
  Future<void> saveResult(String planId, Object? result) {
    return _database.query(
      Sql.named('UPDATE agent_plans SET result = @result WHERE id = @id'),
      parameters: <String, Object?>{
        'id': planId,
        'result': result == null ? null : jsonEncode(result),
      },
    );
  }

  @override
  Future<void> recordOperation({
    required String planId,
    required String userId,
    String? projectId,
    required String tool,
    String? taskId,
    required String status,
    String? errorCode,
  }) {
    return _database.query(
      Sql.named(
        'INSERT INTO agent_operations '
        '(plan_id, user_id, project_id, tool, target_task_id, status, '
        'error_code) VALUES (@planId, @userId, @projectId, @tool, @taskId, '
        '@status, @errorCode)',
      ),
      parameters: <String, Object?>{
        'planId': planId,
        'userId': userId,
        'projectId': projectId,
        'tool': tool,
        'taskId': taskId,
        'status': status,
        'errorCode': errorCode,
      },
    );
  }

  List<AgentOperation> _decodeOperations(Object? raw) {
    final decoded = raw is String ? jsonDecode(raw) : raw;
    if (decoded is! List) {
      return const <AgentOperation>[];
    }
    return <AgentOperation>[
      for (final entry in decoded)
        if (entry is Map)
          AgentOperation.fromJson(Map<String, Object?>.from(entry)),
    ];
  }

  Object? _decodeResult(Object? raw) {
    if (raw is! String) {
      return raw;
    }
    try {
      return jsonDecode(raw);
    } on FormatException {
      return null;
    }
  }
}
