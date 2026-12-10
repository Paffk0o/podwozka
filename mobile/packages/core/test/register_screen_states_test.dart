@Tags(['widget'])
library;

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'credentials_login_screen_test.dart' show input;
import 'register_flow_fakes.dart';
import 'register_screen_test.dart' show fillValid, pumpRegister, submit;

const _created = {'user_id': 'u-1'};
final _submitButton = find.widgetWithText(FilledButton, 'Załóż konto');

/// Lets Dio's async chain reach the transport without settling (a spinner never settles).
Future<void> _advance(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

bool _submitEnabled(WidgetTester tester) =>
    tester.widget<FilledButton>(find.byType(FilledButton)).onPressed != null;

bool _linkEnabled(WidgetTester tester) =>
    tester
        .widget<TextButton>(find.widgetWithText(TextButton, 'Masz już konto? Zaloguj się'))
        .onPressed !=
    null;

Iterable<bool> _fieldsEnabled(WidgetTester tester) =>
    tester.widgetList<TextField>(find.byType(TextField)).map((field) => field.enabled ?? true);

bool _obscured(WidgetTester tester, String label) => tester
    .widget<EditableText>(
      find.descendant(
        of: find.widgetWithText(PodwozkaTextField, label),
        matching: find.byType(EditableText),
      ),
    )
    .obscureText;

void main() {
  group('Registration screen: request in flight', () {
    testWidgets('locks the form, shows a spinner and ignores a second tap or Enter', (
      tester,
    ) async {
      final http = GatedHttp(status: 201, json: _created)..gate = Completer<void>();
      final (:auth, http: _) = await pumpRegister(tester, http: http);
      await fillValid(tester);

      await tester.ensureVisible(_submitButton);
      await tester.tap(_submitButton);
      await _advance(tester);

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(_submitEnabled(tester), isFalse);
      expect(_linkEnabled(tester), isFalse);
      expect(_fieldsEnabled(tester), everyElement(isFalse));
      expect(_fieldsEnabled(tester), hasLength(6));

      await tester.tap(find.byType(FilledButton), warnIfMissed: false);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _advance(tester);
      expect(http.started, 1);

      http.gate!.complete();
      await tester.pumpAndSettle();
      expect(http.started, 1);
      expect(auth.calls, hasLength(1));
    });

    testWidgets('stays locked during the automatic login that follows the registration', (
      tester,
    ) async {
      final (:auth, :http) = await pumpRegister(tester);
      final loginGate = auth.gate = Completer<void>();
      await fillValid(tester);

      await tester.ensureVisible(_submitButton);
      await tester.tap(_submitButton);
      await _advance(tester);

      expect(http.requests, hasLength(1));
      expect(auth.calls, hasLength(1), reason: 'the login has started and is waiting');
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(_submitEnabled(tester), isFalse);
      expect(_linkEnabled(tester), isFalse);
      expect(_fieldsEnabled(tester), everyElement(isFalse));

      loginGate.complete();
      await tester.pumpAndSettle();
      expect(_submitEnabled(tester), isTrue);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('after an error the typed data stays and a retry succeeds without the message', (
      tester,
    ) async {
      final (:auth, :http) = await pumpRegister(
        tester,
        http: GatedHttp(status: 409, json: {'detail': 'Konto z tym numerem telefonu już istnieje'}),
      );
      await fillValid(tester);
      await submit(tester);

      expect(find.text('Konto z tym numerem telefonu już istnieje'), findsOneWidget);
      expect(find.text(' Anna '), findsOneWidget);
      expect(find.text('Nowak'), findsOneWidget);
      expect(find.text('Haslo1234'), findsNWidgets(2));
      expect(_fieldsEnabled(tester), everyElement(isTrue));

      http
        ..status = 201
        ..json = _created;
      await submit(tester);

      expect(http.requests, hasLength(2));
      expect(http.requests.last.body, contains('"email":"Anna@Example.pl"'));
      expect(find.byType(InlineMessage), findsNothing);
      expect(auth.calls, [('Anna@Example.pl', 'Haslo1234')]);
    });

    testWidgets('the error disappears as soon as the next attempt starts', (tester) async {
      final http = GatedHttp(status: 500);
      await pumpRegister(tester, http: http);
      await fillValid(tester);
      await submit(tester);
      expect(find.byType(InlineMessage), findsOneWidget);

      http
        ..status = 201
        ..json = _created
        ..gate = Completer<void>();
      await tester.ensureVisible(_submitButton);
      await tester.tap(_submitButton);
      await tester.pump();

      expect(find.byType(InlineMessage), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      http.gate!.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('the Enter key on the last field sends the form', (tester) async {
      final (:auth, :http) = await pumpRegister(tester);
      await fillValid(tester); // the repeated password is filled (and focused) last

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(http.requests, hasLength(1));
      expect(auth.calls, hasLength(1));
    });

    testWidgets('leaving the screen during the request does not throw', (tester) async {
      final http = GatedHttp(status: 201, json: _created)..gate = Completer<void>();
      await pumpRegister(tester, http: http);
      await fillValid(tester);
      await tester.ensureVisible(_submitButton);
      await tester.tap(_submitButton);
      await _advance(tester);

      GoRouter.of(tester.element(find.byType(RegisterScreen))).go(AuthRoutes.login);
      await tester.pumpAndSettle();
      expect(find.text('EKRAN LOGOWANIA'), findsOneWidget);

      http.gate!.complete();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('EKRAN LOGOWANIA'), findsOneWidget);
      expect(http.started, 1);
    });
  });

  group('Registration screen: error messages', () {
    for (final (name, http, message) in <(String, GatedHttp, String)>[
      (
        '422 with the FastAPI detail list drops the "Value error, " prefix',
        GatedHttp(
          status: 422,
          json: {
            'detail': [
              {
                'type': 'value_error',
                'loc': ['body', 'password'],
                'msg': 'Value error, Hasło jest zbyt popularne',
              },
            ],
          },
        ),
        'Hasło jest zbyt popularne',
      ),
      (
        '422 with a detail list item without msg',
        GatedHttp(
          status: 422,
          json: {
            'detail': [
              {'type': 'missing'},
            ],
          },
        ),
        'Sprawdź wprowadzone dane.',
      ),
      (
        '422 with an empty detail list',
        GatedHttp(status: 422, json: {'detail': <Object>[]}),
        'Sprawdź wprowadzone dane.',
      ),
      ('422 without detail', GatedHttp(status: 422), 'Sprawdź wprowadzone dane.'),
      ('409 without detail', GatedHttp(status: 409), 'Konto z tym adresem e-mail już istnieje'),
      (
        '500 shows the generic server message',
        GatedHttp(status: 500, json: {'detail': 'Traceback (most recent call last)'}),
        'Problem po stronie serwera. Spróbuj za chwilę.',
      ),
      (
        'timeout is reported as a connection problem',
        GatedHttp(failure: DioExceptionType.receiveTimeout),
        'Brak połączenia z serwerem. Sprawdź internet i spróbuj ponownie.',
      ),
    ]) {
      testWidgets(name, (tester) async {
        final (:auth, http: _) = await pumpRegister(tester, http: http);

        await fillValid(tester);
        await submit(tester);

        expect(find.text(message), findsOneWidget);
        expect(find.textContaining('Traceback'), findsNothing);
        expect(auth.calls, isEmpty);
        expect(_submitEnabled(tester), isTrue);
        expect(_linkEnabled(tester), isTrue);
      });
    }

    testWidgets('account created, but the login fails with a typed error: manual login hint', (
      tester,
    ) async {
      final (:auth, :http) = await pumpRegister(tester);
      auth.failure = const LoginFailedException('token endpoint answered 500');

      await fillValid(tester);
      await submit(tester);

      expect(
        find.text('Konto zostało założone, ale nie udało się zalogować. Zaloguj się ręcznie.'),
        findsOneWidget,
      );
      expect(find.textContaining('500'), findsNothing);
      expect(http.requests, hasLength(1));
      expect(_submitEnabled(tester), isTrue);
    });

    testWidgets('account created, but the login throws an unknown error: no technical details', (
      tester,
    ) async {
      final (:auth, :http) = await pumpRegister(tester);
      auth.failure = StateError('secure storage exploded');

      await fillValid(tester);
      await submit(tester);

      expect(find.text('Konto zostało założone. Zaloguj się ręcznie.'), findsOneWidget);
      expect(find.textContaining('exploded'), findsNothing);
      expect(tester.takeException(), isNull);
      expect(http.requests, hasLength(1));
      expect(_submitEnabled(tester), isTrue);
    });
  });

  group('Registration screen: password visibility', () {
    testWidgets('the eye icon toggles both password fields together', (tester) async {
      await pumpRegister(tester);
      await tester.ensureVisible(find.byTooltip('Pokaż hasło'));

      expect(_obscured(tester, 'Hasło'), isTrue);
      expect(_obscured(tester, 'Powtórz hasło'), isTrue);

      await tester.tap(find.byTooltip('Pokaż hasło'));
      await tester.pump();
      expect(_obscured(tester, 'Hasło'), isFalse);
      expect(_obscured(tester, 'Powtórz hasło'), isFalse);
      expect(find.byTooltip('Ukryj hasło'), findsOneWidget);

      await tester.tap(find.byTooltip('Ukryj hasło'));
      await tester.pump();
      expect(_obscured(tester, 'Hasło'), isTrue);
      expect(_obscured(tester, 'Powtórz hasło'), isTrue);
    });

    testWidgets('toggling the eye keeps the typed password', (tester) async {
      await pumpRegister(tester);
      await tester.enterText(input('Hasło'), 'Haslo1234');
      await tester.ensureVisible(find.byTooltip('Pokaż hasło'));

      await tester.tap(find.byTooltip('Pokaż hasło'));
      await tester.pump();

      expect(find.text('Haslo1234'), findsOneWidget);
    });
  });
}
