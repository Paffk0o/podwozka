@Tags(['unit'])
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_passenger/data/passenger_repository.dart';
import 'package:podwozka_passenger/features/history/history_screens.dart';

import 'fakes.dart';

/// 45 finished rides, served page by page like the API.

class PagedRepository extends FakePassengerRepository {
  final all = [for (var i = 0; i < 45; i++) aRide(id: 'r$i', status: RideStatus.completed)];
  final offsets = <int>[];

  @override
  Future<RidePage> history({int offset = 0, int limit = 20}) async {
    offsets.add(offset);
    return RidePage(
      items: all.skip(offset).take(limit).toList(),
      total: all.length,
      limit: limit,
      offset: offset,
    );
  }
}

void main() {
  group('Ride history: paging', () {
    setUpAll(initPodwozkaFormatting);

    test('loads history page by page and stops at the total', () async {
      final repo = PagedRepository();
      final container = ProviderContainer(
        overrides: [passengerRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);
      container.listen(historyProvider, (_, _) {});

      expect((await container.read(historyProvider.future)).items, hasLength(20));
      await container.read(historyProvider.notifier).loadMore();
      await container.read(historyProvider.notifier).loadMore();
      final state = container.read(historyProvider).requireValue;
      expect(state.items, hasLength(45));
      expect(state.hasMore, isFalse);

      await container.read(historyProvider.notifier).loadMore();
      expect(repo.offsets, [0, 20, 40]);
    });
  });
}
