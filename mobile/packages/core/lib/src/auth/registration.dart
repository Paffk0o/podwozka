import 'package:dio/dio.dart';
import 'package:podwozka_api/podwozka_api.dart';

import '../api/api_dio.dart';
import '../api/api_error.dart';

/// Creates the account (`POST /api/v1/auth/register`). Anonymous: the request is marked
/// `skipAuth`, so the interceptor neither attaches a token nor tries to refresh one.
/// Throws [DioException]; show [registrationErrorMessage] to the user.
Future<void> registerAccount(AuthApi api, RegisterRequest request) =>
    api.register(registerRequest: request, extra: const {skipAuthKey: true});

/// Polish message for a failed registration.
String registrationErrorMessage(Object error) {
  if (error is DioException) {
    final status = error.response?.statusCode;
    switch (status) {
      case 409:
        // The backend tells which value is taken (e-mail or phone number).
        final data = error.response?.data;
        final detail = data is Map ? data['detail'] : null;
        if (detail is String && detail.trim().isNotEmpty) return detail.trim();
        return 'Konto z tym adresem e-mail już istnieje';
      case 429:
        return 'Zbyt wiele prób rejestracji. Spróbuj ponownie za godzinę.';
      case 503:
        return 'Rejestracja jest chwilowo niedostępna. Spróbuj za kilka minut.';
      case 422:
        final data = error.response?.data;
        final detail = data is Map ? data['detail'] : null;
        if (detail is String && detail.trim().isNotEmpty) return detail.trim();
        if (detail is List && detail.isNotEmpty) {
          final first = detail.first;
          if (first is Map && first['msg'] is String) {
            return (first['msg'] as String).replaceFirst(RegExp(r'^Value error, '), '');
          }
        }
        return 'Sprawdź wprowadzone dane.';
    }
    if (error.response == null) {
      return 'Brak połączenia z serwerem. Sprawdź internet i spróbuj ponownie.';
    }
    return apiErrorMessage(error);
  }
  return 'Nie udało się założyć konta. Spróbuj ponownie.';
}
