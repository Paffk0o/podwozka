@Tags(['widget'])
library;

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'auth_service_test.dart' show FakeCredentialsOidcClient;
import 'credentials_login_screen_test.dart' show input;
import 'register_flow_fakes.dart';

/// Token storage whose first read waits: the session is "being restored" meanwhile.
class _GatedStorage extends InMemoryTokenStorage {
  final _gate = Completer<void>();

  void release() => _gate.complete();

  @override
  Future<AuthTokens?> read() async {
    await _gate.future;
    return super.read();
  }
}

const _config = AppConfig(
  appName: 'Podwózka',
  apiBaseUrl: 'https://api.example',
  oidcIssuer: 'https://auth.example/realms/podwozka',
  clientId: 'passenger-app',
  redirectScheme: 'pl.podwozka.passenger',
);

final _routerProvider = Provider<GoRouter>(
  (ref) => createAuthRouter(
    ref,
    login: const CredentialsLoginScreen(title: 'Podwózka', subtitle: 'Przejazdy w gminie.'),
    register: const RegisterScreen(
      title: 'Załóż konto',
      subtitle: 'Kilka danych.',
      signupApp: RegisterRequestSignupAppEnum.passenger,
    ),
    homePath: '/home',
    routes: [GoRoute(path: '/home', builder: (_, _) => const _HomeScreen())],
  ),
);

class _HomeScreen extends ConsumerWidget {
  const _HomeScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    body: Column(
      children: [
        const Text('EKRAN HOME'),
        TextButton(
          onPressed: () => ref.read(authControllerProvider.notifier).logout(),
          child: const Text('Wyloguj'),
        ),
      ],
    ),
  );
}

class _App extends ConsumerWidget {
  const _App();

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp.router(
    theme: podwozkaTheme(Brightness.light),
    routerConfig: ref.watch(_routerProvider),
  );
}

class _Harness {
  _Harness(this.oidc, this.storage, this.http);

  final FakeCredentialsOidcClient oidc;
  final InMemoryTokenStorage storage;
  final GatedHttp http;
}

Future<_Harness> _pump(
  WidgetTester tester, {
  InMemoryTokenStorage? storage,
  GatedHttp? http,
}) async {
  final harness = _Harness(
    FakeCredentialsOidcClient(DateTime.now()),
    storage ?? InMemoryTokenStorage(),
    http ?? GatedHttp(status: 201, json: {'user_id': 'u-1'}),
  );
  final dio = Dio(BaseOptions(baseUrl: _config.apiBaseUrl))..httpClientAdapter = harness.http;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appConfigProvider.overrideWithValue(_config),
        tokenStorageProvider.overrideWithValue(harness.storage),
        oidcClientProvider.overrideWithValue(harness.oidc),
        podwozkaApiProvider.overrideWithValue(PodwozkaApi(dio: dio, interceptors: const [])),
      ],
      child: const _App(),
    ),
  );
  return harness;
}

