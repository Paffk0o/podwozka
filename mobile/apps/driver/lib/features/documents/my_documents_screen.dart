import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:podwozka_core/podwozka_core.dart';

import '../onboarding/data/document_picker.dart';
import '../onboarding/providers/onboarding_controller.dart';
import '../onboarding/ui/document_tile.dart';
import '../work/providers/work_controller.dart';
import 'document_slots.dart';

/// „Moje dokumenty” of an approved driver: the document in force per type and its replacement.
class MyDocumentsScreen extends ConsumerWidget {
  const MyDocumentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final onboarding = ref.watch(onboardingProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Moje dokumenty')),
      body: switch (onboarding) {
        AsyncData(:final value) => _Body(state: value),
        AsyncError(:final error) => StateView.error(
          message: apiErrorMessage(error),
          onRetry: () => ref.invalidate(onboardingProvider),
        ),
        _ => const StateView.loading(),
      },
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.state});

  final OnboardingState state;

  /// Work mode keeps its own copy of the profile (the expiry banner): refresh it too.
  Future<void> _syncWork(WidgetRef ref) async {
    if (ref.read(workProvider).hasValue) await ref.read(workProvider.notifier).refresh();
  }

  Future<void> _reload(WidgetRef ref) async {
    await ref.read(onboardingProvider.notifier).reload();
    await _syncWork(ref);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = ref.watch(todayProvider);
    final theme = Theme.of(context);
    return RefreshIndicator(
      onRefresh: () => runShowingErrors(context, () => _reload(ref)),
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(Space.md, Space.xs, Space.md, Space.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Nowy dokument sprawdza administrator. Do tego czasu obowiązuje dotychczasowy.',
              style: theme.textTheme.bodyMedium,
            ),
            for (final slot in documentSlots(state.profile))
              Padding(
                padding: const EdgeInsets.only(top: Space.sm),
                child: _SlotCard(
                  slot: slot,
                  upload: state.uploads[slot.type],
                  today: today,
                  onPick: (source) async {
                    await addDocumentWithExpiry(context, ref, slot.type, source);
                    if (!context.mounted) return;
                    await runShowingErrors(context, () => _syncWork(ref));
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SlotCard extends StatelessWidget {
  const _SlotCard({
    required this.slot,
    required this.upload,
    required this.today,
    required this.onPick,
  });

  final DocumentSlot slot;
  final DocumentUpload? upload;
  final DateTime today;
  final void Function(PickSource source) onPick;

  @override
  Widget build(BuildContext context) {
    final current = slot.current;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DocumentTile(
          type: slot.type,
          document: slot.shown,
          upload: upload,
          enabled: true,
          today: today,
          onPick: onPick,
        ),
        // Replacement notes only next to a document in force; otherwise the tile says it all.
        if (current != null && slot.pending != null)
          const Padding(
            padding: EdgeInsets.only(top: Space.xxs),
            child: InlineMessage(
              'Nowy dokument czeka na akceptację. Do tego czasu obowiązuje dotychczasowy.',
            ),
          ),
        if (current != null && slot.rejected != null)
          Padding(
            padding: const EdgeInsets.only(top: Space.xxs),
            child: InlineMessage(
              slot.rejected!.reviewComment == null
                  ? 'Odrzucony nowy dokument. Wgraj go ponownie.'
                  : 'Odrzucony: ${slot.rejected!.reviewComment}',
              kind: InlineMessageKind.error,
            ),
          ),
      ],
    );
  }
}
