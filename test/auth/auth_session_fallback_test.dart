import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:task_tracker_oridj/auth/auth_repository.dart';
import 'package:task_tracker_oridj/auth/token_store.dart';
import 'package:task_tracker_oridj/state/auth_providers.dart';

import '../fakes.dart';

class _FailingTokenStore implements TokenStore {
  @override
  Future<String?> read() => throw StateError('storage unavailable');

  @override
  Future<void> write(String token) => throw StateError('storage unavailable');

  @override
  Future<void> delete() => throw StateError('storage unavailable');
}

void main() {
  test('login открывает сессию при недоступном безопасном хранилище', () async {
    final fallback = FakeTokenStore();
    final tokens = FallbackTokenStore(
      primary: _FailingTokenStore(),
      fallback: fallback,
    );
    final repository = AuthRepository(
      api: FakeApiClient(token: 'token-ada@example.com'),
      tokens: tokens,
    );
    final container = ProviderContainer(
      overrides: [authRepositoryProvider.overrideWith((ref) => repository)],
    );
    addTearDown(container.dispose);

    final notifier = container.read(authSessionProvider.notifier);
    final user = await notifier.login(
      email: 'ada@example.com',
      password: 'secret123',
    );

    expect(user?.email, 'ada@example.com');
    expect(notifier.user, isNotNull);

    final session = container.read(authSessionProvider);
    expect(session.hasError, isFalse);
    expect(session.value?.email, 'ada@example.com');
    expect(await tokens.read(), 'token-ada@example.com');
    expect(fallback.storedToken, 'token-ada@example.com');
  });
}
