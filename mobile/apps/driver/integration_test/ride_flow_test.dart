// End-to-end scenarios of the driver app: the whole app (router, auth, ProfileGate, home, work
// panel) runs on the real engine; only the outside world is faked (Keycloak, REST backend,
// WebSocket server, GPS, notification permission, map tiles, FCM).
//
//   cd mobile/apps/driver
//   flutter test integration_test/ride_flow_test.dart            # needs a device / emulator
//   flutter test integration_test/ride_flow_test.dart -d emulator-5556
//   flutter test tool/e2e_host_test.dart                         # same scenarios, headless on the host
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_driver/features/onboarding/data/onboarding_repository.dart';
import 'package:podwozka_driver/features/work/data/location_publisher.dart';
import 'package:podwozka_driver/features/work/data/work_repository.dart';
import 'package:podwozka_driver/app.dart';

import '../test/onboarding_fakes.dart' as onboarding show FakeOnboardingRepository, profile;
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

String _jwt(Map<String, Object?> claims) {
  String part(Map<String, Object?> json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  return '${part({'alg': 'RS256'})}.${part(claims)}.signature';
}

/// Keycloak: "logging in" instantly returns the token of an approved driver.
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
      'sub': 'd1',
      'name': 'Jan Kierowca',
      'realm_access': {
        'roles': ['passenger', 'driver'],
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

/// `GET /me`: a driver whose profile is already complete.
class _FakeMe extends MeController {
  @override
  Future<Me> build() async => Me(
    id: 'd1',
    email: 'jan@podwozka.test',
    fullName: 'Jan Kierowca',
    phone: '+48600200300',
    phoneVerified: false,
    roles: const ['passenger', 'driver'],
  );
}

class _World {
  final repo = FakeWorkRepository();
  final location = FakeLocation();
  final sockets = <FakeTransport>[];

  /// The server side of the app's single `/ws` connection.
  FakeTransport get server => sockets.last;
}

Future<_World> _launch(WidgetTester tester) async {
  // Phone-sized screen so the whole panel is laid out; on a real device the screen is as is.
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    tester.view
      ..physicalSize = const Size(1080, 2400)
      ..devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
  }
  final world = _World();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appConfigProvider.overrideWithValue(AppConfig.driver()),
        tokenStorageProvider.overrideWithValue(InMemoryTokenStorage()),
        oidcClientProvider.overrideWithValue(_FakeOidc()),
        meProvider.overrideWith(_FakeMe.new),
        onboardingRepositoryProvider.overrideWithValue(
          onboarding.FakeOnboardingRepository()
            ..current = onboarding.profile(status: DriverStatus.approved),
        ),
        workRepositoryProvider.overrideWithValue(world.repo),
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
      // Let size animations (the bottom panel grows with AnimatedSize) finish before tapping.
      await tester.pump(const Duration(milliseconds: 300));
      return;
    }
  }
  fail('Did not find $finder within $seconds s');
}

Future<void> _tap(WidgetTester tester, String label, {required String thenExpect}) async {
  await tester.ensureVisible(find.text(label));
  await tester.pump();
  await tester.tap(find.text(label));
  await _waitFor(tester, find.text(thenExpect));
}

/// Login → go online (with the explanation dialog) → the work panel waits for orders.
Future<_World> _goOnline(WidgetTester tester) async {
  final world = await _launch(tester);

  await _waitFor(tester, find.text('Zaloguj się'));
  await tester.enterText(find.byType(TextFormField).first, 'test@podwozka.test');
  await tester.enterText(find.byType(TextFormField).last, 'Test1234!');
  await tester.tap(find.text('Zaloguj się'));
  await _waitFor(tester, find.text('Jesteś offline'));
  world.server.server({
    'type': 'auth_ok',
    'user_id': 'd1',
    'roles': ['driver'],
  });

  await tester.tap(find.byType(Switch));
  await _waitFor(tester, find.text('Przejść w tryb online?'));
  await _tap(tester, 'Rozumiem, włącz', thenExpect: 'Jesteś online');

  expect(world.repo.calls, ['online:true']);
  expect(world.location.watchers, 1, reason: 'the position is streamed only while online');
  return world;
}

/// The server pushes a new offer: the WebSocket event tells the app to reload it from REST.
Future<void> _offerArrives(WidgetTester tester, _World world) async {
  world.repo.offer = anOffer();
  world.server.server({
    'type': 'offer.new',
    'offer_id': 'o1',
    'ride_id': 'r1',
    'expires_at': DateTime.now().toUtc().add(const Duration(seconds: 20)).toIso8601String(),
  });
  await _waitFor(tester, find.text('Nowe zlecenie'));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initPodwozkaFormatting);

  group('Driver E2E: work flow', () {
    testWidgets('goes online, takes an offer and drives a cash ride to the end', (tester) async {
      final world = await _goOnline(tester);
      await _offerArrives(tester, world);
      expect(find.text(formatMoney(8035)), findsOneWidget);

      await _tap(tester, 'Przyjmij', thenExpect: 'Jadę po pasażera');
      await _tap(tester, 'Jadę po pasażera', thenExpect: 'Jestem na miejscu');
      await _tap(tester, 'Jestem na miejscu', thenExpect: 'Pasażer wsiadł — ruszamy');
      await _tap(tester, 'Pasażer wsiadł — ruszamy', thenExpect: 'Zakończ kurs');
      await _tap(tester, 'Zakończ kurs', thenExpect: 'Potwierdzam odbiór gotówki');
      await _tap(tester, 'Potwierdzam odbiór gotówki', thenExpect: 'Wyślij ocenę');
      await _tap(tester, 'Pomiń', thenExpect: 'Jesteś online');

      expect(world.repo.calls, [
        'online:true',
        'accept:o1',
        'action:depart',
        'action:arrived',
        'action:start',
        'action:complete',
        'cash',
      ]);
    });

    testWidgets('declines an offer and keeps waiting for the next one', (tester) async {
      final world = await _goOnline(tester);
      await _offerArrives(tester, world);

      await tester.ensureVisible(find.text('Odrzuć'));
      await tester.pump();
      await tester.tap(find.text('Odrzuć'));
      await _waitFor(tester, find.text('Czekasz na zlecenia w swojej gminie…'));

      expect(world.repo.calls.last, 'decline:o1');
      expect(find.text('Nowe zlecenie'), findsNothing);
    });
  });
}
