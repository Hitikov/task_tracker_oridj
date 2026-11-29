/// Raised when the environment cannot be turned into a valid [AppConfig].
class ConfigException implements Exception {
  ConfigException(Iterable<String> issues)
    : issues = List<String>.unmodifiable(issues);

  /// Individual configuration problems, in the order they were found.
  final List<String> issues;

  @override
  String toString() {
    final buffer = StringBuffer('Invalid server configuration:');
    for (final issue in issues) {
      buffer.write('\n  - $issue');
    }
    return buffer.toString();
  }
}

/// Immutable server configuration parsed from environment variables.
///
/// Database settings are validated here but are not used to open a connection
/// in stage 0: `GET /health` must work without PostgreSQL.
class AppConfig {
  const AppConfig({
    required this.host,
    required this.port,
    required this.dbHost,
    required this.dbPort,
    required this.dbName,
    required this.dbUser,
    required this.dbPassword,
    required this.jwtSecret,
    required this.aiEnabled,
    required this.gemmaBaseUrl,
    required this.gemmaModel,
    required this.gemmaApiKey,
    required this.gemmaTimeoutMs,
  });

  /// Parses and validates configuration from [environment].
  ///
  /// Throws [ConfigException] listing every discovered problem when the
  /// environment is incomplete or invalid.
  factory AppConfig.fromEnvironment(Map<String, String> environment) {
    final issues = <String>[];

    String required(String key) {
      final value = environment[key]?.trim() ?? '';
      if (value.isEmpty) {
        issues.add('$key is required and must not be empty');
      }
      return value;
    }

    int port(String key, {int? defaultValue}) {
      final raw = environment[key]?.trim();
      if (raw == null || raw.isEmpty) {
        if (defaultValue != null) {
          return defaultValue;
        }
        issues.add('$key is required');
        return 0;
      }

      final parsed = int.tryParse(raw);
      if (parsed == null || parsed < 1 || parsed > 65535) {
        issues.add('$key must be an integer between 1 and 65535 (got "$raw")');
        return 0;
      }
      return parsed;
    }

    bool flag(String key, {required bool defaultValue}) {
      final raw = environment[key]?.trim().toLowerCase();
      if (raw == null || raw.isEmpty) {
        return defaultValue;
      }
      if (raw == 'true' || raw == '1') {
        return true;
      }
      if (raw == 'false' || raw == '0') {
        return false;
      }
      issues.add('$key must be true or false (got "$raw")');
      return defaultValue;
    }

    int positiveInt(String key, {required int defaultValue}) {
      final raw = environment[key]?.trim();
      if (raw == null || raw.isEmpty) {
        return defaultValue;
      }
      final parsed = int.tryParse(raw);
      if (parsed == null || parsed < 1) {
        issues.add('$key must be a positive integer (got "$raw")');
        return defaultValue;
      }
      return parsed;
    }

    final host = environment['SERVER_HOST']?.trim();
    final dbHost = required('DB_HOST');
    final dbName = required('DB_NAME');
    final dbUser = required('DB_USER');
    final dbPassword = required('DB_PASSWORD');
    final jwtSecret = required('JWT_SECRET');
    if (jwtSecret.isNotEmpty && jwtSecret.length < minJwtSecretLength) {
      issues.add(
        'JWT_SECRET must be at least $minJwtSecretLength characters long '
        '(got ${jwtSecret.length})',
      );
    }

    final serverPort = port('SERVER_PORT', defaultValue: defaultPort);
    final dbPort = port('DB_PORT');

    final aiEnabled = flag('AI_AGENT_ENABLED', defaultValue: false);
    final gemmaBaseUrl = environment['GEMMA_BASE_URL']?.trim();
    final baseUrl =
        gemmaBaseUrl == null || gemmaBaseUrl.isEmpty
            ? defaultGemmaBaseUrl
            : gemmaBaseUrl;
    if (!baseUrl.startsWith('http://') && !baseUrl.startsWith('https://')) {
      issues.add('GEMMA_BASE_URL must start with http:// or https://');
    }
    final gemmaModel = environment['GEMMA_MODEL']?.trim() ?? '';
    if (aiEnabled && gemmaModel.isEmpty) {
      issues.add('GEMMA_MODEL is required when AI_AGENT_ENABLED=true');
    }
    final timeoutMs = positiveInt(
      'GEMMA_TIMEOUT_MS',
      defaultValue: defaultGemmaTimeoutMs,
    );
    final gemmaApiKey = environment['GEMMA_API_KEY']?.trim() ?? '';

    if (issues.isNotEmpty) {
      throw ConfigException(issues);
    }

    return AppConfig(
      host: host == null || host.isEmpty ? defaultHost : host,
      port: serverPort,
      dbHost: dbHost,
      dbPort: dbPort,
      dbName: dbName,
      dbUser: dbUser,
      dbPassword: dbPassword,
      jwtSecret: jwtSecret,
      aiEnabled: aiEnabled,
      gemmaBaseUrl: baseUrl,
      gemmaModel: gemmaModel,
      gemmaApiKey: gemmaApiKey,
      gemmaTimeoutMs: timeoutMs,
    );
  }

  /// Default bind address used when `SERVER_HOST` is not set.
  static const String defaultHost = '0.0.0.0';

  /// Default port used when `SERVER_PORT` is not set.
  static const int defaultPort = 8080;

  /// Minimum accepted length of `JWT_SECRET`.
  static const int minJwtSecretLength = 32;

  /// Default OpenAI-compatible endpoint of LM Studio on the local machine.
  static const String defaultGemmaBaseUrl = 'http://localhost:1234/v1';

  /// Default timeout for a local model call.
  static const int defaultGemmaTimeoutMs = 30000;

  final String host;
  final int port;
  final String dbHost;
  final int dbPort;
  final String dbName;
  final String dbUser;
  final String dbPassword;
  final String jwtSecret;

  /// Whether the AI agent routes are registered (disabled by default).
  final bool aiEnabled;

  /// Base URL of a local OpenAI-compatible server (LM Studio, Ollama, ...).
  final String gemmaBaseUrl;

  /// Model identifier as shown in LM Studio, e.g. `gemma-3-4b-it`.
  final String gemmaModel;

  /// Optional token for servers that require authentication.
  final String gemmaApiKey;

  /// Timeout of one model call in milliseconds.
  final int gemmaTimeoutMs;
}
