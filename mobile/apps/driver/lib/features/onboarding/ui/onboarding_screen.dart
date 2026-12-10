import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

import '../data/document_picker.dart';
import '../providers/onboarding_controller.dart';
import 'expiry_dialog.dart';

/// Driver application: vehicle + region → four document photos → submit → status.
class OnboardingScreen extends ConsumerWidget {
  const OnboardingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final onboarding = ref.watch(onboardingProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Wniosek kierowcy'),
        actions: [
          IconButton(
            tooltip: 'Wyloguj',
            icon: const Icon(Icons.logout),
            onPressed: () => ref.read(authControllerProvider.notifier).logout(),
          ),
        ],
      ),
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

  Future<void> _run(BuildContext context, Future<void> Function() action, {String? done}) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
      if (done != null) messenger.showSnackBar(SnackBar(content: Text(done)));
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(apiErrorMessage(e))));
    }
  }

  /// Asks for the expiry date first; backing out of the date picker sends nothing.
  Future<void> _add(
    BuildContext context,
    WidgetRef ref,
    DocumentType type,
    PickSource source,
  ) async {
    final controller = ref.read(onboardingProvider.notifier);
    DateTime? expiresOn;
    var indefinite = false;
    if (expiryRuleFor(type) != ExpiryRule.none) {
      final today = ref.read(todayProvider);
      final answer = await askExpiry(context, type, today);
      if (answer == null) return;
      expiresOn = answer.date;
      indefinite = answer.indefinite;
    }
    if (!context.mounted) return;
    await _run(
      context,
      () => controller.addDocument(type, source, expiresOn: expiresOn, indefinite: indefinite),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = state.profile;
    final today = ref.watch(todayProvider);
    final status = applicationStatusText(profile);
    final editable = isEditable(profile);
    final controller = ref.read(onboardingProvider.notifier);
    final theme = Theme.of(context);
    final missing = profile == null ? const <DocumentType>[] : missingDocuments(profile);
    return RefreshIndicator(
      onRefresh: controller.refreshStatus,
      // A short form: everything is built at once (no lazy list), so state stays findable.
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(Space.md, Space.xs, Space.md, Space.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _StatusCard(status: status, driverStatus: profile?.status),
            const SizedBox(height: Space.md),
            Text('Dane auta', style: theme.textTheme.titleLarge),
            const SizedBox(height: Space.sm),
            _VehicleForm(
              profile: profile,
              enabled: editable && !state.saving,
              onSave: (regionId, vehicle) => _run(
                context,
                () => controller.saveApplication(regionId: regionId, vehicle: vehicle),
                done: 'Zapisano dane auta i gminę.',
              ),
            ),
            const SizedBox(height: Space.lg),
            Text('Dokumenty', style: theme.textTheme.titleLarge),
            if (profile == null) ...[
              const SizedBox(height: Space.xs),
              const InlineMessage('Najpierw zapisz dane auta — potem dodasz zdjęcia dokumentów.'),
            ],
            for (final type in requiredDocuments)
              Padding(
                padding: const EdgeInsets.only(top: Space.sm),
                child: _DocumentTile(
                  type: type,
                  document: latestDocuments(profile)[type],
                  upload: state.uploads[type],
                  enabled: profile != null && editable,
                  today: today,
                  onPick: (source) => _add(context, ref, type, source),
                ),
              ),
            const SizedBox(height: Space.lg),
            if (editable && missing.isNotEmpty) ...[
              InlineMessage(
                'Brakuje: ${missing.map(documentLabel).join(', ')}.',
                kind: InlineMessageKind.error,
              ),
              const SizedBox(height: Space.sm),
            ],
            if (editable)
              FilledButton(
                onPressed: canSubmit(profile) && !state.saving
                    ? () =>
                          _run(context, controller.submit, done: 'Wniosek wysłany do weryfikacji.')
                    : null,
                child: const Text('Wyślij wniosek'),
              )
            else
              OutlinedButton.icon(
                onPressed: () => _run(context, controller.refreshStatus),
                icon: const Icon(Icons.refresh),
                label: const Text('Sprawdź status'),
              ),
          ],
        ),
      ),
    );
  }
}

