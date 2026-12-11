import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

import '../data/document_picker.dart';
import '../providers/onboarding_controller.dart';
import 'expiry_dialog.dart';

/// Runs [action]; API errors and [done] show up as a snackbar.
Future<void> runShowingErrors(
  BuildContext context,
  Future<void> Function() action, {
  String? done,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await action();
    if (done != null) messenger.showSnackBar(SnackBar(content: Text(done)));
  } on Object catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(apiErrorMessage(e))));
  }
}

/// Asks for the expiry date first (backing out of the date picker sends nothing), then
/// picks the file and uploads it. Shared by the application and „Moje dokumenty”.
Future<void> addDocumentWithExpiry(
  BuildContext context,
  WidgetRef ref,
  DocumentType type,
  PickSource source,
) async {
  final controller = ref.read(onboardingProvider.notifier);
  DateTime? expiresOn;
  var indefinite = false;
  if (expiryRuleFor(type) != ExpiryRule.none) {
    final answer = await askExpiry(context, type, ref.read(todayProvider));
    if (answer == null) return;
    expiresOn = answer.date;
    indefinite = answer.indefinite;
  }
  if (!context.mounted) return;
  await runShowingErrors(
    context,
    () => controller.addDocument(type, source, expiresOn: expiresOn, indefinite: indefinite),
  );
}

class DocumentTile extends StatelessWidget {
  const DocumentTile({
    super.key,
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
