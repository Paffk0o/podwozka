@Tags(['unit'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:podwozka_admin/auth/login_error.dart';
import 'package:podwozka_admin/auth/oidc_protocol.dart';
import 'package:podwozka_admin/auth/session_token_storage.dart';
import 'package:podwozka_admin/auth/web_oidc_client.dart';
import 'package:podwozka_admin/bootstrap.dart';
import 'package:podwozka_admin/config/admin_config.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'fakes.dart';
import 'oidc_test_support.dart';

void main() {
  group('Admin sign-in: OIDC protocol, web redirects, session storage', () {
    group('OpenIdClientProtocol (Keycloak via openid_client)', () {
      late FakeKeycloak keycloak;
      late OpenIdClientProtocol protocol;
      final redirect = Uri.parse('http://localhost:5173/');

      setUp(() {
        keycloak = FakeKeycloak();
        protocol = OpenIdClientProtocol(
          issuer: Uri.parse(issuer),
          clientId: 'admin-panel',
          scopes: const ['openid', 'profile', 'email'],
          httpClient: keycloak.client,
        );
      });

      test('authorization URL uses PKCE S256, state and Polish login page', () async {
        final url = await protocol.authorizationUrl(
          redirectUri: redirect,
          state: 'st',
          codeVerifier: 'v' * 64,
        );
        expect(url.path, endsWith('/protocol/openid-connect/auth'));
        final q = url.queryParameters;
        expect(q['client_id'], 'admin-panel');
        expect(q['response_type'], 'code');
        expect(q['redirect_uri'], 'http://localhost:5173/');
        expect(q['state'], 'st');
        expect(q['code_challenge_method'], 'S256');
        expect(q['code_challenge'], isNotEmpty);
        expect(q['code_challenge'], isNot('v' * 64));
        expect(q['ui_locales'], 'pl');
        expect(q['scope'], 'openid profile email');
      });

      test('exchanges the code with the code verifier', () async {
        final tokens = await protocol.exchangeCode(
          redirectUri: redirect,
          state: 'st',
          codeVerifier: 'verifier',
          callbackParameters: const {'code': 'abc', 'state': 'st'},
        );
        expect(tokens.accessToken, 'access-1');
        expect(tokens.refreshToken, 'refresh-1');
        expect(tokens.idToken, 'id-1');
        expect(tokens.accessTokenExpiry.isAfter(DateTime.now()), isTrue);
        final body = keycloak.lastTokenRequest.bodyFields;
        expect(body['grant_type'], 'authorization_code');
        expect(body['code'], 'abc');
        expect(body['code_verifier'], 'verifier');
        expect(body['client_id'], 'admin-panel');
        expect(body.containsKey('client_secret'), isFalse);
      });

      test('a token response without an access token is an error', () async {
        keycloak.tokenResponse = {'token_type': 'Bearer', 'expires_in': 300};
        await expectLater(
          protocol.exchangeCode(
            redirectUri: redirect,
            state: 'st',
            codeVerifier: 'verifier',
            callbackParameters: const {'code': 'abc', 'state': 'st'},
          ),
          throwsStateError,
        );
      });

      test('refresh uses the refresh token', () async {
        final tokens = await protocol.refresh('old-refresh');
        expect(tokens.accessToken, 'access-1');
        final body = keycloak.lastTokenRequest.bodyFields;
        expect(body['grant_type'], 'refresh_token');
        expect(body['refresh_token'], 'old-refresh');
      });

      test('invalid_grant on refresh means the session is over', () async {
        keycloak.tokenResponse = {
          'error': 'invalid_grant',
          'error_description': 'Session not active',
        };
        await expectLater(protocol.refresh('old'), throwsA(isA<SessionExpiredException>()));
      });

      test('other refresh errors are rethrown (user stays signed in offline)', () async {
        keycloak.tokenResponse = {'error': 'temporarily_unavailable'};
        await expectLater(protocol.refresh('old'), throwsA(isNot(isA<SessionExpiredException>())));
      });

      test('logout URL carries the id token and the return address', () async {
        final url = await protocol.logoutUrl(idToken: 'id-1', postLogoutRedirectUri: redirect);
        expect(url!.path, endsWith('/protocol/openid-connect/logout'));
        expect(url.queryParameters['id_token_hint'], 'id-1');
        expect(url.queryParameters['post_logout_redirect_uri'], 'http://localhost:5173/');
      });
    });

    group('WebOidcClient (browser redirects)', () {
      late FakeBrowserEnvironment browser;
      late _RecordingProtocol protocol;
      late WebOidcClient client;

      setUp(() {
        browser = FakeBrowserEnvironment('http://localhost:5173/#/drivers');
        protocol = _RecordingProtocol();
        client = WebOidcClient(protocol: protocol, browser: browser, random: Random(1));
      });

      test('coming back from the bfcache cancels the pending login (button unlocks)', () async {
        final future = client.login();
        Object? error;
        unawaited(future.then<void>((_) {}, onError: (Object e) => error = e));
        await pumpEventQueue();
        expect(error, isNull);

        browser.restorePageFromCache();
        await pumpEventQueue();
        expect(error, isA<LoginCancelledException>());
      });

      test('redirect URI is the root of the panel', () {
        browser.currentUrl = Uri.parse('https://ca-admin.example.io/#/rides');
        expect(client.redirectUri.toString(), 'https://ca-admin.example.io/');
      });

      test('login remembers state + verifier in the tab and leaves for Keycloak', () async {
        final future = client.login();
        await pumpEventQueue();
        expect(browser.navigations.single.host, 'keycloak');
        final pending =
            jsonDecode(browser.session[WebOidcClient.pendingLoginKey]!) as Map<String, Object?>;
        expect(pending['state'], protocol.lastState);
        expect((pending['code_verifier']! as String).length, 64);
        expect(protocol.lastRedirect.toString(), 'http://localhost:5173/');
        var completed = false;
        future.ignore();
        unawaited(future.then((_) => completed = true));
        await pumpEventQueue();
        expect(completed, isFalse, reason: 'the page unloads, the login finishes after redirect');
      });

      test('a normal start (no code in the address) does nothing', () async {
        expect(await client.completeRedirect(), isNull);
        expect(browser.currentUrl.toString(), 'http://localhost:5173/#/drivers');
      });

      test('finishes the login and removes the code from the address bar', () async {
        browser.session[WebOidcClient.pendingLoginKey] = jsonEncode({
          'state': 'st',
          'code_verifier': 'ver',
        });
        browser.currentUrl = Uri.parse(
          'http://localhost:5173/?state=st&session_state=x&iss=y&code=abc#/drivers',
        );
        final tokens = await client.completeRedirect();
        expect(tokens!.accessToken, 'from-code');
        expect(protocol.exchanged, {
          'state': 'st',
          'session_state': 'x',
          'iss': 'y',
          'code': 'abc',
        });
        expect(protocol.lastVerifier, 'ver');
        expect(browser.currentUrl.toString(), 'http://localhost:5173/#/drivers');
        expect(browser.session, isEmpty);
      });

      test('state mismatch is rejected (CSRF protection)', () async {
        browser.session[WebOidcClient.pendingLoginKey] = jsonEncode({
          'state': 'mine',
          'code_verifier': 'ver',
        });
        browser.currentUrl = Uri.parse('http://localhost:5173/?state=other&code=abc');
        await expectLater(client.completeRedirect(), throwsA(isA<LoginRedirectException>()));
        expect(protocol.exchanged, isNull);
        expect(browser.currentUrl.query, isEmpty);
      });

      test('a code without a login started in this tab is rejected', () async {
        browser.currentUrl = Uri.parse('http://localhost:5173/?state=st&code=abc');
        await expectLater(
          client.completeRedirect(),
          throwsA(
            isA<LoginRedirectException>().having((e) => e.reason, 'reason', 'no_pending_login'),
          ),
        );
      });

      test('an error from Keycloak is reported', () async {
        browser.currentUrl = Uri.parse('http://localhost:5173/?error=access_denied&state=st');
        await expectLater(
          client.completeRedirect(),
          throwsA(
            isA<LoginRedirectException>()
                .having((e) => e.reason, 'reason', 'access_denied')
                .having((e) => e.toString(), 'text', contains('access_denied')),
          ),
        );
      });

      test('refresh is delegated to the protocol', () async {
        expect((await client.refresh('r')).accessToken, 'refreshed-r');
      });

      test('logout opens the Keycloak logout page; without an id token it does nothing', () async {
        await client.endSession(null);
        expect(browser.navigations, isEmpty);
        await client.endSession('id-1');
        expect(browser.navigations.single.toString(), 'http://keycloak/logout?id=id-1');
        protocol.noLogout = true;
        await client.endSession('id-2');
        expect(browser.navigations, hasLength(1));
      });
    });

    group('SessionTokenStorage', () {
      test('round trip and clear', () async {
        final browser = FakeBrowserEnvironment();
        final storage = SessionTokenStorage(browser);
        expect(await storage.read(), isNull);
        final tokens = tokensWith();
        await storage.write(tokens);
        expect((await storage.read())!.accessToken, tokens.accessToken);
        await storage.clear();
        expect(await storage.read(), isNull);
      });

      test('corrupted value forces a new login', () async {
        final browser = FakeBrowserEnvironment()..session[SessionTokenStorage.key] = '{broken';
        expect(await SessionTokenStorage(browser).read(), isNull);
        expect(browser.session, isEmpty);
      });
    });

    group('runtime config', () {
      final page = Uri.parse('http://localhost:5173/#/drivers');

      Future<AppConfig> load(http.Response Function() respond) =>
          loadAdminConfig(MockClient((request) async => respond()), page);

      test('config.json overrides the build-time defaults', () async {
        final client = MockClient((request) async {
          expect(request.url.toString(), 'http://localhost:5173/config.json');
          return http.Response(
            jsonEncode({
              'apiBaseUrl': 'https://ca-api.example.io',
              'oidcIssuer': 'https://ca-keycloak.example.io/realms/podwozka',
            }),
            200,
          );
        });
        final config = await loadAdminConfig(client, page);
        expect(config.apiBaseUrl, 'https://ca-api.example.io');
        expect(config.oidcIssuer, 'https://ca-keycloak.example.io/realms/podwozka');
        expect(config.clientId, 'admin-panel');
      });

      test('missing file, bad JSON, empty values or network error → local defaults', () async {
        for (final respond in <http.Response Function()>[
          () => http.Response('nope', 404),
          () => http.Response('[1, 2]', 200),
          () => http.Response('{not json', 200),
          () => http.Response(jsonEncode({'apiBaseUrl': ' ', 'oidcIssuer': null}), 200),
          () => throw http.ClientException('offline'),
        ]) {
          final config = await load(respond);
          expect(config.apiBaseUrl, 'http://localhost:8000');
          expect(config.oidcIssuer, 'http://localhost:8080/realms/podwozka');
        }
      });
    });

    group('bootstrapAdmin', () {
      test('normal start: config + fresh storage, nobody signed in', () async {
        final keycloak = FakeKeycloak()..configJson = jsonEncode({'apiBaseUrl': 'https://api.x'});
        final browser = FakeBrowserEnvironment();
        final overrides = await bootstrapAdmin(browser: browser, httpClient: keycloak.client);
        expect(overrides, hasLength(3));
        expect(browser.session, isEmpty);
      });

      test('redirect back from Keycloak stores the tokens for the session', () async {
        final keycloak = FakeKeycloak();
        final browser = FakeBrowserEnvironment('http://localhost:5173/?state=st&code=abc')
          ..session[WebOidcClient.pendingLoginKey] = jsonEncode({
            'state': 'st',
            'code_verifier': 'ver',
          });
        await bootstrapAdmin(browser: browser, httpClient: keycloak.client);
        final stored = await SessionTokenStorage(browser).read();
        expect(stored!.accessToken, 'access-1');
        expect(keycloak.lastTokenRequest.bodyFields['code_verifier'], 'ver');
        expect(browser.currentUrl.toString(), 'http://localhost:5173/');
      });

      test('a failed redirect leaves the user signed out (login screen)', () async {
        final keycloak = FakeKeycloak();
        final browser = FakeBrowserEnvironment('http://localhost:5173/?state=st&code=abc');
        await bootstrapAdmin(browser: browser, httpClient: keycloak.client);
        expect(await SessionTokenStorage(browser).read(), isNull);
      });

      test('an `error=` callback is reported to the login screen, not swallowed', () async {
        final keycloak = FakeKeycloak();
        final browser = FakeBrowserEnvironment('http://localhost:5173/?error=access_denied');
        final overrides = await bootstrapAdmin(browser: browser, httpClient: keycloak.client);
        expect(overrides, hasLength(4));
        final container = ProviderContainer(overrides: overrides);
        addTearDown(container.dispose);
        expect(
          container.read(loginRedirectErrorProvider),
          'Logowanie zostało anulowane lub odrzucone.',
        );
      });

      test('error messages are Polish and never show raw exceptions', () {
        expect(
          loginRedirectErrorMessage(const LoginRedirectException('state_mismatch')),
          contains('nieaktualny'),
        );
        expect(
          loginRedirectErrorMessage(const LoginRedirectException('server_error')),
          contains('server_error'),
        );
        expect(loginRedirectErrorMessage(Exception('boom')), isNot(contains('boom')));
      });
    });
  });
}

class _RecordingProtocol implements OidcProtocol {
  String? lastState;
  String? lastVerifier;
  Uri lastRedirect = Uri();
  Map<String, String>? exchanged;
  bool noLogout = false;

  @override
  Future<Uri> authorizationUrl({
    required Uri redirectUri,
    required String state,
    required String codeVerifier,
  }) async {
    lastState = state;
    lastVerifier = codeVerifier;
    lastRedirect = redirectUri;
    return Uri.parse('http://keycloak/auth?state=$state');
  }

  @override
  Future<AuthTokens> exchangeCode({
    required Uri redirectUri,
    required String state,
    required String codeVerifier,
    required Map<String, String> callbackParameters,
  }) async {
    exchanged = callbackParameters;
    lastVerifier = codeVerifier;
    return AuthTokens(accessToken: 'from-code', accessTokenExpiry: DateTime.now());
  }

  @override
  Future<AuthTokens> refresh(String refreshToken) async =>
      AuthTokens(accessToken: 'refreshed-$refreshToken', accessTokenExpiry: DateTime.now());

  @override
  Future<Uri?> logoutUrl({required String idToken, required Uri postLogoutRedirectUri}) async =>
      noLogout ? null : Uri.parse('http://keycloak/logout?id=$idToken');
}