/// Application status banner: icon, title and explanation in the colour of the state.
class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.status, required this.driverStatus});

  final ({String title, String body}) status;
  final DriverStatus? driverStatus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (background, foreground) = switch (driverStatus) {
      DriverStatus.rejected ||
      DriverStatus.suspended => (scheme.errorContainer, scheme.onErrorContainer),
      DriverStatus.approved => (scheme.secondaryContainer, scheme.onSecondaryContainer),
      _ => (scheme.tertiaryContainer, scheme.onTertiaryContainer),
    };
    return DecoratedBox(
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(Radii.md)),
      child: Padding(
        padding: const EdgeInsets.all(Space.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(switch (driverStatus) {
              DriverStatus.pending => Icons.hourglass_top,
              DriverStatus.rejected => Icons.error_outline,
              DriverStatus.suspended => Icons.block,
              DriverStatus.approved => Icons.verified,
              _ => Icons.badge_outlined,
            }, color: foreground),
            const SizedBox(width: Space.xs),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    status.title,
                    style: theme.textTheme.titleMedium?.copyWith(color: foreground),
                  ),
                  Text(status.body, style: theme.textTheme.bodyMedium?.copyWith(color: foreground)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VehicleForm extends ConsumerStatefulWidget {
  const _VehicleForm({required this.profile, required this.enabled, required this.onSave});

  final DriverProfile? profile;
  final bool enabled;
  final Future<void> Function(String regionId, Vehicle vehicle) onSave;

  @override
  ConsumerState<_VehicleForm> createState() => _VehicleFormState();
}

class _VehicleFormState extends ConsumerState<_VehicleForm> {
  final _formKey = GlobalKey<FormState>();
  late final _make = TextEditingController(text: widget.profile?.vehicle.make);
  late final _model = TextEditingController(text: widget.profile?.vehicle.model);
  late final _color = TextEditingController(text: widget.profile?.vehicle.color);
  late final _plate = TextEditingController(text: widget.profile?.vehicle.plate);
  late int _seats = widget.profile?.vehicle.seats ?? 4;
  late String? _regionId = widget.profile?.regionId;

  @override
  void dispose() {
    for (final c in [_make, _model, _color, _plate]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    await widget.onSave(
      _regionId!,
      Vehicle(
        make: _make.text.trim(),
        model: _model.text.trim(),
        color: _color.text.trim(),
        plate: normalizePlate(_plate.text),
        seats: _seats,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final regions = ref.watch(regionsProvider);
    final enabled = widget.enabled;
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PodwozkaDropdownField<String>(
            label: 'Gmina, w której jeździsz',
            initialValue: _regionId,
            items: [
              for (final region in regions.value ?? const <Region>[])
                DropdownMenuItem(value: region.id, child: Text(region.name)),
            ],
            onChanged: enabled ? (value) => setState(() => _regionId = value) : null,
            validator: (value) => value == null ? 'Wybierz gminę.' : null,
          ),
          const SizedBox(height: Space.sm),
          PodwozkaTextField(
            label: 'Marka',
            controller: _make,
            enabled: enabled,
            hint: 'Skoda',
            textCapitalization: TextCapitalization.words,
            validator: (v) => requiredText(v, 'markę'),
          ),
          const SizedBox(height: Space.sm),
          PodwozkaTextField(
            label: 'Model',
            controller: _model,
            enabled: enabled,
            hint: 'Octavia',
            textCapitalization: TextCapitalization.words,
            validator: (v) => requiredText(v, 'model'),
          ),
          const SizedBox(height: Space.sm),
          PodwozkaTextField(
            label: 'Kolor',
            controller: _color,
            enabled: enabled,
            hint: 'szary',
            validator: (v) => requiredText(v, 'kolor'),
          ),
          const SizedBox(height: Space.sm),
          PodwozkaTextField(
            label: 'Nr rejestracyjny',
            controller: _plate,
            enabled: enabled,
            hint: 'KWI 12345',
            textCapitalization: TextCapitalization.characters,
            validator: validatePlate,
          ),
          const SizedBox(height: Space.sm),
          PodwozkaDropdownField<int>(
            label: 'Miejsca dla pasażerów',
            initialValue: _seats,
            items: [for (var n = 1; n <= 8; n++) DropdownMenuItem(value: n, child: Text('$n'))],
            onChanged: enabled ? (value) => setState(() => _seats = value ?? 4) : null,
          ),
          if (enabled) ...[
            const SizedBox(height: Space.sm),
            FilledButton.tonal(
              onPressed: _save,
              child: Text(
                widget.profile == null ? 'Zapisz i przejdź do dokumentów' : 'Zapisz zmiany',
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _DocumentTile extends StatelessWidget {
  const _DocumentTile({
    required this.type,
    required this.document,
    required this.upload,
    required this.enabled,
    required this.today,
    required this.onPick,
  });

  final DocumentType type;
  final DriverDocument? document;
  final DocumentUpload? upload;
  final bool enabled;
  final DateTime today;
  final void Function(PickSource source) onPick;

  bool _expired(DriverDocument doc) {
    final expiresOn = doc.expiresOn;
    return expiresOn != null && classifyExpiry(expiresOn, today).state == ExpiryState.expired;
  }

  String _withExpiry(String base, DriverDocument doc) {
    final expiry = expiryLabel(doc, today);
    return expiry == null ? base : '$base. $expiry';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final upload = this.upload;
    final doc = document;
    final (rowStatus, label) = switch (doc?.status) {
      _ when upload != null && upload.inProgress => (DocumentRowStatus.uploading, 'Wysyłanie…'),
      _ when upload?.error != null => (DocumentRowStatus.problem, upload!.error!),
      DocumentStatus.accepted => (
        _expired(doc!) ? DocumentRowStatus.problem : DocumentRowStatus.accepted,
        _withExpiry('Zaakceptowany', doc),
      ),
      DocumentStatus.uploaded => (
        _expired(doc!) ? DocumentRowStatus.problem : DocumentRowStatus.added,
        _withExpiry('Dodany', doc),
      ),
      DocumentStatus.rejected => (
        DocumentRowStatus.problem,
        doc?.reviewComment == null
            ? 'Odrzucony — wymień ten dokument'
            : 'Odrzucony. Powód: ${doc!.reviewComment}. Wymień ten dokument.',
      ),
      _ => (DocumentRowStatus.missing, 'Brakuje'),
    };
    final canPickPdf = type != DocumentType.driverPhoto;
    return DocumentRow(
      title: documentLabel(type),
      hint: documentHint(type),
      status: rowStatus,
      statusLabel: label,
      progress: upload?.progress,
      trailing: enabled && !(upload?.inProgress ?? false)
          ? PopupMenuButton<PickSource>(
              tooltip: 'Dodaj zdjęcie: ${documentLabel(type)}',
              icon: Icon(isDocumentDone(doc) ? Icons.replay : Icons.add_a_photo),
              style: IconButton.styleFrom(
                backgroundColor: scheme.secondaryContainer,
                foregroundColor: scheme.onSecondaryContainer,
              ),
              onSelected: onPick,
              itemBuilder: (_) => [
                const PopupMenuItem(value: PickSource.camera, child: Text('Zrób zdjęcie')),
                const PopupMenuItem(value: PickSource.gallery, child: Text('Wybierz z galerii')),
                if (canPickPdf)
                  const PopupMenuItem(value: PickSource.pdf, child: Text('Wybierz plik PDF')),
              ],
            )
          : null,
    );
  }
}