Future<void> _fillAndSubmitRegistration(WidgetTester tester) async {
  await tester.enterText(input('Imię'), 'Anna');
  await tester.enterText(input('Nazwisko'), 'Nowak');
  await tester.enterText(input('E-mail'), 'anna@example.pl');
  await tester.enterText(input('Telefon'), '600100200');
  await tester.enterText(input('Hasło'), 'Haslo1234');
  await tester.enterText(input('Powtórz hasło'), 'Haslo1234');
  final button = find.widgetWithText(FilledButton, 'Załóż konto');
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

Future<void> _signIn(WidgetTester tester) async {
  await tester.enterText(input('E-mail'), 'anna@example.pl');
  await tester.enterText(input('Hasło'), 'Haslo1234');
  await tester.tap(find.widgetWithText(FilledButton, 'Zaloguj się'));
  await tester.pumpAndSettle();
}

void main() {
  group('Auth navigation with the real router, controller and service', () {
    testWidgets('a signed-out start lands on the login screen', (tester) async {
      await _pump(tester);
      await tester.pumpAndSettle();

      expect(find.byType(CredentialsLoginScreen), findsOneWidget);
      expect(find.text('EKRAN HOME'), findsNothing);
    });

    testWidgets('the splash is shown while the stored session is restored', (tester) async {
      final storage = _GatedStorage();
      await _pump(tester, storage: storage);
      await tester.pump();

      expect(find.byType(SplashScreen), findsOneWidget);
      expect(find.byType(CredentialsLoginScreen), findsNothing);

      storage.release();
      await tester.pumpAndSettle();
      expect(find.byType(SplashScreen), findsNothing);
      expect(find.byType(CredentialsLoginScreen), findsOneWidget);
    });

    testWidgets('a stored session goes from the splash straight to home', (tester) async {
      final storage = _GatedStorage();
      await storage.write(
        AuthTokens(
          accessToken: 'a.b.c',
          accessTokenExpiry: DateTime.now().add(const Duration(hours: 1)),
        ),
      );
      await _pump(tester, storage: storage);
      await tester.pump();
      expect(find.byType(SplashScreen), findsOneWidget);

      storage.release();
      await tester.pumpAndSettle();

      expect(find.text('EKRAN HOME'), findsOneWidget);
      expect(find.byType(CredentialsLoginScreen), findsNothing);
    });

    testWidgets('a successful login leads to home and stores the session', (tester) async {
      final world = await _pump(tester);
      await tester.pumpAndSettle();

      await _signIn(tester);

      expect(find.text('EKRAN HOME'), findsOneWidget);
      expect(world.oidc.credentials, [('anna@example.pl', 'Haslo1234')]);
      expect(await world.storage.read(), isNotNull);
    });

    testWidgets('a failed login stays on /login with the message and the typed e-mail', (
      tester,
    ) async {
      final world = await _pump(tester);
      world.oidc.loginError = const InvalidCredentialsException();
      await tester.pumpAndSettle();

      await _signIn(tester);

      expect(find.byType(CredentialsLoginScreen), findsOneWidget);
      expect(find.text('EKRAN HOME'), findsNothing);
      expect(find.text('Nieprawidłowy e-mail lub hasło'), findsOneWidget);
      expect(find.text('anna@example.pl'), findsOneWidget);
      expect(await world.storage.read(), isNull);
    });

    testWidgets('registration signs the user in automatically and opens home', (tester) async {
      final world = await _pump(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nie masz konta? Załóż konto'));
      await tester.pumpAndSettle();
      expect(find.byType(RegisterScreen), findsOneWidget);

      await _fillAndSubmitRegistration(tester);

      expect(world.http.requests.single.uri.path, '/api/v1/auth/register');
      expect(world.oidc.credentials, [('anna@example.pl', 'Haslo1234')]);
      expect(find.text('EKRAN HOME'), findsOneWidget);
      expect(find.byType(RegisterScreen), findsNothing);
      expect(await world.storage.read(), isNotNull);
    });

    testWidgets('a rejected registration stays on /register and does not sign in', (tester) async {
      final world = await _pump(
        tester,
        http: GatedHttp(status: 409, json: {'detail': 'Konto z tym adresem e-mail już istnieje'}),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nie masz konta? Załóż konto'));
      await tester.pumpAndSettle();

      await _fillAndSubmitRegistration(tester);

      expect(find.byType(RegisterScreen), findsOneWidget);
      expect(find.text('Konto z tym adresem e-mail już istnieje'), findsOneWidget);
      expect(find.text('EKRAN HOME'), findsNothing);
      expect(world.oidc.credentials, isEmpty);
      expect(await world.storage.read(), isNull);
    });

    testWidgets('logout returns to /login, clears the storage and revokes the session', (
      tester,
    ) async {
      final world = await _pump(tester);
      await tester.pumpAndSettle();
      await _signIn(tester);
      expect(find.text('EKRAN HOME'), findsOneWidget);

      await tester.tap(find.text('Wyloguj'));
      await tester.pumpAndSettle();

      expect(find.byType(CredentialsLoginScreen), findsOneWidget);
      expect(find.text('EKRAN HOME'), findsNothing);
      expect(await world.storage.read(), isNull);
      expect(world.oidc.revoked, ['refresh-1']);
    });

    testWidgets('after logout the same user can sign in again', (tester) async {
      final world = await _pump(tester);
      await tester.pumpAndSettle();
      await _signIn(tester);
      await tester.tap(find.text('Wyloguj'));
      await tester.pumpAndSettle();

      await _signIn(tester);

      expect(find.text('EKRAN HOME'), findsOneWidget);
      expect(world.oidc.credentials, hasLength(2));
    });
  });
}
