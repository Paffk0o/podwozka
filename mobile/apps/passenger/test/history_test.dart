@Tags(['widget'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_passenger/data/passenger_repository.dart';
import 'package:podwozka_passenger/features/history/history_screens.dart';

import 'fakes.dart';

/// 45 finished rides, served page by page like the API.
Future<void> pumpDetails(WidgetTester tester, FakePassengerRepository repo, String rideId) async {
  tester.view
    ..physicalSize = const Size(1080, 2400)
    ..devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        passengerRepositoryProvider.overrideWithValue(repo),
        mapTilesProvider.overrideWithValue(
          const MapTilesConfig(urlTemplate: 'about:blank', userAgentPackageName: 'test'),
        ),
      ],
      child: MaterialApp(
        theme: podwozkaTheme(Brightness.light),
        home: RideDetailsScreen(rideId: rideId),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  group('Ride history: reservation cancelling', () {
    setUpAll(initPodwozkaFormatting);

    testWidgets('a reservation can be cancelled from its details, with a reason', (tester) async {
      final repo = FakePassengerRepository()
        ..rides['res'] = aRide(
          id: 'res',
          status: RideStatus.scheduled,
          scheduledAt: DateTime(2026, 11, 20, 8, 30),
        );
      await pumpDetails(tester, repo, 'res');

      expect(find.text('Rezerwacja'), findsOneWidget);
      expect(find.text('Odbiór: 20.11.2026, 08:30'), findsOneWidget);

      await tester.tap(find.text('Anuluj rezerwację'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Zmiana planów'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(repo.cancels, [('res', 'Zmiana planów')]);
    });

    testWidgets('a finished ride cannot be cancelled', (tester) async {
      final repo = FakePassengerRepository()
        ..rides['done'] = aRide(id: 'done', status: RideStatus.completed);
      await pumpDetails(tester, repo, 'done');

      expect(find.text('Zakończony'), findsOneWidget);
      expect(find.textContaining('Anuluj'), findsNothing);
    });
  });
}
