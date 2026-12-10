@Tags(['widget'])
library;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'credentials_login_screen_test.dart' show FakeLoginController, input;
import 'fake_http.dart';

Future<({FakeLoginController auth, FakeHttp http})> pumpRegister(
  WidgetTester tester, {
  FakeHttp? http,
  RegisterRequestSignupAppEnum signupApp = RegisterRequestSignupAppEnum.driver,
}) async {
  final fakeHttp = http ?? FakeHttp(status: 201, json: {'user_id': 'u-1'});
  final auth = FakeLoginController();
  final dio = Dio(BaseOptions(baseUrl: 'https://api.example'))..httpClientAdapter = fakeHttp;
  final router = GoRouter(
    initialLocation: AuthRoutes.register,
    routes: [
      GoRoute(
        path: AuthRoutes.register,
        builder: (_, _) => RegisterScreen(
          title: 'Załóż konto',
          subtitle: 'Kilka danych i jedziesz.',
          signupApp: signupApp,
        ),
      ),
      GoRoute(path: AuthRoutes.login, builder: (_, _) => const Text('EKRAN LOGOWANIA')),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authControllerProvider.overrideWith(() => auth),
        podwozkaApiProvider.overrideWithValue(PodwozkaApi(dio: dio, interceptors: const [])),
      ],
      child: MaterialApp.router(theme: podwozkaTheme(Brightness.light), routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return (auth: auth, http: fakeHttp);
}

Future<void> fillValid(WidgetTester tester, {String password = 'Haslo1234'}) async {
  await tester.enterText(input('Imię'), ' Anna ');
  await tester.enterText(input('Nazwisko'), 'Nowak');
  await tester.enterText(input('E-mail'), ' Anna@Example.pl ');
  await tester.enterText(input('Telefon'), '+48 600 100 200');
  await tester.enterText(input('Hasło'), password);
  await tester.enterText(input('Powtórz hasło'), password);
}

Future<void> submit(WidgetTester tester) async {
  await tester.ensureVisible(find.widgetWithText(FilledButton, 'Załóż konto'));
  await tester.tap(find.widgetWithText(FilledButton, 'Załóż konto'));
  await tester.pumpAndSettle();
}

void main() {
  group('Registration screen', () {
    testWidgets('shows every field and the link back to login', (tester) async {
      await pumpRegister(tester);

      for (final label in ['Imię', 'Nazwisko', 'E-mail', 'Telefon', 'Hasło', 'Powtórz hasło']) {
        expect(find.widgetWithText(PodwozkaTextField, label), findsOneWidget, reason: label);
      }
      expect(find.text('Masz już konto? Zaloguj się'), findsOneWidget);
    });

    testWidgets('invalid input shows Polish errors and calls nothing', (tester) async {
      final (:auth, :http) = await pumpRegister(tester);

      await tester.enterText(input('E-mail'), 'anna@x.pl');
      await tester.enterText(input('Hasło'), 'abcdefgh');
      await tester.enterText(input('Powtórz hasło'), 'inne');
      await tester.enterText(input('Telefon'), '12');
      await submit(tester);

      expect(find.text('Podaj imię.'), findsOneWidget);
      expect(find.text('Podaj nazwisko.'), findsOneWidget);
      expect(find.text('Hasło musi zawierać literę i cyfrę.'), findsOneWidget);
      expect(find.text('Hasła nie są takie same.'), findsOneWidget);
      expect(find.textContaining('Podaj poprawny numer'), findsOneWidget);
      expect(http.requests, isEmpty);
      expect(auth.calls, isEmpty);
    });

    testWidgets('a password equal to the e-mail is rejected', (tester) async {
      await pumpRegister(tester);

      await tester.enterText(input('E-mail'), 'anna1234@x.pl');
      await tester.enterText(input('Hasło'), 'anna1234@x.pl');
      await submit(tester);

      expect(find.text('Hasło nie może być takie samo jak e-mail.'), findsOneWidget);
    });

    testWidgets('success registers anonymously, then logs in with the same credentials', (
      tester,
    ) async {
      final (:auth, :http) = await pumpRegister(tester);

      await fillValid(tester);
      await submit(tester);

      final request = http.requests.single;
      expect(request.uri.path, '/api/v1/auth/register');
      expect(request.options.headers.containsKey('Authorization'), isFalse);
      expect(request.body, contains('"email":"Anna@Example.pl"'));
      expect(request.body, contains('"first_name":"Anna"'));
      expect(request.body, contains('"phone":"+48600100200"'));
      expect(request.body, contains('"signup_app":"driver"'));
      expect(auth.calls, [('Anna@Example.pl', 'Haslo1234')]);
      expect(find.byType(InlineMessage), findsNothing);
    });

    testWidgets('the passenger app sends signup_app=passenger', (tester) async {
      final (:auth, :http) = await pumpRegister(
        tester,
        signupApp: RegisterRequestSignupAppEnum.passenger,
      );

      await fillValid(tester);
      await submit(tester);

      expect(http.requests.single.body, contains('"signup_app":"passenger"'));
      expect(auth.calls, hasLength(1));
    });

    testWidgets('an empty phone is rejected and nothing is sent', (tester) async {
      final (:auth, :http) = await pumpRegister(tester);

      await fillValid(tester);
      await tester.enterText(input('Telefon'), '');
      await submit(tester);

      expect(find.text('Podaj numer telefonu.'), findsOneWidget);
      expect(http.requests, isEmpty);
      expect(auth.calls, isEmpty);
    });

    testWidgets('a bare 9-digit phone is sent normalised to E.164', (tester) async {
      final (:auth, :http) = await pumpRegister(tester);

      await fillValid(tester);
      await tester.enterText(input('Telefon'), '600 100 200');
      await submit(tester);

      expect(http.requests.single.body, contains('"phone":"+48600100200"'));
      expect(auth.calls, hasLength(1));
    });

    for (final (status, body, message) in <(int, Object, String)>[
      (
        409,
        {'detail': 'Konto z tym adresem e-mail już istnieje'},
        'Konto z tym adresem e-mail już istnieje',
      ),
      (
        409,
        {'detail': 'Konto z tym numerem telefonu już istnieje'},
        'Konto z tym numerem telefonu już istnieje',
      ),
      (422, {'detail': 'Hasło jest za słabe'}, 'Hasło jest za słabe'),
      (429, {'detail': 'limit'}, 'Zbyt wiele prób rejestracji. Spróbuj ponownie za godzinę.'),
      (503, {'detail': 'down'}, 'Rejestracja jest chwilowo niedostępna. Spróbuj za kilka minut.'),
    ]) {
      testWidgets('HTTP $status shows "$message" and does not log in', (tester) async {
        final (:auth, :http) = await pumpRegister(
          tester,
          http: FakeHttp(status: status, json: body),
        );

        await fillValid(tester);
        await submit(tester);

        expect(find.text(message), findsOneWidget);
        expect(auth.calls, isEmpty);
        expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNotNull);
      });
    }

    testWidgets('no network shows the connection message', (tester) async {
      final (:auth, http: _) = await pumpRegister(
        tester,
        http: FakeHttp(failure: DioExceptionType.connectionError),
      );

      await fillValid(tester);
      await submit(tester);

      expect(find.textContaining('Brak połączenia z serwerem'), findsOneWidget);
      expect(auth.calls, isEmpty);
    });

    testWidgets('account created but login fails: tells the user to sign in manually', (
      tester,
    ) async {
      final (:auth, :http) = await pumpRegister(tester);
      auth.failure = const LoginNetworkException();

      await fillValid(tester);
      await submit(tester);

      expect(http.requests, hasLength(1));
      expect(find.textContaining('Konto zostało założone'), findsOneWidget);
    });

    testWidgets('the link goes back to the login screen', (tester) async {
      await pumpRegister(tester);

      await tester.ensureVisible(find.text('Masz już konto? Zaloguj się'));
      await tester.tap(find.text('Masz już konto? Zaloguj się'));
      await tester.pumpAndSettle();

      expect(find.text('EKRAN LOGOWANIA'), findsOneWidget);
    });
  });
}
