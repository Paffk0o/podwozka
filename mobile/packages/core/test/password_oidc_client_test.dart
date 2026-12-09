@Tags(['unit'])
library;

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'fake_http.dart';

AppConfig _config({String issuer = 'https://auth.example/realms/podwozka', bool http = false}) =>
    AppConfig(
      appName: 'Test',
      apiBaseUrl: 'https://api.example',
      oidcIssuer: issuer,
      clientId: 'passenger-app',
      redirectScheme: 'pl.podwozka.passenger',
      allowInsecureHttp: http,
    );

void main() {
  group('Password login at the Keycloak token endpoint', () {
    final now = DateTime.utc(2026, 12, 9, 12);
    late FakeHttp http;

    PasswordOidcClient client([AppConfig? config]) => PasswordOidcClient(
      config ?? _config(),
      dio: Dio()..httpClientAdapter = http,
      clock: () => now,
    );

    setUp(() => http = FakeHttp());

    test('sends the password grant as a form and maps the tokens', () async {
      http.json = {
        'access_token': 'access-1',
        'refresh_token': 'refresh-1',
        'id_token': 'id-1',
        'expires_in': 300,
      };

      final tokens = await client().loginWithPassword(username: 'anna@x.pl', password: 'Haslo123');

      final request = http.requests.single;
      expect(
        request.uri.toString(),
        'https://auth.example/realms/podwozka/protocol/openid-connect/token',
      );
      expect(request.form, {
        'grant_type': 'password',
        'client_id': 'passenger-app',
        'username': 'anna@x.pl',
        'password': 'Haslo123',
        'scope': 'openid profile email',
      });
      expect(tokens.accessToken, 'access-1');
      expect(tokens.refreshToken, 'refresh-1');
      expect(tokens.idToken, 'id-1');
      expect(tokens.accessTokenExpiry, now.add(const Duration(minutes: 5)));
    });

    test('wrong password (401 invalid_grant) is InvalidCredentialsException', () async {
      http
        ..status = 401
        ..json = {'error': 'invalid_grant', 'error_description': 'Invalid user credentials'};

      await expectLater(
        client().loginWithPassword(username: 'a@x.pl', password: 'zle'),
        throwsA(isA<InvalidCredentialsException>()),
      );
    });

    test('400 invalid_grant without a lock hint is also a wrong password', () async {
      http
        ..status = 400
        ..json = {'error': 'invalid_grant', 'error_description': 'Invalid user credentials'};

      await expectLater(
        client().loginWithPassword(username: 'a@x.pl', password: 'zle'),
        throwsA(isA<InvalidCredentialsException>()),
      );
    });

    test('a disabled or temporarily locked account is AccountLockedException', () async {
      for (final description in ['Account disabled', 'Account temporarily disabled']) {
        http
          ..status = 400
          ..json = {'error': 'invalid_grant', 'error_description': description};

        await expectLater(
          client().loginWithPassword(username: 'a@x.pl', password: 'x'),
          throwsA(isA<AccountLockedException>()),
          reason: description,
        );
      }
    });

    test(
      'an account that is not fully set up is a generic failure, not wrong credentials',
      () async {
        http
          ..status = 400
          ..json = {'error': 'invalid_grant', 'error_description': 'Account is not fully set up'};

        await expectLater(
          client().loginWithPassword(username: 'a@x.pl', password: 'x'),
          throwsA(isA<LoginFailedException>()),
        );
      },
    );

    test('server errors and unknown errors are LoginFailedException', () async {
      http
        ..status = 500
        ..json = {'error': 'server_error'};

      await expectLater(
        client().loginWithPassword(username: 'a@x.pl', password: 'x'),
        throwsA(isA<LoginFailedException>()),
      );
    });

    test('a response without an access token is a failure', () async {
      http.json = {'token_type': 'Bearer'};

      await expectLater(
        client().loginWithPassword(username: 'a@x.pl', password: 'x'),
        throwsA(isA<LoginFailedException>()),
      );
    });

    test('no network is LoginNetworkException', () async {
      http.failure = DioExceptionType.connectionError;

      await expectLater(
        client().loginWithPassword(username: 'a@x.pl', password: 'x'),
        throwsA(isA<LoginNetworkException>()),
      );
    });

    test('a plain-http issuer is refused unless ALLOW_INSECURE_HTTP is on', () async {
      final insecure = _config(issuer: 'http://localhost:8080/realms/podwozka');

      await expectLater(
        client(insecure).loginWithPassword(username: 'a@x.pl', password: 'x'),
        throwsA(isA<LoginFailedException>()),
      );
      await expectLater(client(insecure).refresh('r'), throwsA(isA<LoginFailedException>()));
      expect(http.requests, isEmpty, reason: 'the password must never leave over http');

      http.json = {'access_token': 'a', 'expires_in': 60};
      final allowed = _config(issuer: 'http://localhost:8080/realms/podwozka', http: true);
      expect(
        (await client(allowed).loginWithPassword(username: 'a', password: 'b')).accessToken,
        'a',
      );
    });

    test('the browser login does not exist on this client', () {
      expect(() => client().login(), throwsUnsupportedError);
    });
  });

  group('Refresh and logout at the token endpoint', () {
    late FakeHttp http;

    PasswordOidcClient client() =>
        PasswordOidcClient(_config(), dio: Dio()..httpClientAdapter = http);

    setUp(() => http = FakeHttp());

    test('refresh sends the refresh_token grant', () async {
      http.json = {'access_token': 'new', 'refresh_token': 'r2', 'expires_in': 300};

      final tokens = await client().refresh('r1');

      expect(http.requests.single.form, {
        'grant_type': 'refresh_token',
        'client_id': 'passenger-app',
        'refresh_token': 'r1',
      });
      expect(tokens.accessToken, 'new');
      expect(tokens.refreshToken, 'r2');
    });

    test('400 invalid_grant means the session is over', () async {
      http
        ..status = 400
        ..json = {'error': 'invalid_grant', 'error_description': 'Token is not active'};

      await expectLater(client().refresh('r1'), throwsA(isA<SessionExpiredException>()));
    });

    test('a network error is rethrown, so an offline user stays signed in', () async {
      http.failure = DioExceptionType.connectionError;

      await expectLater(client().refresh('r1'), throwsA(isA<DioException>()));
    });

    test('a 5xx on refresh is rethrown, not treated as an expired session', () async {
      http
        ..status = 503
        ..json = {'error': 'unavailable'};

      await expectLater(client().refresh('r1'), throwsA(isA<DioException>()));
    });

    test('logout posts client_id and the refresh token to the logout endpoint', () async {
      await client().revokeSession('r1');

      final request = http.requests.single;
      expect(request.uri.path, '/realms/podwozka/protocol/openid-connect/logout');
      expect(request.form, {'client_id': 'passenger-app', 'refresh_token': 'r1'});
    });

    test('logout without a refresh token does nothing', () async {
      await client().revokeSession(null);
      await client().endSession('id-token');

      expect(http.requests, isEmpty);
    });
  });
}
