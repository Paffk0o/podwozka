import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_admin/data/admin_repository.dart';
import 'package:podwozka_admin/features/regions/regions_providers.dart';
import 'package:podwozka_admin/features/rides/rides_providers.dart';
import 'package:podwozka_admin/ui/labels.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'fakes.dart';

void main() {
  setUpAll(initPodwozkaFormatting);

  group('rides query', () {
    test('a filter change goes back to the first page; whole local days', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final controller = container.read(ridesQueryProvider.notifier);

      controller.page(50);
      expect(container.read(ridesQueryProvider).offset, 50);

      controller.setStatus(RideStatus.completed);
      expect(container.read(ridesQueryProvider).offset, 0);
      controller.setRegion('reg-w');
      controller.setDays(
        DateTimeRange(start: DateTime(2026, 10, 31, 15), end: DateTime(2026, 11, 30, 8)),
      );
      final filter = container.read(ridesQueryProvider).filter;
      expect(filter.status, RideStatus.completed);
      expect(filter.regionId, 'reg-w');
      expect(filter.dateFrom, DateTime(2026, 10, 31));
      expect(filter.dateTo, DateTime(2026, 12, 1), reason: 'exclusive end, across month end');

      controller.setDays(null);
      expect(container.read(ridesQueryProvider).filter.dateFrom, isNull);
      controller.clear();
      expect(container.read(ridesQueryProvider), const RidesQuery());
      expect(const RidesQuery().hashCode, const RidesQuery().hashCode);
      expect(const RideFilter(regionId: 'a').hashCode, const RideFilter(regionId: 'a').hashCode);
    });
  });

  testWidgets('rides table: amounts in zł, Polish statuses, filters and paging', (tester) async {
    final repo = FakeAdminRepository()
      ..ridesList = [
        aRide(),
        aRide(
          id: 'r2',
          status: RideStatus.cancelledByPassenger,
          method: PaymentMethod.blik,
          payment: PaymentStatus.refunded,
          price: 2500,
        ),
        aRide(id: 'r3', method: PaymentMethod.card, payment: PaymentStatus.authorized),
        aRide(id: 'r4', method: PaymentMethod.cash, payment: PaymentStatus.cashCollected),
      ]
      ..ridesTotal = 60;
    await pumpAdminApp(tester, signedIn: tokensWith(), repository: repo);
    await tester.tap(find.text('Kursy'));
    await tester.pumpAndSettle();

    expect(find.text(formatMoney(6693)), findsNWidgets(3));
    expect(find.text(formatMoney(2500)), findsOneWidget);
    expect(find.text('Opłacona'), findsOneWidget);
    expect(find.text('Zwrócona'), findsOneWidget);
    expect(find.text('Autoryzowana'), findsOneWidget);
    expect(find.text('Gotówka pobrana'), findsOneWidget);
    expect(find.text('BLIK'), findsOneWidget);
    expect(find.text('Anulowany przez pasażera'), findsWidgets);
    expect(find.text('Anna Pasażerka'), findsNWidgets(4));
    expect(find.text('1–25 z 60'), findsOneWidget);

    // Paging.
    await tester.tap(find.byTooltip('Następna strona'));
    await tester.pumpAndSettle();
    expect(repo.rideQueries.last.offset, 25);
    expect(find.text('26–50 z 60'), findsOneWidget);
    await tester.tap(find.byTooltip('Poprzednia strona'));
    await tester.pumpAndSettle();
    expect(repo.rideQueries.last.offset, 0);

    // Status filter → new query from the first page.
    await tester.tap(find.byKey(const ValueKey('ride-status-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(rideStatusLabel(RideStatus.completed)).last);
    await tester.pumpAndSettle();
    expect(repo.rideQueries.last.filter.status, RideStatus.completed);
    expect(repo.rideQueries.last.offset, 0);
    expect(find.text(formatMoney(2500)), findsNothing);

    // Region filter.
    await tester.tap(find.byKey(const ValueKey('ride-region-filter-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gmina Niepołomice').last);
    await tester.pumpAndSettle();
    expect(repo.rideQueries.last.filter.regionId, 'reg-n');

    // Date range picker (order date).
    await tester.tap(find.text('Dowolna data zamówienia'));
    await tester.pumpAndSettle();
    expect(find.text('Data zamówienia'), findsWidgets);
    await tester.tap(find.byIcon(Icons.close).last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Wyczyść filtry'));
    await tester.pumpAndSettle();
    expect(repo.rideQueries.last.filter, const RideFilter());
    expect(find.text('Wyczyść filtry'), findsNothing);
  });

  testWidgets('selected days are shown on the date button', (tester) async {
    final repo = FakeAdminRepository();
    await pumpAdminApp(tester, signedIn: tokensWith(), repository: repo);
    await tester.tap(find.text('Kursy'));
    await tester.pumpAndSettle();
    expect(find.text('Brak kursów dla wybranych filtrów.'), findsOneWidget);

    final container = ProviderScope.containerOf(tester.element(find.text('Kursy').first));
    container
        .read(ridesQueryProvider.notifier)
        .setDays(DateTimeRange(start: DateTime(2026, 12, 1), end: DateTime(2026, 12, 2)));
    await tester.pumpAndSettle();
    expect(find.text('1.12.2026 – 2.12.2026'), findsOneWidget);
    expect(repo.rideQueries.last.filter.dateTo, DateTime(2026, 12, 3));

    await tester.tap(find.text('1.12.2026 – 2.12.2026'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zapisz'));
    await tester.pumpAndSettle();
    expect(repo.rideQueries.last.filter.dateFrom, DateTime(2026, 12, 1));
  });

  group('regions and tariffs', () {
    test('active tariff = the version valid now', () {
      final now = DateTime.utc(2026, 12, 2);
      final current = aTariff(id: 'cur', from: DateTime.utc(2026, 11));
      final future = aTariff(id: 'next', from: DateTime.utc(2027));
      final old = aTariff(id: 'old', from: DateTime.utc(2026), to: DateTime.utc(2026, 11));
      expect(activeTariff([future, current, old], now)!.id, 'cur');
      expect(activeTariff([future, old], now), isNull);
      expect(activeTariff(const [], now), isNull);
    });

    testWidgets('list of regions; selecting one shows the active tariff and versions', (
      tester,
    ) async {
      final repo = FakeAdminRepository()
        ..tariffsByRegion = {
          'reg-w': [
            aTariff(id: 'cur', from: DateTime.utc(2026, 11), baseFare: 900),
            aTariff(id: 'old', from: DateTime.utc(2026), to: DateTime.utc(2026, 11)),
          ],
        };
      await pumpAdminApp(tester, signedIn: tokensWith(), repository: repo);
      await tester.tap(find.text('Gminy'));
      await tester.pumpAndSettle();

      expect(find.text('Gmina Wieliczka'), findsOneWidget);
      expect(find.text('TERYT 1219063 · aktywna'), findsOneWidget);
      expect(find.text('nieaktywna'), findsOneWidget);
      expect(find.text('Wybierz gminę, aby zobaczyć cennik.'), findsOneWidget);

      await tester.tap(find.text('Gmina Wieliczka'));
      await tester.pumpAndSettle();
      expect(find.text('Aktywny cennik'), findsOneWidget);
      expect(find.text(formatMoney(900)), findsOneWidget);
      expect(find.text('120% (22:00–6:00)'), findsOneWidget);
      expect(find.text('10%'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(find.byIcon(Icons.history), findsOneWidget);
      expect(find.textContaining(' do '), findsOneWidget);

      await tester.tap(find.text('Gmina Niepołomice'));
      await tester.pumpAndSettle();
      expect(
        find.text('Gmina nie ma obowiązującego cennika — zamówienia nie są możliwe.'),
        findsOneWidget,
      );
      expect(find.text('Brak wersji.'), findsOneWidget);
    });

    testWidgets('no regions', (tester) async {
      final repo = FakeAdminRepository()..regionsList = [];
      await pumpAdminApp(tester, signedIn: tokensWith(), repository: repo);
      await tester.tap(find.text('Gminy'));
      await tester.pumpAndSettle();
      expect(find.text('Brak gmin.'), findsOneWidget);
      await tester.tap(find.byTooltip('Odśwież'));
      await tester.pumpAndSettle();
      expect(repo.calls.where((c) => c == 'regions').length, greaterThan(1));
    });
  });
}
