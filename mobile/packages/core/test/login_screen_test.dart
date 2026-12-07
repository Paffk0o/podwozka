@Tags(['widget'])
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_core/podwozka_core.dart';

/// Auth controller whose state and login call the test controls.
class FakeAuthController extends AuthController {
  FakeAuthController(this.initial);

  final AsyncValue<AuthTokens?> initial;
  int logins = 0;
  bool failLogin = false;

  @override
  Future<AuthTokens?> build() => switch (initial) {
    AsyncError(:final error, :final stackTrace) => Future.error(error, stackTrace),
    AsyncLoading() => Completer<AuthTokens?>().future,
    AsyncData(:final value) => Future.value(value),
  };

  @override
  Future<void> login() async {
    logins++;
    if (failLogin) state = AsyncError(Exception('boom'), StackTrace.empty);
  }
}

Future<FakeAuthController> _pump(WidgetTester tester, AsyncValue<AuthTokens?> auth) async {
  final fake = FakeAuthController(auth);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [authControllerProvider.overrideWith(() => fake)],
      child: MaterialApp(
        theme: podwozkaTheme(Brightness.light),
        home: const LoginScreen(title: 'Podwózka Kierowca', subtitle: 'Jeździj w swojej gminie.'),
      ),
    ),
  );
  await tester.pump();
  return fake;
}

void main() {
  group('Login screen', () {
    testWidgets('renders title, subtitle and the login button', (tester) async {
      await _pump(tester, const AsyncData(null));

      expect(find.text('Podwózka Kierowca'), findsOneWidget);
      expect(find.text('Jeździj w swojej gminie.'), findsOneWidget);
      expect(find.text('Zaloguj się lub załóż konto'), findsOneWidget);
      expect(find.byType(InlineMessage), findsNothing);
    });

    testWidgets('tapping the button starts the login', (tester) async {
      final fake = await _pump(tester, const AsyncData(null));

      await tester.tap(find.text('Zaloguj się lub załóż konto'));
      await tester.pump();

      expect(fake.logins, 1);
    });

    testWidgets('a failed login shows an error message and the button stays usable', (
      tester,
    ) async {
      final fake = await _pump(tester, const AsyncData(null));
      fake.failLogin = true;

      await tester.tap(find.text('Zaloguj się lub załóż konto'));
      await tester.pump();

      expect(find.textContaining('Nie udało się zalogować'), findsOneWidget);
      await tester.tap(find.text('Zaloguj się lub załóż konto'));
      expect(fake.logins, 2);
    });

    testWidgets('while logging in the button is disabled and shows a spinner', (tester) async {
      final fake = await _pump(tester, const AsyncLoading());

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Zaloguj się lub załóż konto'), findsNothing);
      expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
      expect(fake.logins, 0);
    });
  });
}
