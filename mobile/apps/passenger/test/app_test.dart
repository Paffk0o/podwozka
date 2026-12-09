@Tags(['widget'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_passenger/app.dart';
import 'package:podwozka_core/podwozka_core.dart';

/// Keycloak that rejects every password (no network, no session to restore).
class _RejectingOidc implements CredentialsOidcClient {
  int attempts = 0;

  @override
  Future<AuthTokens> login() => throw UnsupportedError('browser login');

  @override
  Future<AuthTokens> loginWithPassword({required String username, required String password}) {
    attempts++;
    throw const InvalidCredentialsException();
  }

  @override
  Future<AuthTokens> refresh(String refreshToken) => throw const SessionExpiredException();

  @override
  Future<void> endSession(String? idToken) async {}

  @override
  Future<void> revokeSession(String? refreshToken) async {}
}

Future<_RejectingOidc> _pumpApp(WidgetTester tester) async {
  final oidc = _RejectingOidc();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appConfigProvider.overrideWithValue(AppConfig.passenger()),
        tokenStorageProvider.overrideWithValue(InMemoryTokenStorage()),
        oidcClientProvider.overrideWithValue(oidc),
      ],
      child: const PassengerApp(),
    ),
  );
  await tester.pumpAndSettle();
  return oidc;
}

Finder _input(String label) => find.descendant(
  of: find.widgetWithText(PodwozkaTextField, label),
  matching: find.byType(TextFormField),
);

void main() {
  group('Passenger app: login and registration screens', () {
    testWidgets('signed-out user sees the in-app login form, not a browser button', (tester) async {
      await _pumpApp(tester);

      expect(find.text('E-mail'), findsOneWidget);
      expect(find.text('Hasło'), findsOneWidget);
      expect(find.text('Zaloguj się'), findsOneWidget);
      expect(find.text('Nie masz konta? Załóż konto'), findsOneWidget);
      expect(find.text('Zaloguj się lub załóż konto'), findsNothing);
    });

    testWidgets('wrong credentials show an inline error and keep the user on the form', (
      tester,
    ) async {
      final oidc = await _pumpApp(tester);

      await tester.enterText(_input('E-mail'), 'ktos@example.pl');
      await tester.enterText(_input('Hasło'), 'zle-haslo1');
      await tester.tap(find.text('Zaloguj się'));
      await tester.pumpAndSettle();

      expect(oidc.attempts, 1);
      expect(find.text('Nieprawidłowy e-mail lub hasło'), findsOneWidget);
      expect(find.text('Zaloguj się'), findsOneWidget);
    });

    testWidgets('the link opens the registration screen and back', (tester) async {
      await _pumpApp(tester);

      await tester.ensureVisible(find.text('Nie masz konta? Załóż konto'));
      await tester.tap(find.text('Nie masz konta? Załóż konto'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FilledButton, 'Załóż konto'), findsOneWidget);
      expect(find.text('Powtórz hasło'), findsOneWidget);

      await tester.ensureVisible(find.text('Masz już konto? Zaloguj się'));
      await tester.tap(find.text('Masz już konto? Zaloguj się'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FilledButton, 'Zaloguj się'), findsOneWidget);
    });
  });
}
