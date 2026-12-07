import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_passenger/data/passenger_repository.dart';
import 'package:podwozka_passenger/features/payment/payment_sheet_service.dart';
import 'package:podwozka_passenger/home_screen.dart';

import 'fakes.dart';

final transparentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

class OfflineTiles extends TileProvider {
  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) =>
      MemoryImage(transparentPng);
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
            tileProvider: OfflineTiles(),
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
