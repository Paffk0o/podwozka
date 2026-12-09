/// Why an in-app (password) login failed. The UI maps each type to a Polish message
/// (see `loginErrorMessage`).
sealed class LoginException implements Exception {
  const LoginException();
}

/// Wrong e-mail or password.
class InvalidCredentialsException extends LoginException {
  const InvalidCredentialsException();

  @override
  String toString() => 'InvalidCredentialsException';
}

/// The account is disabled or temporarily locked (too many wrong passwords).
class AccountLockedException extends LoginException {
  const AccountLockedException();

  @override
  String toString() => 'AccountLockedException';
}

/// The server could not be reached (no network, timeout, TLS problem).
class LoginNetworkException extends LoginException {
  const LoginNetworkException();

  @override
  String toString() => 'LoginNetworkException';
}

/// Any other failure (unexpected response, misconfiguration, refused plain-http issuer).
class LoginFailedException extends LoginException {
  const LoginFailedException(this.reason);

  final String reason;

  @override
  String toString() => 'LoginFailedException: $reason';
}

/// Polish message for the login form for any error from the sign-in call.
String loginErrorMessage(Object error) => switch (error) {
  InvalidCredentialsException() => 'Nieprawidłowy e-mail lub hasło',
  AccountLockedException() => 'Konto zablokowane — spróbuj za kilka minut',
  LoginNetworkException() => 'Brak połączenia z serwerem. Sprawdź internet i spróbuj ponownie.',
  _ => 'Nie udało się zalogować. Spróbuj ponownie za chwilę.',
};
