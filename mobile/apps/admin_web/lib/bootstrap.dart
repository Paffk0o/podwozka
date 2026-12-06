import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:http/http.dart' as http;
import 'package:podwozka_core/podwozka_core.dart';

import 'auth/browser_environment.dart';
import 'auth/login_error.dart';
import 'auth/oidc_protocol.dart';
import 'auth/session_token_storage.dart';
import 'auth/web_oidc_client.dart';
import 'config/admin_config.dart';

/// Everything that must happen before the first frame: runtime config (`config.json`) and,
/// when Keycloak just redirected back, exchanging the login code for tokens.
/// Returns the provider overrides for `ProviderScope`.
Future<List<Override>> bootstrapAdmin({
  required BrowserEnvironment browser,
  required http.Client httpClient,
}) async {
  final config = await loadAdminConfig(httpClient, browser.currentUrl);
  final oidc = WebOidcClient(
    protocol: OpenIdClientProtocol(
      issuer: Uri.parse(config.oidcIssuer),
      clientId: config.clientId,
      scopes: config.scopes,
      httpClient: httpClient,
    ),
    browser: browser,
  );
  final storage = SessionTokenStorage(browser);
  String? loginError;
  try {
    final tokens = await oidc.completeRedirect();
    if (tokens != null) await storage.write(tokens);
  } on Object catch (error) {
    // The user lands on the login screen again — with the reason shown there.
    debugPrint('Login redirect failed: $error');
    loginError = loginRedirectErrorMessage(error);
  }
  return [
    if (loginError != null) loginRedirectErrorProvider.overrideWithValue(loginError),
    appConfigProvider.overrideWithValue(config),
    oidcClientProvider.overrideWithValue(oidc),
    tokenStorageProvider.overrideWithValue(storage),
  ];
}
