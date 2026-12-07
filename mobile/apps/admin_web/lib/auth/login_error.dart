import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'web_oidc_client.dart';

/// Why the login that Keycloak just redirected back from failed (Polish, for the login
/// screen); null = no failed login. Set by `bootstrapAdmin` only when there was an error.
final loginRedirectErrorProvider = Provider<String?>((ref) => null);

/// Polish message for an error from finishing the login redirect (`error=` from Keycloak, a
/// `state` mismatch, a failed code exchange…).
String loginRedirectErrorMessage(Object error) {
  if (error is LoginRedirectException) {
    return switch (error.reason) {
      'access_denied' => 'Logowanie zostało anulowane lub odrzucone.',
      'no_pending_login' ||
      'state_mismatch' => 'Link logowania jest nieaktualny. Zaloguj się ponownie.',
      final reason => 'Logowanie nie powiodło się (kod: $reason). Spróbuj ponownie.',
    };
  }
  return 'Nie udało się dokończyć logowania. Sprawdź połączenie i spróbuj ponownie.';
}
