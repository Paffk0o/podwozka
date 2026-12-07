@Tags(['unit'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_admin/data/admin_repository.dart';
import 'package:podwozka_admin/features/regions/regions_providers.dart';
import 'package:podwozka_admin/features/rides/rides_providers.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'fakes.dart';

void main() {
  group('Rides and regions: filters and active tariff', () {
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

    test('active tariff = the version valid now', () {
      final now = DateTime.utc(2026, 12, 2);
      final current = aTariff(id: 'cur', from: DateTime.utc(2026, 11));
      final future = aTariff(id: 'next', from: DateTime.utc(2027));
      final old = aTariff(id: 'old', from: DateTime.utc(2026), to: DateTime.utc(2026, 11));
      expect(activeTariff([future, current, old], now)!.id, 'cur');
      expect(activeTariff([future, old], now), isNull);
      expect(activeTariff(const [], now), isNull);
    });
  });
}
