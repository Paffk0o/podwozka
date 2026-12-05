import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

import '../../data/admin_repository.dart';
import '../../ui/common.dart';
import '../../ui/labels.dart';
import '../regions/regions_providers.dart';
import 'rides_providers.dart';

/// All rides with the filters of `GET /admin/rides` (status, region, order date) and paging.
class RidesScreen extends ConsumerWidget {
  const RidesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = ref.watch(ridesQueryProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          title: 'Kursy',
          trailing: IconButton(
            tooltip: 'Odśwież',
            icon: const Icon(Icons.refresh),
            onPressed: () => ref.invalidate(ridesProvider),
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: Space.lg),
          child: RideFilters(),
        ),
        const SizedBox(height: Space.xs),
        Expanded(
          child: AsyncBody(
            value: ref.watch(ridesProvider),
            onRetry: () => ref.invalidate(ridesProvider),
            data: (page) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: page.items.isEmpty
                      ? const StateView.empty(
                          message: 'Brak kursów dla wybranych filtrów.',
                          icon: Icons.local_taxi_outlined,
                        )
                      : _RidesTable(rides: page.items),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Space.md),
                  child: PaginationBar(
                    offset: query.offset,
                    limit: ridesPageSize,
                    total: page.total,
                    onPage: ref.read(ridesQueryProvider.notifier).page,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class RideFilters extends ConsumerWidget {
  const RideFilters({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(ridesQueryProvider).filter;
    final controller = ref.read(ridesQueryProvider.notifier);
    final regions = ref.watch(regionsProvider).value ?? const <RegionDetail>[];
    final from = filter.dateFrom;
    final to = filter.dateTo;
    final dayFormat = DateFormat('d.MM.yyyy', 'pl_PL');
    return Wrap(
      spacing: Space.sm,
      runSpacing: Space.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 240,
          child: DropdownButtonFormField<RideStatus?>(
            key: const ValueKey('ride-status-filter'),
            isExpanded: true,
            initialValue: filter.status,
            decoration: const InputDecoration(labelText: 'Status', isDense: true),
            items: [
              const DropdownMenuItem(child: Text('Wszystkie')),
              for (final status in RideStatus.values)
                DropdownMenuItem(value: status, child: Text(rideStatusLabel(status))),
            ],
            onChanged: controller.setStatus,
          ),
        ),
        SizedBox(
          width: 240,
          child: DropdownButtonFormField<String?>(
            key: ValueKey('ride-region-filter-${regions.length}'),
            isExpanded: true,
            initialValue: filter.regionId,
            decoration: const InputDecoration(labelText: 'Gmina', isDense: true),
            items: [
              const DropdownMenuItem(child: Text('Wszystkie')),
              for (final region in regions)
                DropdownMenuItem(value: region.id, child: Text(region.name)),
            ],
            onChanged: controller.setRegion,
          ),
        ),
        OutlinedButton.icon(
          icon: const Icon(Icons.date_range),
          label: Text(
            from == null || to == null
                ? 'Dowolna data zamówienia'
                : '${dayFormat.format(from)} – '
                      '${dayFormat.format(_lastDay(to))}',
          ),
          onPressed: () async {
            final now = DateTime.now();
            final range = await showDateRangePicker(
              context: context,
              firstDate: DateTime(2025),
              lastDate: DateTime(now.year + 1, 12, 31),
              initialDateRange: from == null || to == null
                  ? null
                  : DateTimeRange(start: from, end: _lastDay(to)),
              helpText: 'Data zamówienia',
            );
            if (range != null) controller.setDays(range);
          },
        ),
        if (filter != const RideFilter())
          TextButton(
            onPressed: () {
              controller.clear();
            },
            child: const Text('Wyczyść filtry'),
          ),
      ],
    );
  }
}

/// `dateTo` is the (exclusive) midnight after the last chosen day.
DateTime _lastDay(DateTime dateTo) => DateTime(dateTo.year, dateTo.month, dateTo.day - 1);

class _RidesTable extends ConsumerWidget {
  const _RidesTable({required this.rides});

  final List<Ride> rides;

  @override
  Widget build(BuildContext context, WidgetRef ref) => SingleChildScrollView(
    padding: const EdgeInsets.symmetric(horizontal: Space.md),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        columnSpacing: 20,
        columns: const [
          DataColumn(label: Text('Zamówiono')),
          DataColumn(label: Text('Gmina')),
          DataColumn(label: Text('Status')),
          DataColumn(label: Text('Trasa')),
          DataColumn(label: Text('Pasażer')),
          DataColumn(label: Text('Kierowca')),
          DataColumn(label: Text('Kwota'), numeric: true),
          DataColumn(label: Text('Metoda')),
          DataColumn(label: Text('Płatność')),
        ],
        rows: [
          for (final ride in rides)
            DataRow(
              cells: [
                DataCell(Text(formatDateTime(ride.requestedAt))),
                DataCell(Text(ref.watch(regionNameProvider(ride.regionId)))),
                DataCell(RideStatusChip(ride.status, label: rideStatusLabel(ride.status))),
                DataCell(
                  SizedBox(
                    width: 280,
                    child: Text(
                      '${ride.pickup.address} → ${ride.destination.address}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                DataCell(Text(ride.passenger?.fullName ?? '—')),
                DataCell(Text(ride.driver?.fullName ?? '—')),
                DataCell(Text(formatMoney(ride.price))),
                DataCell(Text(paymentMethodLabel(ride.paymentMethod))),
                DataCell(Text(paymentStatusLabel(ride.paymentStatus))),
              ],
            ),
        ],
      ),
    ),
  );
}
