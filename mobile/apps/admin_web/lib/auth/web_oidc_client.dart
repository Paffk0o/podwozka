import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:podwozka_core/podwozka_core.dart';

import 'browser_environment.dart';
import 'oidc_protocol.dart';

/// Thrown when Keycloak sent the user back with an error or the redirect did not match
/// the login attempt started in this tab (e.g. an old bookmarked `?code=` link).
class LoginRedirectException implements Exception {
  const LoginRedirectException(this.reason);

  final String reason;

  @override
  String toString() => 'LoginRedirectException: $reason';
}

/// [OidcClient] for Flutter Web: full-page redirect to Keycloak (Authorization Code + PKCE).
///
/// 1. [login] stores `state` + `code_verifier` in sessionStorage and leaves the app.
/// 2. Keycloak redirects back to [redirectUri] with `?code=...&state=...`; the app starts
///    again and `main()` calls [completeRedirect], which exchanges the code for tokens.
/// 3. [refresh] uses the refresh token; [endSession] opens Keycloak's logout page.
class WebOidcClient implements OidcClient {
  WebOidcClient({
    required OidcProtocol protocol,
    required BrowserEnvironment browser,
    Random? random,
  }) : _protocol = protocol,
       _browser = browser,
       _random = random ?? Random.secure();

  static const pendingLoginKey = 'podwozka.admin.pending_login';

  final OidcProtocol _protocol;
  final BrowserEnvironment _browser;
  final Random _random;

  /// The panel's root address (`https://host/`): Keycloak redirects here after login
  /// and logout. Must match the `admin-panel` client (`redirectUris`, `post.logout...`).
  Uri get redirectUri {
    final current = _browser.currentUrl;
    return Uri(scheme: current.scheme, host: current.host, port: current.port, path: '/');
  }

  @override
  Future<AuthTokens> login() async {
    final state = _randomString(32);
    final codeVerifier = _randomString(64);
    final url = await _protocol.authorizationUrl(
      redirectUri: redirectUri,
      state: state,
      codeVerifier: codeVerifier,
    );
    _browser.writeSession(
      pendingLoginKey,
      jsonEncode({'state': state, 'code_verifier': codeVerifier}),
    );
    // The page unloads; the login finishes in [completeRedirect] after the redirect back.
    // If the user comes back with the browser's „back” button the page is restored from the
    // bfcache as it was (button still „logging in”): treat it as a cancelled login.
    final cancelled = Completer<AuthTokens>();
    _browser.onPageRestored(() {
      if (!cancelled.isCompleted) cancelled.completeError(const LoginCancelledException());
    });
    _browser.navigateTo(url);
    return cancelled.future;
  }

  /// Finishes a login when the page was opened by Keycloak's redirect.
  /// Returns null when the address has no login response (a normal start of the app).
  Future<AuthTokens?> completeRedirect() async {
    final url = _browser.currentUrl;
    final params = url.queryParameters;
    if (!params.containsKey('code') && !params.containsKey('error')) return null;

    // Never leave the one-time code in the address bar / history.
    _browser.replaceUrl(url.removeQuery());
    final pending = _browser.readSession(pendingLoginKey);
    _browser.removeSession(pendingLoginKey);

    final error = params['error'];
    if (error != null) throw LoginRedirectException(error);
    if (pending == null) throw const LoginRedirectException('no_pending_login');
    final stored = jsonDecode(pending) as Map<String, Object?>;
    if (stored['state'] != params['state']) {
      throw const LoginRedirectException('state_mismatch');
    }
    return _protocol.exchangeCode(
      redirectUri: redirectUri,
      state: stored['state']! as String,
      codeVerifier: stored['code_verifier']! as String,
      callbackParameters: params,
    );
  }

  @override
  Future<AuthTokens> refresh(String refreshToken) => _protocol.refresh(refreshToken);

  @override
  Future<void> endSession(String? idToken) async {
    if (idToken == null) return;
    final url = await _protocol.logoutUrl(idToken: idToken, postLogoutRedirectUri: redirectUri);
    if (url != null) _browser.navigateTo(url);
  }

  String _randomString(int length) {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';
    return List.generate(length, (_) => chars[_random.nextInt(chars.length)]).join();
  }
}

extension on Uri {
  Uri removeQuery() => Uri(
    scheme: scheme,
    userInfo: userInfo,
    host: host,
    port: port,
    path: path,
    fragment: hasFragment ? fragment : null,
  );
}
