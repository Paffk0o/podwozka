import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

import '../../ui/common.dart';
import 'regions_providers.dart';

/// Regions (gminy) and their tariffs — read only.
class RegionsScreen extends ConsumerWidget {
  const RegionsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(selectedRegionProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          title: 'Gminy i cenniki',
          trailing: IconButton(
            tooltip: 'Odśwież',
            icon: const Icon(Icons.refresh),
            onPressed: () => ref.invalidate(regionsProvider),
          ),
        ),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 360,
                child: AsyncBody(
                  value: ref.watch(regionsProvider),
                  onRetry: () => ref.invalidate(regionsProvider),
                  data: (regions) => regions.isEmpty
                      ? const StateView.empty(message: 'Brak gmin.', icon: Icons.map_outlined)
                      : ListView(
                          children: [
                            for (final region in regions)
                              ListTile(
                                selected: region.id == selected,
                                title: Text(region.name),
                                subtitle: Text(
                                  [
                                    if (region.teryt != null) 'TERYT ${region.teryt}',
                                    if (region.active) 'aktywna' else 'nieaktywna',
                                  ].join(' · '),
                                ),
                                onTap: () =>
                                    ref.read(selectedRegionProvider.notifier).select(region.id),
                              ),
                          ],
                        ),
                ),
              ),
              const VerticalDivider(width: 1),
              Expanded(
                child: selected == null
                    ? const StateView.empty(
                        message: 'Wybierz gminę, aby zobaczyć cennik.',
                        icon: Icons.map_outlined,
                      )
                    : TariffsPanel(regionId: selected),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class TariffsPanel extends ConsumerWidget {
  const TariffsPanel({required this.regionId, this.now, super.key});

  final String regionId;

  /// Injected in tests; defaults to the current time.
  final DateTime? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AsyncBody(
    value: ref.watch(tariffsProvider(regionId)),
    onRetry: () => ref.invalidate(tariffsProvider(regionId)),
    data: (tariffs) {
      final active = activeTariff(tariffs, now ?? DateTime.now());
      final theme = Theme.of(context);
      return ListView(
        padding: const EdgeInsets.all(Space.lg),
        children: [
          Text(ref.watch(regionNameProvider(regionId)), style: theme.textTheme.titleLarge),
          const SizedBox(height: Space.md),
          Text('Aktywny cennik', style: theme.textTheme.titleMedium),
          const SizedBox(height: Space.xs),
          if (active == null)
            const InlineMessage(
              'Gmina nie ma obowiązującego cennika — zamówienia nie są możliwe.',
              kind: InlineMessageKind.error,
            )
          else
            Card(
              child: Padding(
                padding: const EdgeInsets.all(Space.md),
                child: _TariffDetails(active),
              ),
            ),
          const SizedBox(height: Space.lg),
          Text('Wersje cennika', style: theme.textTheme.titleMedium),
          const SizedBox(height: Space.xs),
          if (tariffs.isEmpty) const Text('Brak wersji.'),
          for (final tariff in tariffs)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                tariff == active ? Icons.check_circle : Icons.history,
                color: tariff == active ? theme.colorScheme.primary : null,
              ),
              title: Text(_validity(tariff)),
              subtitle: Text(
                'Start ${formatMoney(tariff.baseFare)} · ${formatMoney(tariff.perKm)}/km · '
                '${formatMoney(tariff.perMinute)}/min · min. ${formatMoney(tariff.minimumFare)}',
              ),
            ),
        ],
      );
    },
  );

  static String _validity(Tariff tariff) {
    final validTo = tariff.validTo;
    final from = formatDateTime(tariff.validFrom);
    return validTo == null ? 'od $from' : 'od $from do ${formatDateTime(validTo)}';
  }
}

class _TariffDetails extends StatelessWidget {
  const _TariffDetails(this.tariff);

  final Tariff tariff;

  @override
  Widget build(BuildContext context) {
    final nightPercent = tariff.nightMultiplierPercent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InfoRow('Obowiązuje', TariffsPanel._validity(tariff)),
        InfoRow('Opłata startowa', formatMoney(tariff.baseFare)),
        InfoRow('Za kilometr', formatMoney(tariff.perKm)),
        InfoRow('Za minutę', formatMoney(tariff.perMinute)),
        InfoRow('Cena minimalna', formatMoney(tariff.minimumFare)),
        if (nightPercent != null)
          InfoRow(
            'Mnożnik nocny',
            '$nightPercent% (${tariff.nightStartHour ?? '?'}:00–${tariff.nightEndHour ?? '?'}:00)',
          ),
        if (tariff.commissionPercent != null) InfoRow('Prowizja', '${tariff.commissionPercent}%'),
      ],
    );
  }
}
