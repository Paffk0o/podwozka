// End-to-end scenario of the driver app: a new user creates an account in the app, is signed
// in automatically, signs out through the UI and signs in again with the same e-mail and password.
// A fresh account only has the `passenger` role (the admin grants `driver` after approval), so the
// screen the user lands on is the driver application (onboarding), not the work mode.
//
// Real code: the whole app (router, RegisterScreen, CredentialsLoginScreen, AuthController,
// AuthService, PasswordOidcClient, the generated API client with its auth interceptor, ProfileGate,
// the onboarding screen). Faked: only the HTTP transport (the backend's register and /me endpoints and
// Keycloak's token endpoint, see _FakeServer) and the rest of the world like in ride_flow_test.dart
// (WebSocket server, GPS, notification permission, map tiles, FCM, onboarding repository).
//
//   cd mobile/apps/driver
//   flutter test integration_test/registration_flow_test.dart            # needs a device / emulator
//   flutter test integration_test/registration_flow_test.dart -d emulator-5554
//   flutter test tool/e2e_registration_host_test.dart                    # headless on the host
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_driver/app.dart';
import 'package:podwozka_driver/features/onboarding/data/onboarding_repository.dart';
import 'package:podwozka_driver/features/work/data/location_publisher.dart';
import 'package:podwozka_driver/features/work/data/work_repository.dart';

import '../test/onboarding_fakes.dart' as onboarding show FakeOnboardingRepository;
import '../test/work_fakes.dart';

/// 1x1 transparent PNG — the map draws tiles without network access.
final _transparentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

class _OfflineTiles extends TileProvider {
  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) =>
      MemoryImage(_transparentPng);
}

const _clientId = 'driver-app';
const _roles = ['passenger'];
const _apiBase = 'https://api.e2e.test';
const _issuer = 'https://auth.e2e.test/realms/podwozka';

const _email = 'anna.nowak@example.pl';
const _typedEmail = ' Anna.Nowak@Example.pl '; // mixed case and spaces: the app trims it
const _password = 'Haslo1234';

String _jwt(Map<String, Object?> claims) {
  String part(Map<String, Object?> json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  return '${part({'alg': 'RS256'})}.${part(claims)}.signature';
}

class _Account {
  _Account(this.id, this.email, this.password, this.firstName, this.lastName, this.phone);

  final String id;
  final String email;
  final String password;
  final String firstName;
  final String lastName;
  final String phone;

  String get fullName => '$firstName $lastName';
}

/// The backend and Keycloak as seen from the network: a Dio adapter, nothing else is faked.
///
/// Keycloak issues a token only for an e-mail + password pair that was registered before
/// (usernames are case-insensitive, like in a real realm); everything else is
/// `401 invalid_grant`. So the test proves that the in-app login uses the registration data.
class _FakeServer implements HttpClientAdapter {
  final accounts = <String, _Account>{};
  final registerBodies = <Map<String, Object?>>[];
  final tokenForms = <Map<String, String>>[];
  final logoutForms = <Map<String, String>>[];
  final meAuthorizations = <String?>[];
  final _accessTokens = <String, _Account>{};
  var _tokenCounter = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bytes = requestStream == null
        ? <int>[]
        : [for (final chunk in await requestStream.toList()) ...chunk];
    final body = bytes.isEmpty ? '${options.data ?? ''}' : utf8.decode(bytes);
    final url = options.uri.toString();
    final method = options.method;
    if (method == 'POST' && url == '$_apiBase/api/v1/auth/register') return _register(body);
    if (method == 'POST' && url == '$_issuer/protocol/openid-connect/token') return _token(body);
    if (method == 'POST' && url == '$_issuer/protocol/openid-connect/logout') {
      logoutForms.add(Uri.splitQueryString(body));
      return _json(204, null);
    }
    if (method == 'GET' && url == '$_apiBase/me') return _me(options);
    return _json(404, {'detail': 'not faked: $method $url'});
  }

  ResponseBody _register(String body) {
    final json = jsonDecode(body) as Map<String, Object?>;
    registerBodies.add(json);
    final email = (json['email']! as String).toLowerCase();
    if (accounts.containsKey(email)) {
      return _json(409, {'detail': 'Konto z tym adresem e-mail już istnieje'});
    }
    final account = _Account(
      'user-${accounts.length + 1}',
      email,
      json['password']! as String,
      json['first_name']! as String,
      json['last_name']! as String,
      json['phone']! as String,
    );
    accounts[email] = account;
    return _json(201, {'user_id': account.id});
  }

  ResponseBody _token(String body) {
    final form = Uri.splitQueryString(body);
    tokenForms.add(form);
    final account = accounts[(form['username'] ?? '').toLowerCase()];
    if (form['grant_type'] != 'password' ||
        form['client_id'] != _clientId ||
        account == null ||
        account.password != form['password']) {
      return _json(401, {
        'error': 'invalid_grant',
        'error_description': 'Invalid user credentials',
      });
    }
    final access = _jwt({
      'sub': account.id,
      'email': account.email,
      'name': account.fullName,
      'phone_number': account.phone,
      'realm_access': {'roles': _roles},
    });
    _accessTokens[access] = account;
    return _json(200, {
      'access_token': access,
      'expires_in': 3600,
      'refresh_token': 'refresh-${++_tokenCounter}',
      'token_type': 'Bearer',
    });
  }

  ResponseBody _me(RequestOptions options) {
    final header = options.headers['Authorization'] as String?;
    meAuthorizations.add(header);
    final account = _accessTokens[(header ?? '').replaceFirst('Bearer ', '')];
    if (account == null) return _json(401, {'detail': 'Unauthorized'});
    return _json(200, {
      'id': account.id,
      'email': account.email,
      'full_name': account.fullName,
      'phone': account.phone,
      'phone_verified': false,
      'roles': _roles,
    });
  }

  ResponseBody _json(int status, Object? json) => ResponseBody.fromString(
    json == null ? '' : jsonEncode(json),
    status,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );

  @override
  void close({bool force = false}) {}
}

