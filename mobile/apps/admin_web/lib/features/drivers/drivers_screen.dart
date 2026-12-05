import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

import '../../ui/common.dart';
import '../../ui/labels.dart';
import '../../ui/link_opener.dart';
import '../regions/regions_providers.dart';
import 'drivers_providers.dart';

/// Driver applications: list with a status filter on the left, details on the right.
class DriversScreen extends ConsumerWidget {
  const DriversScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(selectedDriverProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          title: 'Wnioski kierowców',
          trailing: IconButton(
            tooltip: 'Odśwież',
            icon: const Icon(Icons.refresh),
            onPressed: () => ref.invalidate(driversProvider),
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: Space.lg),
          child: _StatusFilter(),
        ),
        const SizedBox(height: Space.xs),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(width: 400, child: _DriverList()),
              const VerticalDivider(width: 1),
              Expanded(
                child: selected == null
                    ? const StateView.empty(
                        message: 'Wybierz wniosek z listy.',
                        icon: Icons.badge_outlined,
                      )
                    : DriverDetails(userId: selected),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StatusFilter extends ConsumerWidget {
  const _StatusFilter();

  static const _options = <(DriverStatus?, String)>[
    (DriverStatus.pending, 'Oczekujące'),
    (DriverStatus.approved, 'Zatwierdzeni'),
    (DriverStatus.rejected, 'Odrzuceni'),
    (DriverStatus.suspended, 'Zawieszeni'),
    (null, 'Wszystkie'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(driverStatusFilterProvider);
    return Wrap(
      spacing: Space.xs,
      children: [
        for (final (status, label) in _options)
          ChoiceChip(
            label: Text(label),
            selected: current == status,
            onSelected: (_) {
              ref.read(driverStatusFilterProvider.notifier).select(status);
              ref.read(selectedDriverProvider.notifier).select(null);
            },
          ),
      ],
    );
  }
}

class _DriverList extends ConsumerWidget {
  const _DriverList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(selectedDriverProvider);
    return AsyncBody(
      value: ref.watch(driversProvider),
      onRetry: () => ref.invalidate(driversProvider),
      data: (page) {
        if (page.items.isEmpty) {
          return const StateView.empty(
            message: 'Brak wniosków o tym statusie.',
            icon: Icons.badge_outlined,
          );
        }
        return ListView.separated(
          itemCount: page.items.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final driver = page.items[index];
            final submitted = driver.submittedAt;
            return ListTile(
              selected: driver.userId == selected,
              title: Text(driver.fullName ?? driver.email ?? driver.userId),
              subtitle: Text(
                [
                  ref.watch(regionNameProvider(driver.regionId)),
                  if (submitted != null) 'wysłano ${formatDateTime(submitted)}',
                ].join(' · '),
              ),
              trailing: _StatusChip(driver.status),
              onTap: () => ref.read(selectedDriverProvider.notifier).select(driver.userId),
            );
          },
        );
      },
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip(this.status);

  final DriverStatus status;

  @override
  Widget build(BuildContext context) {
    final (icon, tone) = switch (status) {
      DriverStatus.pending => (Icons.hourglass_empty, StatusTone.info),
      DriverStatus.approved => (Icons.check, StatusTone.positive),
      DriverStatus.rejected => (Icons.close, StatusTone.error),
      DriverStatus.suspended => (Icons.block, StatusTone.error),
      DriverStatus.draft => (Icons.edit_outlined, StatusTone.neutral),
    };
    return StatusChip(label: driverStatusLabel(status), icon: icon, tone: tone);
  }
}

/// Details of one application: personal data, vehicle, region, documents and decisions.
class DriverDetails extends ConsumerWidget {
  const DriverDetails({required this.userId, super.key});

  final String userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AsyncBody(
    value: ref.watch(driverDetailProvider(userId)),
    onRetry: () => ref.invalidate(driverDetailProvider(userId)),
    data: (driver) {
      final vehicle = driver.vehicle;
      final reason = driver.rejectionReason;
      return ListView(
        padding: const EdgeInsets.all(Space.lg),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  driver.fullName ?? 'Bez imienia',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              _StatusChip(driver.status),
            ],
          ),
          const SizedBox(height: Space.sm),
          InfoRow('E-mail', driver.email ?? '—'),
          InfoRow('Telefon', driver.phone ?? '—'),
          InfoRow('Gmina', ref.watch(regionNameProvider(driver.regionId))),
          InfoRow(
            'Pojazd',
            '${vehicle.make} ${vehicle.model}, ${vehicle.color} · ${vehicle.plate}'
                '${vehicle.seats == null ? '' : ' · miejsc: ${vehicle.seats}'}',
          ),
          if (driver.submittedAt case final submitted?)
            InfoRow('Wysłano', formatDateTime(submitted)),
          if (driver.approvedAt case final approved?)
            InfoRow('Zatwierdzono', formatDateTime(approved)),
          if (driver.ratingAvg case final rating?) InfoRow('Ocena', rating.toStringAsFixed(1)),
          if (reason != null) InfoRow('Powód decyzji', reason),
          const SizedBox(height: Space.md),
          _DecisionButtons(driver: driver),
          const SizedBox(height: Space.lg),
          Text('Dokumenty', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: Space.xs),
          if (driver.documents.isEmpty) const Text('Kierowca nie dodał dokumentów.'),
          Wrap(
            spacing: Space.md,
            runSpacing: Space.md,
            children: [
              for (final document in driver.documents)
                DocumentCard(userId: driver.userId, document: document),
            ],
          ),
        ],
      );
    },
  );
}

