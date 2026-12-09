// End-to-end scenarios of the passenger app: the whole app (router, auth, ProfileGate, map,
// ordering, ride tracking) runs on the real engine; only the outside world is faked
// (Keycloak, REST backend, WebSocket server, GPS, map tiles, Stripe, FCM).
//
//   cd mobile/apps/passenger
//   flutter test integration_test/ride_flow_test.dart            # on the host (flutter_tester)
//   flutter test integration_test/ride_flow_test.dart -d emulator-5556   # on an emulator
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_passenger/app.dart';
import 'package:podwozka_passenger/data/passenger_repository.dart';
import 'package:podwozka_passenger/features/payment/payment_sheet_service.dart';

import '../test/fakes.dart';
import '../test/home_harness.dart' show OfflineTiles;

String _jwt(Map<String, Object?> claims) {
  String part(Map<String, Object?> json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  return '${part({'alg': 'RS256'})}.${part(claims)}.signature';
}

/// Keycloak: "logging in" instantly returns a passenger token.
class _FakeOidc implements CredentialsOidcClient {
  @override
  Future<AuthTokens> login() => throw UnsupportedError('the app signs in with a password');

  @override
  Future<void> revokeSession(String? refreshToken) async {}

  @override
  Future<AuthTokens> loginWithPassword({
    required String username,
    required String password,
  }) async => AuthTokens(
    accessToken: _jwt({
      'sub': 'passenger-1',
      'name': 'Anna Pasażerka',
      'realm_access': {
        'roles': ['passenger'],
      },
    }),
    accessTokenExpiry: DateTime.now().add(const Duration(hours: 1)),
    refreshToken: 'refresh',
  );

  @override
  Future<AuthTokens> refresh(String refreshToken) => throw const SessionExpiredException();

  @override
  Future<void> endSession(String? idToken) async {}
}

/// `GET /me`: a passenger whose profile is already complete.
class _FakeMe extends MeController {
  @override
  Future<Me> build() async => Me(
    id: 'passenger-1',
    email: 'anna@podwozka.test',
    fullName: 'Anna Pasażerka',
    phone: '+48600100200',
    phoneVerified: false,
    roles: const ['passenger'],
  );
}

/// The app under test plus the fake outside world the scenario can drive.
class _World {
  final repo = FakePassengerRepository();
  final sockets = <FakeTransport>[];

  /// The server side of the app's single `/ws` connection.
  FakeTransport get server => sockets.last;
}

Future<_World> _launch(WidgetTester tester) async {
  // Phone-sized screen so the whole bottom panel is laid out; on a real device the screen is as is.
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    tester.view
      ..physicalSize = const Size(1080, 2400)
      ..devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
  }
  final world = _World()
    ..repo.suggestions = [
      PlaceSuggestion(placeId: 'p1', primaryText: 'Rynek Główny', secondaryText: 'Kraków'),
    ];
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appConfigProvider.overrideWithValue(AppConfig.passenger()),
        tokenStorageProvider.overrideWithValue(InMemoryTokenStorage()),
        oidcClientProvider.overrideWithValue(_FakeOidc()),
        meProvider.overrideWith(_FakeMe.new),
        passengerRepositoryProvider.overrideWithValue(world.repo),
        locationServiceProvider.overrideWithValue(FakeLocationService()),
        paymentSheetServiceProvider.overrideWithValue(FakePaymentSheetService()),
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
            tileProvider: OfflineTiles(),
          ),
        ),
      ],
      child: const PassengerApp(),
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
      // Let size animations finish before the next tap.
      await tester.pump(const Duration(milliseconds: 300));
      return;
    }
  }
  fail('Did not find $finder within $seconds s');
}

/// Server confirms the WebSocket login, then reports a ride status (REST already has it).
Future<void> _serverReports(
  WidgetTester tester,
  _World world,
  Ride ride,
  String status,
  Finder expected,
) async {
  world.repo.rides[ride.id] = ride;
  world.server.server({'type': 'ride.status', 'ride_id': ride.id, 'status': status});
  await _waitFor(tester, expected);
}

/// Login → pick a destination → quote → order with cash → "searching for a driver".
Future<_World> _orderCashRide(WidgetTester tester) async {
  final world = await _launch(tester);

  await _waitFor(tester, find.text('Zaloguj się'));
  await tester.enterText(find.byType(TextFormField).first, 'test@podwozka.test');
  await tester.enterText(find.byType(TextFormField).last, 'Test1234!');
  await tester.tap(find.text('Zaloguj się'));
  await _waitFor(tester, find.text('Dokąd jedziesz?'));
  world.server.server({
    'type': 'auth_ok',
    'user_id': 'passenger-1',
    'roles': ['passenger'],
  });

  // Destination: the search screen suggests a place, choosing it closes the screen.
  await tester.tap(find.text('Dokąd jedziesz?'));
  await tester.pump(const Duration(milliseconds: 500));
  await tester.enterText(find.byType(TextFormField), 'Rynek');
  await _waitFor(tester, find.text('Rynek Główny'));
  await tester.tap(find.text('Rynek Główny'));

  // Quote (66,93 zł from the fake backend) and cash is the preselected payment.
  await _waitFor(tester, find.textContaining(formatMoney(6693)));
  expect(world.repo.quoteCalls, hasLength(1));
  await tester.tap(find.text('Zamów przejazd'));
  await _waitFor(tester, find.text('Szukamy kierowcy…'));
  expect(world.repo.orders, ['q1/cash']);
  return world;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initPodwozkaFormatting);

  group('Passenger E2E: ride flow', () {
    testWidgets('logs in, orders a cash ride and follows it until the end', (tester) async {
      final world = await _orderCashRide(tester);

      await _serverReports(
        tester,
        world,
        aRide(status: RideStatus.accepted, driver: jan),
        'accepted',
        find.text('Kierowca przyjął kurs'),
      );
      expect(find.textContaining('Jan Kierowca'), findsWidgets);
      expect(find.textContaining('KWI12345'), findsWidgets);

      await _serverReports(
        tester,
        world,
        aRide(status: RideStatus.inProgress, driver: jan),
        'in_progress',
        find.text('Jesteś w drodze'),
      );

      await _serverReports(
        tester,
        world,
        aRide(status: RideStatus.completed, driver: jan),
        'completed',
        find.text('Dojechaliśmy!'),
      );
      expect(find.text('Do zapłaty: ${formatMoney(6693)}'), findsOneWidget);

      await tester.tap(find.text('Gotowe'));
      await _waitFor(tester, find.text('Dokąd jedziesz?'));
    });

    testWidgets('cancels a ride that is still waiting for a driver', (tester) async {
      final world = await _orderCashRide(tester);

      await tester.tap(find.text('Anuluj przejazd'));
      await _waitFor(tester, find.text('Zmiana planów'));
      await tester.tap(find.text('Zmiana planów'));
      await _waitFor(tester, find.text('Zamów ponownie'));

      expect(world.repo.cancels, [('r1', 'Zmiana planów')]);
      expect(find.text('Przejazd został anulowany.'), findsOneWidget);
    });
  });
}
