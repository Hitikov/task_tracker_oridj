import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'token_store_stub.dart'
    if (dart.library.js_interop) 'token_store_web.dart';

/// Абстракция над хранилищем токена (удобна для тестов).
abstract class TokenStore {
  /// Текущий токен или null.
  Future<String?> read();

  /// Сохранить токен.
  Future<void> write(String token);

  /// Удалить токен.
  Future<void> delete();
}

/// Реальное хранилище токена — `flutter_secure_storage`.
class FlutterSecureTokenStore implements TokenStore {
  const FlutterSecureTokenStore([this._storage = const FlutterSecureStorage()]);

  final FlutterSecureStorage _storage;

  static const String _tokenKey = 'token';

  @override
  Future<String?> read() => _storage.read(key: _tokenKey);

  @override
  Future<void> write(String token) =>
      _storage.write(key: _tokenKey, value: token);

  @override
  Future<void> delete() => _storage.delete(key: _tokenKey);
}

class FallbackTokenStore implements TokenStore {
  const FallbackTokenStore({
    required this.primary,
    required this.fallback,
  });

  final TokenStore primary;
  final TokenStore fallback;

  @override
  Future<String?> read() async {
    final value = await _safeRead(primary);
    if (value != null && value.isNotEmpty) return value;
    return _safeRead(fallback);
  }

  @override
  Future<void> write(String token) async {
    try {
      await primary.write(token);
      await _safeRun(fallback.delete);
    } on Object {
      await fallback.write(token);
    }
  }

  @override
  Future<void> delete() async {
    await _safeRun(primary.delete);
    await _safeRun(fallback.delete);
  }

  Future<String?> _safeRead(TokenStore store) async {
    try {
      return await store.read();
    } on Object {
      return null;
    }
  }

  Future<void> _safeRun(Future<void> Function() action) async {
    try {
      await action();
    } on Object {
      return;
    }
  }
}

TokenStore selectTokenStore({
  required bool isWeb,
  required TokenStore secureStore,
  required TokenStore Function() webFallback,
}) {
  if (!isWeb) return secureStore;
  return FallbackTokenStore(primary: secureStore, fallback: webFallback());
}

TokenStore createDefaultTokenStore() => selectTokenStore(
      isWeb: kIsWeb,
      secureStore: const FlutterSecureTokenStore(),
      webFallback: createWebLocalStorageTokenStore,
    );
