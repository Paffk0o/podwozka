/// Client-side checks for the login and registration forms. They mirror the backend
/// (`RegisterRequest`) so the user sees the problem before the request; the backend stays
/// the authority. Each returns a Polish message or null.
final _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
final _registrationPhonePattern = RegExp(r'^\+?[0-9 ]{9,15}$');

String? validateEmail(String? value) {
  final text = value?.trim() ?? '';
  if (text.isEmpty) return 'Podaj adres e-mail.';
  if (!_emailPattern.hasMatch(text)) return 'Podaj poprawny adres e-mail.';
  return null;
}

/// The login form only needs a non-empty password (the rules apply at registration).
String? validateLoginPassword(String? value) => (value ?? '').isEmpty ? 'Podaj hasło.' : null;

/// At least 8 characters, a letter and a digit, not equal to the e-mail.
String? validateNewPassword(String? value, {String? email}) {
  final text = value ?? '';
  if (text.isEmpty) return 'Podaj hasło.';
  if (text.length < 8) return 'Hasło musi mieć co najmniej 8 znaków.';
  if (text.length > 128) return 'Hasło może mieć najwyżej 128 znaków.';
  if (!RegExp(r'\p{L}', unicode: true).hasMatch(text) || !RegExp(r'\d').hasMatch(text)) {
    return 'Hasło musi zawierać literę i cyfrę.';
  }
  if (email != null && text.toLowerCase() == email.trim().toLowerCase()) {
    return 'Hasło nie może być takie samo jak e-mail.';
  }
  return null;
}

String? validatePasswordRepeat(String? value, String password) {
  if ((value ?? '').isEmpty) return 'Powtórz hasło.';
  return value == password ? null : 'Hasła nie są takie same.';
}

/// First or last name: 1–100 characters.
String? validatePersonName(String? value, {required String label}) {
  final text = value?.trim() ?? '';
  if (text.isEmpty) return 'Podaj $label.';
  if (text.length > 100) return '$label może mieć najwyżej 100 znaków.';
  return null;
}

/// Optional phone (empty is fine): `+` and 9–15 digits/spaces, as the backend expects.
String? validateOptionalPhone(String? value) {
  final text = value?.trim() ?? '';
  if (text.isEmpty) return null;
  return _registrationPhonePattern.hasMatch(text)
      ? null
      : 'Podaj poprawny numer, np. +48 600 100 200.';
}