class _DecisionButtons extends ConsumerStatefulWidget {
  const _DecisionButtons({required this.driver});

  final AdminDriver driver;

  @override
  ConsumerState<_DecisionButtons> createState() => _DecisionButtonsState();
}

class _DecisionButtonsState extends ConsumerState<_DecisionButtons> {
  bool _busy = false;

  Future<void> _decide(DriverDecision decision) async {
    final name = widget.driver.fullName ?? widget.driver.email ?? 'kierowcy';
    String? reason;
    if (decision == DriverDecision.approve) {
      final confirmed = await _confirm(
        context,
        title: 'Zatwierdzić kierowcę?',
        message: '$name dostanie dostęp do aplikacji kierowcy i będzie mógł przyjmować kursy.',
        action: 'Zatwierdź',
      );
      if (!confirmed) return;
    } else {
      reason = await _askReason(
        context,
        title: decision == DriverDecision.reject ? 'Odrzucić wniosek?' : 'Zawiesić kierowcę?',
        action: decision == DriverDecision.reject ? 'Odrzuć' : 'Zawieś',
      );
      if (reason == null) return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(driverActionsProvider).decide(widget.driver.userId, decision, reason: reason);
      messenger.showSnackBar(SnackBar(content: Text(_doneMessage(decision))));
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(apiErrorMessage(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _doneMessage(DriverDecision decision) => switch (decision) {
    DriverDecision.approve => 'Kierowca zatwierdzony.',
    DriverDecision.reject => 'Wniosek odrzucony.',
    DriverDecision.suspend => 'Kierowca zawieszony.',
  };

  @override
  Widget build(BuildContext context) {
    final allowed = allowedDecisions(widget.driver.status);
    if (allowed.isEmpty) return const SizedBox.shrink();
    final enabled = !_busy;
    return Wrap(
      spacing: Space.sm,
      children: [
        if (allowed.contains(DriverDecision.approve))
          FilledButton.icon(
            onPressed: enabled ? () => _decide(DriverDecision.approve) : null,
            icon: const Icon(Icons.check),
            label: Text(widget.driver.status == DriverStatus.suspended ? 'Przywróć' : 'Zatwierdź'),
          ),
        if (allowed.contains(DriverDecision.reject))
          OutlinedButton.icon(
            onPressed: enabled ? () => _decide(DriverDecision.reject) : null,
            icon: const Icon(Icons.close),
            label: const Text('Odrzuć'),
          ),
        if (allowed.contains(DriverDecision.suspend))
          OutlinedButton.icon(
            onPressed: enabled ? () => _decide(DriverDecision.suspend) : null,
            icon: const Icon(Icons.block),
            label: const Text('Zawieś'),
          ),
      ],
    );
  }
}

Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Anuluj')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
        ],
      ),
    ) ??
    false;

/// Asks for the reason (3–500 characters, as the API requires). Null = cancelled.
Future<String?> _askReason(BuildContext context, {required String title, required String action}) =>
    showDialog<String>(
      context: context,
      builder: (context) => _ReasonDialog(title: title, action: action),
    );

class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({required this.title, required this.action});

