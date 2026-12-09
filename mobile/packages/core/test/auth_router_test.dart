@Tags(['unit'])
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_core/podwozka_core.dart';

void main() {
  group('Navigation: redirects by session state', () {
    final tokens = AuthTokens(accessToken: 'a.b.c', accessTokenExpiry: DateTime.utc(2030));

    String? redirect(AsyncValue<AuthTokens?> auth, String location) =>
        authRedirect(auth: auth, location: location, homePath: '/home');

    test('waits on the splash while the session is being restored', () {
      expect(redirect(const AsyncLoading(), '/home'), AuthRoutes.splash);
    });

    test('signed-out users always land on the login screen', () {
      expect(redirect(const AsyncData(null), '/'), AuthRoutes.login);
      expect(redirect(const AsyncData(null), '/home'), AuthRoutes.login);
      expect(redirect(const AsyncData(null), AuthRoutes.login), isNull);
    });

    test('a failed login shows the login screen (with the error)', () {
      expect(redirect(AsyncError(Exception('x'), StackTrace.empty), '/'), AuthRoutes.login);
    });

    group('with the register screen enabled (mobile apps)', () {
      const paths = {AuthRoutes.login, AuthRoutes.register};

      String? redirectWith(AsyncValue<AuthTokens?> auth, String location) =>
          authRedirect(auth: auth, location: location, homePath: '/home', publicPaths: paths);

      test('signed-out users may stay on /register', () {
        expect(redirectWith(const AsyncData(null), AuthRoutes.register), isNull);
        expect(redirectWith(const AsyncData(null), '/home'), AuthRoutes.login);
      });

      test('signed-in users are moved off /register and /login', () {
        expect(redirectWith(AsyncData(tokens), AuthRoutes.register), '/home');
        expect(redirectWith(AsyncData(tokens), AuthRoutes.login), '/home');
      });

      test('a failed session restore keeps /register open', () {
        final failed = AsyncError<AuthTokens?>(Exception('x'), StackTrace.empty);
        expect(redirectWith(failed, AuthRoutes.register), isNull);
        expect(redirectWith(failed, '/home'), AuthRoutes.login);
      });
    });

    test('without the register screen (admin panel) /register is not public', () {
      expect(redirect(const AsyncData(null), AuthRoutes.register), AuthRoutes.login);
    });

    test('signed-in users skip login and splash', () {
      expect(redirect(AsyncData(tokens), AuthRoutes.login), '/home');
      expect(redirect(AsyncData(tokens), AuthRoutes.splash), '/home');
      expect(redirect(AsyncData(tokens), '/home/rides'), isNull);
    });
  });
}
