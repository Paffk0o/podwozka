@Tags(['widget'])
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podwozka_core/podwozka_core.dart';

/// Controller whose in-app login the test controls.
class FakeLoginController extends AuthController {
  final calls = <(String, String)>[];
  Object? failure;
  Completer<void>? gate;

  @override
  Future<AuthTokens?> build() async => null;

  @override
  Future<void> loginWithPassword({required String email, required String password}) async {
    calls.add((email, password));
    await gate?.future;
    final error = failure;
    if (error != null) throw error;
  }
}

Finder input(String label) => find.descendant(
  of: find.widgetWithText(PodwozkaTextField, label),
  matching: find.byType(TextFormField),
);

Future<FakeLoginController> pumpLogin(
  WidgetTester tester, {
  String registerLabel = 'Nie masz konta? Załóż konto',
}) async {
  final fake = FakeLoginController();
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => CredentialsLoginScreen(
          title: 'Podwózka',
          subtitle: 'Przejazdy w Twojej gminie.',
          registerLabel: registerLabel,
        ),
      ),
      GoRoute(path: AuthRoutes.register, builder: (_, _) => const Text('EKRAN REJESTRACJI')),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [authControllerProvider.overrideWith(() => fake)],
      child: MaterialApp.router(theme: podwozkaTheme(Brightness.light), routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return fake;
}

void main() {
  group('In-app login screen', () {
    testWidgets('shows the hero, both fields, the button and the register link', (tester) async {
      await pumpLogin(tester);

      expect(find.text('Podwózka'), findsOneWidget);
      expect(find.text('Przejazdy w Twojej gminie.'), findsOneWidget);
      expect(find.text('E-mail'), findsOneWidget);
      expect(find.text('Hasło'), findsOneWidget);
      expect(find.text('Zaloguj się'), findsOneWidget);
      expect(find.text('Nie masz konta? Załóż konto'), findsOneWidget);
    });

    testWidgets('empty or malformed input shows validation errors and sends nothing', (
      tester,
    ) async {
      final fake = await pumpLogin(tester);

      await tester.tap(find.text('Zaloguj się'));
      await tester.pump();
      expect(find.text('Podaj adres e-mail.'), findsOneWidget);
      expect(find.text('Podaj hasło.'), findsOneWidget);

      await tester.enterText(input('E-mail'), 'anna');
      await tester.tap(find.text('Zaloguj się'));
      await tester.pump();
      expect(find.text('Podaj poprawny adres e-mail.'), findsOneWidget);
      expect(fake.calls, isEmpty);
    });

    testWidgets('submits the trimmed e-mail and the password as typed', (tester) async {
      final fake = await pumpLogin(tester);

      await tester.enterText(input('E-mail'), ' anna@x.pl ');
      await tester.enterText(input('Hasło'), ' Haslo1234');
      await tester.tap(find.text('Zaloguj się'));
      await tester.pump();

      expect(fake.calls, [('anna@x.pl', ' Haslo1234')]);
      expect(find.byType(InlineMessage), findsNothing);
    });

    testWidgets('the keyboard action on the password field submits the form', (tester) async {
      final fake = await pumpLogin(tester);

      await tester.enterText(input('E-mail'), 'anna@x.pl');
      await tester.enterText(input('Hasło'), 'Haslo1234');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();

      expect(fake.calls, hasLength(1));
    });

    testWidgets('the eye icon shows and hides the password', (tester) async {
      await pumpLogin(tester);
      bool obscured() => tester
          .widget<EditableText>(
            find.descendant(
              of: find.widgetWithText(PodwozkaTextField, 'Hasło'),
              matching: find.byType(EditableText),
            ),
          )
          .obscureText;

      expect(obscured(), isTrue);
      await tester.tap(find.byTooltip('Pokaż hasło'));
      await tester.pump();
      expect(obscured(), isFalse);
      expect(find.byTooltip('Ukryj hasło'), findsOneWidget);
    });

    testWidgets('while signing in the button shows a spinner and cannot be pressed twice', (
      tester,
    ) async {
      final fake = await pumpLogin(tester);
      final gate = fake.gate = Completer<void>();

      await tester.enterText(input('E-mail'), 'anna@x.pl');
      await tester.enterText(input('Hasło'), 'Haslo1234');
      await tester.tap(find.text('Zaloguj się'));
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Zaloguj się'), findsOneWidget);
      expect(fake.calls, hasLength(1));
    });

    for (final (error, message) in <(Object, String)>[
      (const InvalidCredentialsException(), 'Nieprawidłowy e-mail lub hasło'),
      (const AccountLockedException(), 'Konto zablokowane — spróbuj za kilka minut'),
      (
        const LoginNetworkException(),
        'Brak połączenia z serwerem. Sprawdź internet i spróbuj ponownie.',
      ),
    ]) {
      testWidgets('shows "$message" inline and keeps what the user typed', (tester) async {
        final fake = await pumpLogin(tester);
        fake.failure = error;

        await tester.enterText(input('E-mail'), 'anna@x.pl');
        await tester.enterText(input('Hasło'), 'Haslo1234');
        await tester.tap(find.text('Zaloguj się'));
        await tester.pumpAndSettle();

        expect(find.text(message), findsOneWidget);
        expect(find.text('anna@x.pl'), findsOneWidget);
        expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNotNull);
      });
    }

    testWidgets('the register link opens the registration screen', (tester) async {
      await pumpLogin(tester, registerLabel: 'Nie masz konta? Załóż konto kierowcy');

      await tester.tap(find.text('Nie masz konta? Załóż konto kierowcy'));
      await tester.pumpAndSettle();

      expect(find.text('EKRAN REJESTRACJI'), findsOneWidget);
    });

    testWidgets('does not overflow when the keyboard leaves little room', (tester) async {
      tester.view.physicalSize = const Size(800, 700);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await pumpLogin(tester);

      await tester.enterText(input('E-mail'), 'anna@x.pl');
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('Zaloguj się'), findsOneWidget);
    });
  });
}
