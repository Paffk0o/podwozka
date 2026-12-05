import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

import '../board/board_repository.dart';

enum EarningsPeriod { today, week, month }

String periodLabel(EarningsPeriod p) => switch (p) {
  EarningsPeriod.today => 'Dziś',
  EarningsPeriod.week => '7 dni',
  EarningsPeriod.month => 'Ten miesiąc',
};

/// Inclusive calendar days for the API (`date_from`, `date_to`).
({DateTime from, DateTime to}) periodRange(EarningsPeriod period, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  return switch (period) {
    EarningsPeriod.today => (from: today, to: today),
    EarningsPeriod.week => (from: today.subtract(const Duration(days: 6)), to: today),
    EarningsPeriod.month => (from: DateTime(now.year, now.month), to: today),
  };
}

final earningsPeriodProvider = NotifierProvider<EarningsPeriodController, EarningsPeriod>(
  EarningsPeriodController.new,
);

class EarningsPeriodController extends Notifier<EarningsPeriod> {
  @override
  EarningsPeriod build() => EarningsPeriod.today;

  // ignore: use_setters_to_change_properties
  void select(EarningsPeriod period) => state = period;
}

final earningsProvider = FutureProvider.autoDispose<EarningsSummary>((ref) {
  final range = periodRange(ref.watch(earningsPeriodProvider), DateTime.now());
  return ref.watch(driverRecordsRepositoryProvider).earnings(from: range.from, to: range.to);
});

class EarningsScreen extends ConsumerWidget {
  const EarningsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final period = ref.watch(earningsPeriodProvider);
    final earnings = ref.watch(earningsProvider);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.md, Space.xs, Space.md, Space.sm),
          child: PillSegmentedControl<EarningsPeriod>(
            segments: [
              for (final p in EarningsPeriod.values) PillSegment(value: p, label: periodLabel(p)),
            ],
            selected: period,
            onChanged: ref.read(earningsPeriodProvider.notifier).select,
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => ref.refresh(earningsProvider.future),
            child: switch (earnings) {
              AsyncData(:final value) => ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(Space.md, 0, Space.md, Space.md),
                children: [
                  AmountCard(
                    label: 'Na rękę',
                    amount: formatMoney(value.net),
                    caption: '${value.ridesCount} ${ridesWord(value.ridesCount)}',
                  ),
                  LabelValueRow(label: 'Wartość kursów (brutto)', value: formatMoney(value.gross)),
                  LabelValueRow(
                    label: 'Prowizja Podwózki',
                    value: '− ${formatMoney(value.commission)}',
                  ),
                  LabelValueRow(label: 'Pobrana gotówka', value: formatMoney(value.cashCollected)),
                  if (value.commissionDueFromCash > 0) ...[
                    const SizedBox(height: Space.sm),
                    InlineMessage(
                      'Prowizja do rozliczenia z gotówki: ${formatMoney(value.commissionDueFromCash)} — '
                      'gminny operator rozliczy ją z Tobą osobno.',
                      kind: InlineMessageKind.error,
                    ),
                  ],
                  const SizedBox(height: Space.md),
                  Text('Kursy', style: theme.textTheme.titleLarge),
                  for (final entry in value.items)
                    LabelValueRow(
                      label:
                          '${formatDateTime(entry.completedAt)} · '
                          '${entry.paymentMethod == PaymentMethod.cash ? 'gotówka' : 'online'}',
                      value: formatMoney(entry.net),
                    ),
                  if (value.items.isEmpty) ...[
                    const SizedBox(height: Space.sm),
                    const InlineMessage('Brak zakończonych kursów w tym okresie.'),
                  ],
                ],
              ),
              AsyncError(:final error) => _scrollable(
                StateView.error(message: apiErrorMessage(error)),
              ),
              _ => const StateView.loading(),
            },
          ),
        ),
      ],
    );
  }

  /// Keeps pull-to-refresh working under a full-screen state view.
  Widget _scrollable(Widget child) => LayoutBuilder(
    builder: (context, constraints) => ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [SizedBox(height: constraints.maxHeight, child: child)],
    ),
  );
}

/// 1 kurs, 2–4 kursy, 5 kursów (and 12–14 kursów, 22 kursy).
String ridesWord(int n) {
  if (n == 1) return 'kurs';
  final lastTwo = n % 100;
  final last = n % 10;
  if (last >= 2 && last <= 4 && (lastTwo < 12 || lastTwo > 14)) return 'kursy';
  return 'kursów';
}
