import 'package:dio/dio.dart';

import '../config/app_config.dart';
import 'auth_service.dart';
import 'auth_tokens.dart';
import 'login_exceptions.dart';

/// [OidcClient] for the mobile apps: the user types e-mail and password in the app and we
/// exchange them for tokens directly at Keycloak's token endpoint (OAuth password grant,
/// `directAccessGrantsEnabled` on `passenger-app` / `driver-app`). No browser involved.
///
/// Uses its own plain [Dio] — never the API client with the auth interceptor.
class PasswordOidcClient implements CredentialsOidcClient {
  PasswordOidcClient(this._config, {Dio? dio, DateTime Function()? clock})
    : _dio = dio ?? _defaultDio(),
      _clock = clock ?? DateTime.now;

  final AppConfig _config;
  final Dio _dio;
  final DateTime Function() _clock;

  static Dio _defaultDio() => Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 20),
      sendTimeout: const Duration(seconds: 20),
      contentType: Headers.formUrlEncodedContentType,
      headers: const {'Accept': 'application/json'},
    ),
  );

  String get _protocolUrl => '${_config.oidcIssuer}/protocol/openid-connect';

  /// Plain http is refused unless the app was started with ALLOW_INSECURE_HTTP (local dev).
  void _requireSecureIssuer() {
    final scheme = Uri.parse(_config.oidcIssuer).scheme;
    if (scheme != 'https' && !_config.allowInsecureHttp) {
      throw const LoginFailedException('OIDC issuer must use https');
    }
  }

  /// The no-argument browser login does not exist here — see [loginWithPassword].
  @override
  Future<AuthTokens> login() =>
      throw UnsupportedError('PasswordOidcClient signs in with loginWithPassword');

  @override
  Future<AuthTokens> loginWithPassword({required String username, required String password}) async {
    _requireSecureIssuer();
    final response = await _post('/token', {
      'grant_type': 'password',
      'client_id': _config.clientId,
      'username': username,
      'password': password,
      'scope': _config.scopes.join(' '),
    });
    final status = response.statusCode ?? 0;
    if (status == 200) return _toTokens(response.data);
    final (error, description) = _errorOf(response.data);
    final text = description.toLowerCase();
    if (error == 'invalid_grant' || status == 401) {
      // Keycloak reports a locked or disabled account as invalid_grant too — only the
      // description tells it apart from a wrong password.
      if (text.contains('disabled') || text.contains('locked')) {
        throw const AccountLockedException();
      }
      if (text.contains('not fully set up')) {
        throw const LoginFailedException('account is not fully set up');
      }
      throw const InvalidCredentialsException();
    }
    throw LoginFailedException('token endpoint answered $status ${error ?? ''}'.trim());
  }

  @override
  Future<AuthTokens> refresh(String refreshToken) async {
    _requireSecureIssuer();
    final response = await _post('/token', {
      'grant_type': 'refresh_token',
      'client_id': _config.clientId,
      'refresh_token': refreshToken,
    });
    final status = response.statusCode ?? 0;
    if (status == 200) return _toTokens(response.data);
    // invalid_grant = refresh token expired or revoked (logout elsewhere, password change).
    // Anything else (5xx, no network) is rethrown so the user is NOT logged out offline.
    if (status == 400 && _errorOf(response.data).$1 == 'invalid_grant') {
      throw const SessionExpiredException();
    }
    throw DioException.badResponse(
      statusCode: status,
      requestOptions: response.requestOptions,
      response: response,
    );
  }

  /// No browser: ends the SSO session with a back-channel POST (best effort).
  @override
  Future<void> endSession(String? idToken) async {}

  @override
  Future<void> revokeSession(String? refreshToken) async {
    if (refreshToken == null) return;
    _requireSecureIssuer();
    await _post('/logout', {'client_id': _config.clientId, 'refresh_token': refreshToken});
  }

  Future<Response<Object?>> _post(String path, Map<String, String> form) async {
    try {
      return await _dio.post<Object?>(
        '$_protocolUrl$path',
        data: form,
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          // Keycloak answers 400/401 with a JSON error — we interpret those ourselves.
          validateStatus: (_) => true,
        ),
      );
    } on DioException catch (e) {
      if (path == '/token' && form['grant_type'] == 'password') {
        throw switch (e.type) {
          DioExceptionType.badResponse ||
          DioExceptionType.cancel => LoginFailedException('request failed: ${e.type.name}'),
          _ => const LoginNetworkException(),
        };
      }
      rethrow;
    }
  }

  (String?, String) _errorOf(Object? data) {
    if (data is Map) {
      return (data['error'] as String?, (data['error_description'] as String?) ?? '');
    }
    return (null, '');
  }

  AuthTokens _toTokens(Object? data) {
    if (data is! Map || data['access_token'] is! String) {
      throw const LoginFailedException('token response has no access token');
    }
    final expiresIn = data['expires_in'];
    return AuthTokens(
      accessToken: data['access_token'] as String,
      accessTokenExpiry: _clock().add(
        Duration(seconds: expiresIn is num ? expiresIn.toInt() : 300),
      ),
      refreshToken: data['refresh_token'] as String?,
      idToken: data['id_token'] as String?,
    );
  }
}
