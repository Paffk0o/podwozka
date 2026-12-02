import 'package:http/http.dart' as http;
import 'package:openid_client/openid_client.dart' as oidc;
import 'package:podwozka_core/podwozka_core.dart';

/// OIDC protocol operations (Authorization Code + PKCE) against Keycloak.
/// The browser side (redirects, session storage) is in [WebOidcClient].
abstract interface class OidcProtocol {
  /// Keycloak login page address for this login attempt.
  Future<Uri> authorizationUrl({
    required Uri redirectUri,
    required String state,
    required String codeVerifier,
  });

  /// Exchanges the `code` from the redirect for tokens.
  /// [callbackParameters] = query parameters Keycloak appended to [redirectUri].
  Future<AuthTokens> exchangeCode({
    required Uri redirectUri,
    required String state,
    required String codeVerifier,
    required Map<String, String> callbackParameters,
  });

  /// New tokens for a refresh token. Throws [SessionExpiredException] when Keycloak says
  /// the session is over (`invalid_grant`); other errors (network) are rethrown.
  Future<AuthTokens> refresh(String refreshToken);

  /// RP-initiated logout address (ends the Keycloak SSO session), or null if unsupported.
  Future<Uri?> logoutUrl({required String idToken, required Uri postLogoutRedirectUri});
}

/// [OidcProtocol] implemented with `package:openid_client` (discovery, PKCE challenge,
/// token endpoint, error parsing). Works in the browser through `package:http`.
class OpenIdClientProtocol implements OidcProtocol {
  OpenIdClientProtocol({
    required Uri issuer,
    required String clientId,
    required List<String> scopes,
    http.Client? httpClient,
  }) : _issuerUri = issuer,
       _clientId = clientId,
       _scopes = scopes,
       _httpClient = httpClient;

  final Uri _issuerUri;
  final String _clientId;
  final List<String> _scopes;
  final http.Client? _httpClient;
  Future<oidc.Client>? _client;

  Future<oidc.Client> _getClient() => _client ??= oidc.Issuer.discover(
    _issuerUri,
    httpClient: _httpClient,
  ).then((issuer) => oidc.Client(issuer, _clientId, httpClient: _httpClient));

  Future<oidc.Flow> _flow(Uri redirectUri, String state, String codeVerifier) async =>
      oidc.Flow.authorizationCodeWithPKCE(
        await _getClient(),
        state: state,
        scopes: _scopes,
        codeVerifier: codeVerifier,
        additionalParameters: const {'ui_locales': 'pl'},
      )..redirectUri = redirectUri;

  @override
  Future<Uri> authorizationUrl({
    required Uri redirectUri,
    required String state,
    required String codeVerifier,
  }) async => (await _flow(redirectUri, state, codeVerifier)).authenticationUri;

  @override
  Future<AuthTokens> exchangeCode({
    required Uri redirectUri,
    required String state,
    required String codeVerifier,
    required Map<String, String> callbackParameters,
  }) async {
    final flow = await _flow(redirectUri, state, codeVerifier);
    final credential = await flow.callback(callbackParameters);
    return _toTokens(await credential.getTokenResponse());
  }

  @override
  Future<AuthTokens> refresh(String refreshToken) async {
    final credential = (await _getClient()).createCredential(refreshToken: refreshToken);
    try {
      return _toTokens(await credential.getTokenResponse(true));
    } on oidc.OpenIdException catch (e) {
      if (e.code == 'invalid_grant') throw const SessionExpiredException();
      rethrow;
    }
  }

  @override
  Future<Uri?> logoutUrl({required String idToken, required Uri postLogoutRedirectUri}) async {
    final endpoint = (await _getClient()).issuer.metadata.endSessionEndpoint;
    return endpoint?.replace(
      queryParameters: {
        ...endpoint.queryParameters,
        'id_token_hint': idToken,
        'post_logout_redirect_uri': postLogoutRedirectUri.toString(),
      },
    );
  }

  AuthTokens _toTokens(oidc.TokenResponse response) {
    final json = response.toJson();
    final accessToken = json['access_token'];
    if (accessToken is! String) {
      throw StateError('Keycloak returned no access token');
    }
    return AuthTokens(
      accessToken: accessToken,
      accessTokenExpiry: response.expiresAt ?? DateTime.now().add(const Duration(minutes: 5)),
      refreshToken: json['refresh_token'] as String?,
      idToken: json['id_token'] as String?,
    );
  }
}
