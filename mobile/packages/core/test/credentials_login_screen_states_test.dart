@Tags(['widget'])
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'credentials_login_screen_test.dart' show input, pumpLogin;

const _generic = 'Nie udało się zalogować. Spróbuj ponownie za chwilę.';
final _loginButton = find.widgetWithText(FilledButton, 'Zaloguj się');

Future<void> _signIn(WidgetTester tester) async {
  await tester.enterText(input('E-mail'), 'anna@x.pl');
  await tester.enterText(input('Hasło'), 'Haslo1234');
  await tester.tap(_loginButton);
}

void main() {
  group('In-app login screen: states', () {
    for (final (name, error, leaked) in <(String, Object, String)>[
      ('LoginFailedException', const LoginFailedException('token endpoint answered 500'), '500'),
      ('an unknown error', StateError('platform channel exploded'), 'exploded'),
    ]) {
      testWidgets('$name shows the generic message without technical details', (tester) async {
        final fake = await pumpLogin(tester);
        fake.failure = error;

        await _signIn(tester);
        await tester.pumpAndSettle();

        expect(find.text(_generic), findsOneWidget);
        expect(find.textContaining(leaked), findsNothing);
        expect(find.textContaining('Exception'), findsNothing);
        expect(find.textContaining('Error'), findsNothing);
        expect(find.text('anna@x.pl'), findsOneWidget);
        expect(tester.widget<FilledButton>(_loginButton).onPressed, isNotNull);
      });
    }

    testWidgets('while signing in the fields and the register link are locked', (tester) async {
      final fake = await pumpLogin(tester);
      fake.gate = Completer<void>();

      await _signIn(tester);
      await tester.pump();

      final fields = tester.widgetList<TextField>(find.byType(TextField));
      expect(fields, hasLength(2));
      expect(fields.map((field) => field.enabled), everyElement(isFalse));
      final link = find.widgetWithText(TextButton, 'Nie masz konta? Załóż konto');
      expect(tester.widget<TextButton>(link).onPressed, isNull);

      fake.gate!.complete();
      await tester.pumpAndSettle();
      expect(
        tester.widgetList<TextField>(find.byType(TextField)).map((field) => field.enabled),
        everyElement(isTrue),
      );
      expect(tester.widget<TextButton>(link).onPressed, isNotNull);
    });

    testWidgets('a second Enter while signing in does not send the request again', (tester) async {
      final fake = await pumpLogin(tester);
      fake.gate = Completer<void>();
      await tester.enterText(input('E-mail'), 'anna@x.pl');
      await tester.enterText(input('Hasło'), 'Haslo1234');

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();

      expect(fake.calls, hasLength(1));
      fake.gate!.complete();
      await tester.pumpAndSettle();
      expect(fake.calls, hasLength(1));
    });

    testWidgets('a retry after a failure clears the message at once', (tester) async {
      final fake = await pumpLogin(tester);
      fake.failure = const InvalidCredentialsException();
      await _signIn(tester);
      await tester.pumpAndSettle();
      expect(find.text('Nieprawidłowy e-mail lub hasło'), findsOneWidget);

      fake
        ..failure = null
        ..gate = Completer<void>();
      await tester.tap(_loginButton);
      await tester.pump();

      expect(find.byType(InlineMessage), findsNothing);
      expect(fake.calls, hasLength(2));
      fake.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(InlineMessage), findsNothing);
    });
  });
}