class _World {
  final server = _FakeServer();
  final onboardingRepo = onboarding.FakeOnboardingRepository(); // no application yet
  final workRepo = FakeWorkRepository();
  final location = FakeLocation();
  final sockets = <FakeTransport>[];
}

Future<_World> _launch(WidgetTester tester) async {
  // Phone-sized screen so the whole form is laid out; on a real device the screen is as is.
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    tester.view
      ..physicalSize = const Size(1080, 2400)
      ..devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
  }
  final world = _World();
  final defaults = AppConfig.driver();
  final config = AppConfig(
    appName: defaults.appName,
    apiBaseUrl: _apiBase,
    oidcIssuer: _issuer,
    clientId: defaults.clientId,
    redirectScheme: defaults.redirectScheme,
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appConfigProvider.overrideWithValue(config),
        tokenStorageProvider.overrideWithValue(InMemoryTokenStorage()),
        oidcClientProvider.overrideWithValue(
          PasswordOidcClient(config, dio: Dio()..httpClientAdapter = world.server),
        ),
        dioProvider.overrideWith((ref) {
          final dio = createApiDio(config, ref.watch(authServiceProvider))
            ..httpClientAdapter = world.server;
          ref.onDispose(dio.close);
          return dio;
        }),
        onboardingRepositoryProvider.overrideWithValue(world.onboardingRepo),
        workRepositoryProvider.overrideWithValue(world.workRepo),
        locationServiceProvider.overrideWithValue(world.location),
        notificationPermissionProvider.overrideWithValue(FakeNotificationPermission()),
        pushMessagingProvider.overrideWithValue(const DisabledPushMessaging()),
        wsConnectProvider.overrideWithValue((_) {
          final transport = FakeTransport();
          world.sockets.add(transport);
          return transport;
        }),
        mapTilesProvider.overrideWithValue(
          MapTilesConfig(
            urlTemplate: 'https://tiles.test/{z}/{x}/{y}.png',
            userAgentPackageName: 'pl.podwozka.e2e',
            tileProvider: _OfflineTiles(),
          ),
        ),
      ],
      child: const DriverApp(),
    ),
  );
  return world;
}

/// Pumps frames until [finder] matches (the app animates and waits for fake I/O, so
/// `pumpAndSettle` is not usable on screens with spinners).
Future<void> _waitFor(WidgetTester tester, Finder finder, {int seconds = 10}) async {
  for (var i = 0; i < seconds * 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    if (finder.evaluate().isNotEmpty) {
      await tester.pump(const Duration(milliseconds: 300));
      return;
    }
  }
  fail('Did not find $finder within $seconds s');
}

Finder _input(String label) => find.descendant(
  of: find.widgetWithText(PodwozkaTextField, label),
  matching: find.byType(TextFormField),
);

Future<void> _tapButton(WidgetTester tester, String label) async {
  final button = find.widgetWithText(FilledButton, label);
  await tester.ensureVisible(button);
  await tester.pump();
  await tester.tap(button);
}

