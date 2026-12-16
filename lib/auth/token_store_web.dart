// @dart=3.5
import 'dart:js_interop';

import 'token_store.dart';

@JS('window')
external JSObject get _jsWindow;

extension type _Window(JSObject _) implements JSObject {
  external _Storage get localStorage;
}

extension type _Storage(JSObject _) implements JSObject {
  external String? getItem(String key);
  external void setItem(String key, String value);
  external void removeItem(String key);
}

_Storage get _storage => (_jsWindow as _Window).localStorage;

class WebLocalStorageTokenStore implements TokenStore {
  const WebLocalStorageTokenStore([this._key = 'token']);

  final String _key;

  @override
  Future<String?> read() async => _storage.getItem(_key);

  @override
  Future<void> write(String token) async => _storage.setItem(_key, token);

  @override
  Future<void> delete() async => _storage.removeItem(_key);
}

TokenStore createWebLocalStorageTokenStore() =>
    const WebLocalStorageTokenStore();
