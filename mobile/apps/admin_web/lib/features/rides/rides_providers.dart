import 'package:flutter/material.dart' show DateTimeRange;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:podwozka_api/podwozka_api.dart';

import '../../data/admin_repository.dart';

const ridesPageSize = 25;

/// Filters + current page of the rides list. Changing a filter goes back to the first page.
class RidesQuery {
  const RidesQuery({this.filter = const RideFilter(), this.offset = 0});

  final RideFilter filter;
  final int offset;

  @override
  bool operator ==(Object other) =>
      other is RidesQuery && other.filter == filter && other.offset == offset;

  @override
  int get hashCode => Object.hash(filter, offset);
}

class RidesQueryController extends Notifier<RidesQuery> {
  @override
  RidesQuery build() => const RidesQuery();

  void setStatus(RideStatus? status) => _filter(state.filter.copyWith(status: () => status));

  void setRegion(String? regionId) => _filter(state.filter.copyWith(regionId: () => regionId));

  /// Whole days in local time: from the first day's midnight to the midnight after the last.
  void setDays(DateTimeRange? range) => _filter(
    state.filter.copyWith(
      dateFrom: () => range == null ? null : _midnight(range.start),
      dateTo: () => range == null ? null : _midnight(range.end, plusDays: 1),
    ),
  );

  void clear() => state = const RidesQuery();

  void page(int offset) => state = RidesQuery(filter: state.filter, offset: offset);

  void _filter(RideFilter filter) => state = RidesQuery(filter: filter);

  // DateTime(y, m, d + 1) handles month ends and DST changes (a day is not always 24 h).
  static DateTime _midnight(DateTime day, {int plusDays = 0}) =>
      DateTime(day.year, day.month, day.day + plusDays);
}

final ridesQueryProvider = NotifierProvider<RidesQueryController, RidesQuery>(
  RidesQueryController.new,
);

final ridesProvider = FutureProvider<RidePage>((ref) {
  final query = ref.watch(ridesQueryProvider);
  return ref
      .watch(adminRepositoryProvider)
      .rides(query.filter, offset: query.offset, limit: ridesPageSize);
});