Future<void> _signIn(WidgetTester tester, {required String password}) async {
  await tester.enterText(_input('E-mail'), _typedEmail);
  await tester.enterText(_input('Hasło'), password);
  await _tapButton(tester, 'Zaloguj się');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initPodwozkaFormatting);

  group('Driver E2E: registration', () {
    testWidgets('signs up, is signed in automatically, signs out and signs in again', (
      tester,
    ) async {
      final world = await _launch(tester);
      final server = world.server;

      // Start: signed out, the login screen offers the registration.
      await _waitFor(tester, find.text('Zaloguj się'));
      await tester.tap(find.text('Nie masz konta? Załóż konto kierowcy'));
      await _waitFor(tester, find.widgetWithText(FilledButton, 'Załóż konto kierowcy'));

      // Fill in the form and send it.
      await tester.enterText(_input('Imię'), ' Anna ');
      await tester.enterText(_input('Nazwisko'), 'Nowak');
      await tester.enterText(_input('E-mail'), _typedEmail);
      await tester.enterText(_input('Telefon'), '600 100 200');
      await tester.enterText(_input('Hasło'), _password);
      await tester.enterText(_input('Powtórz hasło'), _password);
      await _tapButton(tester, 'Załóż konto kierowcy');

      // Registered, signed in automatically, home screen with the order form.
      await _waitFor(tester, find.text('Wniosek kierowcy'));
      expect(server.registerBodies, [
        {
          'email': _typedEmail.trim(),
          'password': _password,
          'first_name': 'Anna',
          'last_name': 'Nowak',
          'phone': '+48600100200',
          'signup_app': 'driver',
        },
      ]);
      expect(server.accounts.keys, [_email]);
      expect(server.tokenForms, hasLength(1));
      expect(server.tokenForms.single, {
        'grant_type': 'password',
        'client_id': 'driver-app',
        'username': _typedEmail.trim(),
        'password': _password,
        'scope': 'openid profile email',
      });
      expect(server.meAuthorizations, isNotEmpty, reason: 'the profile was loaded with the token');
      // A new account is only a passenger: the driver application, not the work mode.
      expect(
        find.text('Najpierw zapisz dane auta — potem dodasz zdjęcia dokumentów.'),
        findsOneWidget,
      );
      expect(find.text('Jesteś offline'), findsNothing);
      expect(find.text('Załóż konto kierowcy'), findsNothing);

      // Sign out through the UI: Keycloak session revoked, back on the login screen.
      await tester.tap(find.byTooltip('Wyloguj'));
      await _waitFor(tester, find.text('Zaloguj się'));
      expect(server.logoutForms, [
        {'client_id': 'driver-app', 'refresh_token': 'refresh-1'},
      ]);
      expect(find.text('Wniosek kierowcy'), findsNothing);

      // A wrong password is refused by the (fake) Keycloak, the user stays on the login screen.
      await _signIn(tester, password: 'Inne1234');
      await _waitFor(tester, find.text('Nieprawidłowy e-mail lub hasło'));
      expect(find.text('Wniosek kierowcy'), findsNothing);

      // The e-mail and password from the registration sign the user in again.
      await _signIn(tester, password: _password);
      await _waitFor(tester, find.text('Wniosek kierowcy'));
      expect(server.tokenForms, hasLength(3));
      expect(server.tokenForms.last['password'], _password);
      expect(server.registerBodies, hasLength(1), reason: 'no second registration');
    });

    testWidgets('an e-mail that is already registered is refused and nobody is signed in', (
      tester,
    ) async {
      final world = await _launch(tester);
      world.server.accounts[_email] = _Account(
        'user-0',
        _email,
        'Inne1234',
        'Ewa',
        'Inna',
        '+48500100200',
      );

      await _waitFor(tester, find.text('Zaloguj się'));
      await tester.tap(find.text('Nie masz konta? Załóż konto kierowcy'));
      await _waitFor(tester, find.widgetWithText(FilledButton, 'Załóż konto kierowcy'));
      await tester.enterText(_input('Imię'), 'Anna');
      await tester.enterText(_input('Nazwisko'), 'Nowak');
      await tester.enterText(_input('E-mail'), _typedEmail);
      await tester.enterText(_input('Telefon'), '600100200');
      await tester.enterText(_input('Hasło'), _password);
      await tester.enterText(_input('Powtórz hasło'), _password);
      await _tapButton(tester, 'Załóż konto kierowcy');

      await _waitFor(tester, find.text('Konto z tym adresem e-mail już istnieje'));
      expect(world.server.tokenForms, isEmpty);
      expect(find.text('Wniosek kierowcy'), findsNothing);
    });
  });
}
