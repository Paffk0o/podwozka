import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const issuer = 'http://localhost:8080/realms/podwozka';

/// Keycloak-like discovery + token endpoint served by a [MockClient].
class FakeKeycloak {
  final List<http.Request> requests = [];

  /// Body returned by the token endpoint; `error` → HTTP 400 with an OAuth error.
  Map<String, Object?> tokenResponse = {
    'access_token': 'access-1',
    'refresh_token': 'refresh-1',
    'id_token': 'id-1',
    'token_type': 'Bearer',
    'expires_in': 300,
  };

  /// Body of `/config.json` (null = 404).
  String? configJson;

  late final http.Client client = MockClient((request) async {
    requests.add(request);
    final path = request.url.path;
    if (path.endsWith('/.well-known/openid-configuration')) {
      return _json(request, {
        'issuer': issuer,
        'authorization_endpoint': '$issuer/protocol/openid-connect/auth',
        'token_endpoint': '$issuer/protocol/openid-connect/token',
        'end_session_endpoint': '$issuer/protocol/openid-connect/logout',
        'jwks_uri': '$issuer/protocol/openid-connect/certs',
        'scopes_supported': ['openid', 'profile', 'email', 'roles'],
        'response_types_supported': ['code'],
        'subject_types_supported': ['public'],
        'id_token_signing_alg_values_supported': ['RS256'],
        'token_endpoint_auth_methods_supported': ['client_secret_post', 'none'],
      });
    }
    if (path.endsWith('/token')) {
      final error = tokenResponse['error'];
      return _json(request, tokenResponse, status: error == null ? 200 : 400);
    }
    if (path.endsWith('/config.json')) {
      final body = configJson;
      return body == null ? http.Response('not found', 404) : http.Response(body, 200);
    }
    return http.Response('unexpected ${request.url}', 500);
  });

  http.Request get lastTokenRequest => requests.lastWhere((r) => r.url.path.endsWith('/token'));

  static http.Response _json(http.Request request, Map<String, Object?> body, {int status = 200}) =>
      http.Response(
        jsonEncode(body),
        status,
        headers: {'content-type': 'application/json'},
        request: request,
      );
}
