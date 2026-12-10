@Tags(['unit'])
library;

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'auth_service_test.dart' show FakeCredentialsOidcClient, FakeOidcClient;

class _ScriptedOidc extends FakeCredentialsOidcClient {
  _ScriptedOidc(super.now);

  Object? browserLoginError;

  @override
  Future<AuthTokens> login() async {
    final error = browserLoginError;
    if (error != null) throw error;
    return super.login();
  }
}

ProviderContainer _container({
  required OidcClient oidc,
  InMemoryTokenStorage? storage,
  Future<void> Function()? beforeLogout,
}) {
  final container = ProviderContainer(
    overrides: [
      tokenStorageProvider.overrideWithValue(storage ?? InMemoryTokenStorage()),
      oidcClientProvider.overrideWithValue(oidc),
      if (beforeLogout != null) beforeLogoutProvider.overrideWithValue(beforeLogout),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

/// Records every state the controller goes through after [container] is built.
Future<List<AsyncValue<AuthTokens?>>> _record(ProviderContainer container) async {
  await container.read(authControllerProvider.future);
  final states = <AsyncValue<AuthTokens?>>[];
  container.listen(authControllerProvider, (_, next) => states.add(next));
  return states;
}

AuthTokens _storedTokens() => AuthTokens(
  accessToken: 'a.b.c',
  accessTokenExpiry: DateTime.now().add(const Duration(hours: 1)),
  refreshToken: 'stored-refresh',
);

void main() {
  final now = DateTime.now();

  group('AuthController: browser login', () {
    test('success goes through loading and ends signed in', () async {
      final container = _container(oidc: _ScriptedOidc(now));
      final states = await _record(container);

      await container.read(authControllerProvider.notifier).login();

      expect(states.first.isLoading, isTrue);
      expect(states.last.value, isNotNull);
      expect(states.last.hasError, isFalse);
    });

    test('a cancelled login goes back to signed out without an error', () async {
      final oidc = _ScriptedOidc(now)..browserLoginError = const LoginCancelledException();
      final container = _container(oidc: oidc);
      final states = await _record(container);

      await container.read(authControllerProvider.notifier).login();

      expect(states.first.isLoading, isTrue);
      expect(states.last, isA<AsyncData<AuthTokens?>>());
      expect(states.last.value, isNull);
    });

    test('a failed login ends in AsyncError', () async {
      final oidc = _ScriptedOidc(now)..browserLoginError = StateError('discovery failed');
      final container = _container(oidc: oidc);
      final states = await _record(container);

      await container.read(authControllerProvider.notifier).login();

      expect(states.last.hasError, isTrue);
      expect(states.last.error, isA<StateError>());
    });
  });

  group('AuthController: in-app password login', () {
    test('success signs in without ever switching to loading', () async {
      final oidc = FakeCredentialsOidcClient(now);
      final container = _container(oidc: oidc);
      final states = await _record(container);

      await container
          .read(authControllerProvider.notifier)
          .loginWithPassword(email: 'anna@x.pl', password: 'Haslo1234');

      expect(oidc.credentials, [('anna@x.pl', 'Haslo1234')]);
      expect(states, isNotEmpty);
      expect(states.where((state) => state.isLoading), isEmpty);
      expect(container.read(authControllerProvider).value?.subject, 'user-1');
    });

    test('a failure is rethrown typed and leaves the state untouched', () async {
      final oidc = FakeCredentialsOidcClient(now)..loginError = const InvalidCredentialsException();
      final container = _container(oidc: oidc);
      final states = await _record(container);
      final controller = container.read(authControllerProvider.notifier);

      await expectLater(
        controller.loginWithPassword(email: 'anna@x.pl', password: 'zle'),
        throwsA(isA<InvalidCredentialsException>()),
      );

      expect(states, isEmpty, reason: 'no loading, no error: the router must not react');
      expect(container.read(authControllerProvider), isA<AsyncData<AuthTokens?>>());
      expect(container.read(authControllerProvider).value, isNull);
    });

    test('a client without password login throws UnsupportedError and keeps the state', () async {
      final container = _container(oidc: FakeOidcClient(now));
      final states = await _record(container);

      await expectLater(
        container
            .read(authControllerProvider.notifier)
            .loginWithPassword(email: 'anna@x.pl', password: 'Haslo1234'),
        throwsUnsupportedError,
      );

      expect(states, isEmpty);
      expect(container.read(authControllerProvider).value, isNull);
    });

    test('a failed attempt does not sign out an existing session', () async {
      final storage = InMemoryTokenStorage();
      await storage.write(_storedTokens());
      final oidc = FakeCredentialsOidcClient(now)..loginError = const LoginNetworkException();
      final container = _container(oidc: oidc, storage: storage);
      await container.read(authControllerProvider.future);

      await expectLater(
        container
            .read(authControllerProvider.notifier)
            .loginWithPassword(email: 'anna@x.pl', password: 'Haslo1234'),
        throwsA(isA<LoginNetworkException>()),
      );

      expect(container.read(authControllerProvider).value?.refreshToken, 'stored-refresh');
    });
  });

  group('AuthController: logout', () {
    test('signs out even when the pre-logout hook throws', () async {
      final storage = InMemoryTokenStorage();
      await storage.write(_storedTokens());
      final oidc = FakeCredentialsOidcClient(now);
      final container = _container(
        oidc: oidc,
        storage: storage,
        beforeLogout: () async => throw Exception('offline'),
      );
      await container.read(authControllerProvider.future);

      await container.read(authControllerProvider.notifier).logout();
      await Future<void>.delayed(Duration.zero); // the service event reaches the controller

      expect(container.read(authControllerProvider).value, isNull);
      expect(await storage.read(), isNull);
      expect(oidc.revoked, ['stored-refresh']);
    });

    test('a hanging pre-logout hook delays the logout only up to the timeout', () {
      fakeAsync((async) {
        final storage = InMemoryTokenStorage();
        final oidc = FakeCredentialsOidcClient(now);
        final container = ProviderContainer(
          overrides: [
            tokenStorageProvider.overrideWithValue(storage),
            oidcClientProvider.overrideWithValue(oidc),
            beforeLogoutProvider.overrideWithValue(() => Completer<void>().future),
          ],
        );
        storage.write(_storedTokens());
        container.read(authControllerProvider);
        async.flushMicrotasks();
        expect(container.read(authControllerProvider).value, isNotNull);

        var done = false;
        container.read(authControllerProvider.notifier).logout().then((_) => done = true);
        async.flushMicrotasks();
        async.elapse(beforeLogoutTimeout - const Duration(milliseconds: 1));
        expect(done, isFalse, reason: 'still waiting for the hook');
        expect(container.read(authControllerProvider).value, isNotNull);

        async.elapse(const Duration(milliseconds: 1));
        async.flushMicrotasks();

        expect(done, isTrue);
        expect(container.read(authControllerProvider).value, isNull);
        expect(oidc.revoked, ['stored-refresh']);
        container.dispose();
      });
    });
  });
}
