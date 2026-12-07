import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_passenger/data/passenger_repository.dart';
import 'package:podwozka_passenger/features/ordering/providers/order_controller.dart';
import 'package:podwozka_passenger/features/payment/payment_sheet_service.dart';
import 'package:podwozka_passenger/home_screen.dart';

import 'fakes.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

class _OfflineTiles extends TileProvider {
  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) => MemoryImage(_png);
}

Future<ProviderContainer> pumpHome(
  WidgetTester tester,
  FakePassengerRepository repo, {
  FakePaymentSheetService? sheet,
  FakeLocationService? location,
}) async {
  // Phone-sized screen (like the emulator), so the whole bottom panel is laid out.
  tester.view
    ..physicalSize = const Size(1080, 2400)
    ..devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
  final socket = PodwozkaSocket(
    url: Uri.parse('ws://test/ws'),
    tokenProvider: ({bool forceRefresh = false}) async => 'token',
    connect: (_) => FakeTransport(),
  ); // not started: no network in widget tests
  addTearDown(socket.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        passengerRepositoryProvider.overrideWithValue(repo),
        locationServiceProvider.overrideWithValue(location ?? FakeLocationService()),
        podwozkaSocketProvider.overrideWithValue(socket),
        paymentSheetServiceProvider.overrideWithValue(sheet ?? FakePaymentSheetService()),
        mapTilesProvider.overrideWithValue(
          MapTilesConfig(
            urlTemplate: 'https://t/{z}/{x}/{y}.png',
            userAgentPackageName: 'test',
            tileProvider: _OfflineTiles(),
          ),
        ),
      ],
      child: MaterialApp(
        theme: podwozkaTheme(Brightness.light),
        locale: podwozkaLocale,
        supportedLocales: podwozkaSupportedLocales,
        localizationsDelegates: podwozkaLocalizationsDelegates,
        home: const HomeScreen(),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
  return ProviderScope.containerOf(tester.element(find.byType(HomeScreen)));
}

void main() {
  setUpAll(initPodwozkaFormatting);

  for (final (access, opened) in [
    (LocationAccess.deniedForever, 'app'),
    (LocationAccess.serviceDisabled, 'location'),
  ]) {
    testWidgets('location $access: „Otwórz ustawienia” opens the right system screen', (
      tester,
    ) async {
      final location = FakeLocationService()..access = access;
      await pumpHome(tester, FakePassengerRepository(), location: location);

      expect(find.text(locationAccessMessage(access)), findsOneWidget);
      await tester.ensureVisible(find.text('Otwórz ustawienia'));
      await tester.pump();
      await tester.tap(find.text('Otwórz ustawienia'));
      await tester.pump();
      expect(location.opened, [opened]);
    });
  }

  testWidgets('location simply denied: no settings shortcut (the user can be asked again)', (
    tester,
  ) async {
    final location = FakeLocationService()..access = LocationAccess.denied;
    await pumpHome(tester, FakePassengerRepository(), location: location);

    expect(find.text(locationAccessMessage(LocationAccess.denied)), findsOneWidget);
    expect(find.text('Otwórz ustawienia'), findsNothing);
  });

  testWidgets('no ride: ordering with quote, cash selected, card/BLIK off without /config', (
    tester,
  ) async {
    final repo = FakePassengerRepository();
    final container = await pumpHome(tester, repo);

    expect(find.text('Dokąd jedziesz?'), findsOneWidget);
    // My position was used as the pickup.
    expect(find.textContaining('Ulica przy'), findsOneWidget);
    expect(find.text('Zamów przejazd'), findsNothing);

    container.read(orderControllerProvider.notifier).setDestination(krakow);
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('66,93 zł'), findsOneWidget);
    expect(find.textContaining('Gmina Wieliczka'), findsOneWidget);
    expect(find.text('Zamów przejazd'), findsOneWidget);
    final card = tester.widget<PaymentOption>(find.widgetWithText(PaymentOption, 'Karta'));
    final blik = tester.widget<PaymentOption>(find.widgetWithText(PaymentOption, 'BLIK'));
    final cash = tester.widget<PaymentOption>(find.widgetWithText(PaymentOption, 'Gotówka'));
    expect(card.enabled, isFalse);
    expect(blik.enabled, isFalse);
    expect(cash.selected, isTrue);

    await tester.tap(find.text('Zamów przejazd'));
    await tester.pump(const Duration(milliseconds: 300));

    expect(repo.orders, ['q1/cash']);
    expect(find.text('Szukamy kierowcy…'), findsOneWidget);
    expect(find.text('Anuluj przejazd'), findsOneWidget);
  });

  testWidgets('card with a pickup over 4 days ahead: message and the order button is off', (
    tester,
  ) async {
    final repo = FakePassengerRepository()
      ..methods = [PaymentMethod.cash, PaymentMethod.card, PaymentMethod.blik];
    final container = await pumpHome(tester, repo);
    final controller = container.read(orderControllerProvider.notifier);
    controller.setDestination(krakow);
    await tester.pump(const Duration(milliseconds: 300));
    controller
      ..setPaymentMethod(PaymentMethod.card)
      ..setSchedule(DateTime.now().add(const Duration(days: 6)));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.textContaining('najwyżej 4 dni'), findsOneWidget);
    final button = find.ancestor(
      of: find.textContaining('Zarezerwuj na'),
      matching: find.bySubtype<ButtonStyleButton>(),
    );
    expect(tester.widget<ButtonStyleButton>(button).onPressed, isNull);

    controller.setPaymentMethod(PaymentMethod.blik);
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.textContaining('najwyżej 4 dni'), findsNothing);
    expect(tester.widget<ButtonStyleButton>(button).onPressed, isNotNull);
  });

  testWidgets('after a restart the ongoing ride is shown with the driver and ETA', (tester) async {
    final repo = FakePassengerRepository()
      ..active = [aRide(status: RideStatus.driverArriving, driver: jan)];

    await pumpHome(tester, repo);

    expect(find.text('Kierowca jedzie po Ciebie'), findsOneWidget);
    expect(find.text('Jan Kierowca'), findsOneWidget);
    expect(find.text('KWI12345'), findsOneWidget);
    expect(find.byTooltip('Zadzwoń do kierowcy'), findsOneWidget);
    expect(find.text('Anuluj przejazd'), findsOneWidget);
  });

  testWidgets('cancelling asks for a reason first', (tester) async {
    final repo = FakePassengerRepository()
      ..active = [aRide(status: RideStatus.accepted, driver: jan)];
    await pumpHome(tester, repo);

    await tester.ensureVisible(find.text('Anuluj przejazd'));
    await tester.tap(find.text('Anuluj przejazd'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nie anuluj'));
    await tester.pumpAndSettle();
    expect(repo.cancels, isEmpty);

    await tester.ensureVisible(find.text('Anuluj przejazd'));
    await tester.tap(find.text('Anuluj przejazd'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zmiana planów'));
    await tester.pump(const Duration(milliseconds: 300));

    expect(repo.cancels, [('r1', 'Zmiana planów')]);
    expect(find.text('Kurs anulowany'), findsOneWidget);
    expect(find.text('Zamów ponownie'), findsOneWidget);
  });

  testWidgets('a ride in progress cannot be cancelled', (tester) async {
    final repo = FakePassengerRepository()
      ..active = [aRide(status: RideStatus.inProgress, driver: jan)];
    await pumpHome(tester, repo);

    expect(find.text('Jesteś w drodze'), findsOneWidget);
    expect(find.text('Anuluj przejazd'), findsNothing);
  });
}
