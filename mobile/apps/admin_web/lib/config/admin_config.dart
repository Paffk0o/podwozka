import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:podwozka_core/podwozka_core.dart';

/// Keycloak client of the panel (public, PKCE).
const adminClientId = 'admin-panel';

/// Build-time defaults (`--dart-define`), used by `flutter run` without `config.json`.
const _defaultApi = String.fromEnvironment('API_BASE_URL', defaultValue: 'http://localhost:8000');
const _defaultIssuer = String.fromEnvironment(
  'OIDC_ISSUER',
  defaultValue: 'http://localhost:8080/realms/podwozka',
);

/// Builds the app config. [apiBaseUrl] / [oidcIssuer] override the build-time defaults.
AppConfig adminConfig({String? apiBaseUrl, String? oidcIssuer}) => AppConfig(
  appName: 'Podwózka — panel admina',
  apiBaseUrl: _nonEmpty(apiBaseUrl) ?? _defaultApi,
  oidcIssuer: _nonEmpty(oidcIssuer) ?? _defaultIssuer,
  clientId: adminClientId,
  // Not used on the web (redirects go to the panel's own address), required by AppConfig.
  redirectScheme: 'https',
);

/// Runtime configuration: `config.json` next to `index.html`, written by the container's
/// entrypoint from environment variables, so ONE image works locally and on staging.
/// Missing / broken file (e.g. `flutter run`) → build-time defaults.
Future<AppConfig> loadAdminConfig(http.Client client, Uri pageUrl) async {
  try {
    final response = await client.get(pageUrl.resolve('config.json'));
    if (response.statusCode != 200) return adminConfig();
    final json = jsonDecode(response.body);
    if (json is! Map<String, Object?>) return adminConfig();
    return adminConfig(
      apiBaseUrl: json['apiBaseUrl'] as String?,
      oidcIssuer: json['oidcIssuer'] as String?,
    );
  } on Object {
    return adminConfig();
  }
}

String? _nonEmpty(String? value) {
  final trimmed = value?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}
