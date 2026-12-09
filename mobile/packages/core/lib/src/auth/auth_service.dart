import 'dart:async';

import 'auth_tokens.dart';
import 'token_storage.dart';

/// Thrown when the user closed the login page without signing in.
class LoginCancelledException implements Exception {
  const LoginCancelledException();
}

/// Thrown when the session can no longer be refreshed (user must log in again).
class SessionExpiredException implements Exception {
  const SessionExpiredException();
}

/// Talks to the OIDC provider (Keycloak). Abstract so tests and Flutter Web
/// (admin panel) can provide their own implementation.
abstract interface class OidcClient {
  Future<AuthTokens> login();
  Future<AuthTokens> refresh(String refreshToken);
  Future<void> endSession(String? idToken);
}

/// An [OidcClient] that can sign the user in with e-mail and password inside the app
/// (OAuth password grant), e.g. [PasswordOidcClient]. The browser-based clients (admin
/// panel) do not implement it and keep the no-argument [OidcClient.login].
abstract interface class CredentialsOidcClient implements OidcClient {
  Future<AuthTokens> loginWithPassword({required String username, required String password});

  /// Ends the Keycloak session of [refreshToken] (best effort, no browser involved).
  Future<void> revokeSession(String? refreshToken);
}

/// Owns the session: login, logout, and a valid access token on demand.
class AuthService {
  AuthService({required OidcClient oidc, required TokenStorage storage, DateTime Function()? clock})
    : _oidc = oidc,
      _storage = storage,
      _clock = clock ?? DateTime.now;

  final OidcClient _oidc;
  final TokenStorage _storage;
  final DateTime Function() _clock;

  AuthTokens? _tokens;
  bool _loaded = false;
  Future<AuthTokens>? _refreshInFlight;

  /// Bumped on every login, logout and expired session. Work started in an older epoch
  /// (a token refresh, reading the storage) must not write its result into the new session —
  /// otherwise a refresh that finishes after logout would sign the user back in.
  int _epoch = 0;

  final _changes = StreamController<AuthTokens?>.broadcast();

  /// Emits new tokens after login/refresh and `null` after logout / expired session.
  Stream<AuthTokens?> get changes => _changes.stream;

  Future<AuthTokens?> currentTokens() async {
    if (!_loaded) {
      final epoch = _epoch;
      final stored = await _storage.read();
      if (!_loaded && epoch == _epoch) {
        _tokens = stored;
        _loaded = true;
      }
    }
    return _tokens;
  }

  Future<AuthTokens> login() => _finishLogin(_oidc.login());

  /// Signs in with e-mail and password (in-app login). Needs an [OidcClient] that implements
  /// [CredentialsOidcClient]; the failures are the typed exceptions of `login_exceptions.dart`.
  Future<AuthTokens> loginWithPassword({required String username, required String password}) {
    final oidc = _oidc;
    if (oidc is! CredentialsOidcClient) {
      throw UnsupportedError('This OIDC client has no password login');
    }
    return _finishLogin(oidc.loginWithPassword(username: username, password: password));
  }

  Future<AuthTokens> _finishLogin(Future<AuthTokens> request) async {
    final tokens = await request;
    _epoch++;
    _refreshInFlight = null;
    await _save(tokens);
    return tokens;
  }

  /// Returns a non-expired access token, refreshing it if needed.
  /// Concurrent callers share one refresh request (Keycloak rotates refresh tokens,
  /// so two parallel refreshes would invalidate each other).
  /// Throws [SessionExpiredException] if the user has to log in again.
  Future<String> validAccessToken({bool forceRefresh = false}) async {
    final tokens = await currentTokens();
    if (tokens == null) throw const SessionExpiredException();
    if (!forceRefresh && !tokens.isExpiringSoon(now: _clock())) {
      return tokens.accessToken;
    }
    final refreshed = await (_refreshInFlight ??= _startRefresh(tokens));
    return refreshed.accessToken;
  }

  Future<AuthTokens> _startRefresh(AuthTokens tokens) {
    late final Future<AuthTokens> inFlight;
    inFlight = _refresh(tokens, _epoch).whenComplete(() {
      if (identical(_refreshInFlight, inFlight)) _refreshInFlight = null;
    });
    return inFlight;
  }

  Future<AuthTokens> _refresh(AuthTokens tokens, int epoch) async {
    final refreshToken = tokens.refreshToken;
    if (refreshToken == null) {
      if (epoch == _epoch) await _expire();
      throw const SessionExpiredException();
    }
    final AuthTokens refreshed;
    try {
      refreshed = await _oidc.refresh(refreshToken);
    } on SessionExpiredException {
      // A stale refresh must not end a session that started after it (another login).
      if (epoch == _epoch) await _expire();
      rethrow;
    }
    // Logged out (or in as someone else) while the request was in flight: drop the tokens.
    if (epoch != _epoch) throw const SessionExpiredException();
    await _save(refreshed);
    return refreshed;
  }

  Future<void> logout() async {
    final current = await currentTokens();
    await _expire();
    try {
      final oidc = _oidc;
      if (oidc is CredentialsOidcClient) {
        await oidc.revokeSession(current?.refreshToken);
      } else {
        await oidc.endSession(current?.idToken);
      }
    } on Object {
      // Local logout already happened; ending the Keycloak SSO session is best-effort.
    }
  }

  Future<void> _save(AuthTokens tokens) async {
    _tokens = tokens;
    _loaded = true;
    await _storage.write(tokens);
    _changes.add(tokens);
  }

  Future<void> _expire() async {
    _epoch++;
    _refreshInFlight = null;
    _tokens = null;
    _loaded = true;
    await _storage.clear();
    _changes.add(null);
  }

  Future<void> dispose() => _changes.close();
}