  final String title;
  final String action;

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  final _controller = TextEditingController();
  final _formKey = GlobalKey<FormState>();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 420,
      child: Form(
        key: _formKey,
        child: TextFormField(
          controller: _controller,
          autofocus: true,
          maxLength: 500,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Powód (zobaczy go kierowca)',
            border: OutlineInputBorder(),
          ),
          validator: (value) =>
              (value ?? '').trim().length < 3 ? 'Podaj powód (co najmniej 3 znaki).' : null,
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Anuluj')),
      FilledButton(
        onPressed: () {
          if (_formKey.currentState!.validate()) {
            Navigator.pop(context, _controller.text.trim());
          }
        },
        child: Text(widget.action),
      ),
    ],
  );
}

/// One document: type, status and an image preview through a short-lived SAS link.
class DocumentCard extends ConsumerWidget {
  const DocumentCard({required this.userId, required this.document, super.key});

  final String userId;
  final DriverDocument document;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final uploaded = document.status != DocumentStatus.awaitingUpload;
    final expires = document.expiresOn;
    return SizedBox(
      width: 260,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 170,
              child: uploaded
                  ? _DocumentPreview(userId: userId, document: document)
                  : ColoredBox(
                      color: theme.colorScheme.surfaceContainerHighest,
                      child: const Center(child: Text('Plik nie został wysłany')),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.all(Space.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(documentTypeLabel(document.type), style: theme.textTheme.titleSmall),
                  Text(documentStatusLabel(document.status)),
                  if (expires != null) Text('Ważny do ${formatDayShort(expires)} ${expires.year}'),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DocumentPreview extends ConsumerWidget {
  const _DocumentPreview({required this.userId, required this.document});

  final String userId;
  final DriverDocument document;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = (userId: userId, documentId: document.id);
    return AsyncBody(
      value: ref.watch(documentUrlProvider(key)),
      onRetry: () => ref.invalidate(documentUrlProvider(key)),
      data: (signed) {
        final url = signed.url;
        final isImage = document.contentType.startsWith('image/');
        return InkWell(
          onTap: () => isImage
              ? showDialog<void>(
                  context: context,
                  builder: (context) => _ImageDialog(
                    title: documentTypeLabel(document.type),
                    url: url,
                    onOpen: () => ref.read(linkOpenerProvider)(Uri.parse(url)),
                  ),
                )
              : ref.read(linkOpenerProvider)(Uri.parse(url)),
          child: isImage
              ? Image.network(
                  url,
                  fit: BoxFit.cover,
                  // Without CORS on the storage account the bytes cannot be fetched by
                  // CanvasKit; then Flutter falls back to a plain <img> element.
                  webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
                  errorBuilder: (_, _, _) => const Center(child: Text('Nie udało się wczytać')),
                )
              : const Center(child: Text('Otwórz plik w nowej karcie')),
        );
      },
    );
  }
}

class _ImageDialog extends StatelessWidget {
  const _ImageDialog({required this.title, required this.url, required this.onOpen});

  final String title;
  final String url;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(title),
    content: SizedBox(
      width: 800,
      height: 600,
      child: InteractiveViewer(
        child: Image.network(
          url,
          fit: BoxFit.contain,
          webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
          errorBuilder: (_, _, _) => const Center(child: Text('Nie udało się wczytać')),
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: onOpen, child: const Text('Otwórz w nowej karcie')),
      FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Zamknij')),
    ],
  );
}
