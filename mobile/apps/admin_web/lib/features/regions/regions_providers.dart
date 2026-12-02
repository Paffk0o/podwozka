import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:podwozka_api/podwozka_api.dart';

import '../../data/admin_repository.dart';

final regionsProvider = FutureProvider<List<RegionDetail>>(
  (ref) => ref.watch(adminRepositoryProvider).regions(),
);

/// Region name for an id (falls back to the id while the list loads or if it is unknown).
final regionNameProvider = Provider.family<String, String>((ref, regionId) {
  final regions = ref.watch(regionsProvider).value ?? const [];
  for (final region in regions) {
    if (region.id == regionId) return region.name;
  }
  return regionId;
});

/// Tariff versions of a region, newest first (as returned by the API).
final tariffsProvider = FutureProvider.family<List<Tariff>, String>(
  (ref, regionId) => ref.watch(adminRepositoryProvider).tariffs(regionId),
);

/// The tariff in force at [now]: `valid_from <= now < valid_to` (open end = still valid).
Tariff? activeTariff(List<Tariff> tariffs, DateTime now) {
  for (final tariff in tariffs) {
    final started = !tariff.validFrom.isAfter(now);
    final validTo = tariff.validTo;
    final notEnded = validTo == null || validTo.isAfter(now);
    if (started && notEnded) return tariff;
  }
  return null;
}

class SelectedRegion extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? regionId) => state = regionId;
}

final selectedRegionProvider = NotifierProvider<SelectedRegion, String?>(SelectedRegion.new);
