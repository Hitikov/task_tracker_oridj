import 'package:flutter_test/flutter_test.dart';

import 'package:task_tracker_oridj/auth/token_store.dart';

import 'fakes.dart';

class FailingTokenStore implements TokenStore {
  @override
  Future<String?> read() => throw StateError('storage unavailable');

  @override
  Future<void> write(String token) => throw StateError('storage unavailable');

  @override
  Future<void> delete() => throw StateError('storage unavailable');
}

void main() {
  group('FallbackTokenStore', () {
    test('read возвращает токен из основного хранилища', () async {
      final primary = FakeTokenStore()..storedToken = 'primary';
      final fallback = FakeTokenStore()..storedToken = 'fallback';
      final store = FallbackTokenStore(primary: primary, fallback: fallback);

      expect(await store.read(), 'primary');
    });

    test('read использует резерв, если основное хранилище недоступно',
        () async {
      final fallback = FakeTokenStore()..storedToken = 'fallback';
      final store = FallbackTokenStore(
        primary: FailingTokenStore(),
        fallback: fallback,
      );

      expect(await store.read(), 'fallback');
    });

    test('read использует резерв, если основной токен пуст', () async {
      final fallback = FakeTokenStore()..storedToken = 'fallback';
      final store = FallbackTokenStore(
        primary: FakeTokenStore(),
        fallback: fallback,
      );

      expect(await store.read(), 'fallback');
    });

    test('read возвращает null, если оба хранилища недоступны', () async {
      final store = FallbackTokenStore(
        primary: FailingTokenStore(),
        fallback: FailingTokenStore(),
      );

      expect(await store.read(), isNull);
    });

    test('write пишет в основное хранилище и очищает резерв', () async {
      final primary = FakeTokenStore();
      final fallback = FakeTokenStore()..storedToken = 'stale';
      final store = FallbackTokenStore(primary: primary, fallback: fallback);

      await store.write('fresh');

      expect(primary.storedToken, 'fresh');
      expect(fallback.storedToken, isNull);
    });

    test('write пишет в резерв при ошибке основного хранилища', () async {
      final fallback = FakeTokenStore();
      final store = FallbackTokenStore(
        primary: FailingTokenStore(),
        fallback: fallback,
      );

      await store.write('token');

      expect(fallback.storedToken, 'token');
    });

    test('delete очищает оба хранилища', () async {
      final primary = FakeTokenStore()..storedToken = 'primary';
      final fallback = FakeTokenStore()..storedToken = 'fallback';
      final store = FallbackTokenStore(primary: primary, fallback: fallback);

      await store.delete();

      expect(primary.storedToken, isNull);
      expect(fallback.storedToken, isNull);
    });

    test('delete не падает, если хранилища недоступны', () async {
      final store = FallbackTokenStore(
        primary: FailingTokenStore(),
        fallback: FailingTokenStore(),
      );

      await store.delete();
    });
  });

  group('selectTokenStore', () {
    test('на нативе возвращает безопасное хранилище', () {
      final secure = FakeTokenStore();
      var fallbackCreated = false;
      final store = selectTokenStore(
        isWeb: false,
        secureStore: secure,
        webFallback: () {
          fallbackCreated = true;
          return FakeTokenStore();
        },
      );

      expect(store, same(secure));
      expect(fallbackCreated, isFalse);
    });

    test('в вебе возвращает FallbackTokenStore с резервным хранилищем', () {
      final secure = FakeTokenStore();
      final fallback = FakeTokenStore();
      final store = selectTokenStore(
        isWeb: true,
        secureStore: secure,
        webFallback: () => fallback,
      );

      expect(store, isA<FallbackTokenStore>());
      final fallbackStore = store as FallbackTokenStore;
      expect(fallbackStore.primary, same(secure));
      expect(fallbackStore.fallback, same(fallback));
    });
  });
}
