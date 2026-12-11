import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

import '../onboarding/providers/onboarding_controller.dart';

/// One document type of an approved driver: the document in force and what is being replaced.
///
/// The API returns every uploaded document. [current] is the newest `accepted` one (it stays in
/// force until the admin accepts a replacement); [pending] and [rejected] are replacements
/// uploaded AFTER it. Older rejected documents are history and are not shown.
class DocumentSlot {
  const DocumentSlot({required this.type, this.current, this.pending, this.rejected});

  final DocumentType type;
  final DriverDocument? current;

  /// Newest `uploaded` document newer than [current]: waiting for the admin.
  final DriverDocument? pending;

  /// Newest `rejected` document newer than [current] (and than [pending]): needs a new upload.
  final DriverDocument? rejected;

  bool get isEmpty => current == null && pending == null && rejected == null;

  /// The document the tile is about: the one in force, otherwise what waits or was rejected.
  DriverDocument? get shown => current ?? pending ?? rejected;
}

/// Newest first; a missing `uploadedAt` counts as the oldest, equal times keep the later one first.
List<DriverDocument> _newestFirst(Iterable<DriverDocument> docs) {
  final indexed = docs.toList().asMap().entries.toList()
    ..sort((a, b) {
      final at = a.value.uploadedAt;
      final bt = b.value.uploadedAt;
      final byTime = at == null || bt == null
          ? (at == null ? (bt == null ? 0 : 1) : -1)
          : bt.compareTo(at);
      return byTime != 0 ? byTime : b.key.compareTo(a.key);
    });
  return [for (final e in indexed) e.value];
}

/// Slots for the four required types, in the order the driver is asked for them.
List<DocumentSlot> documentSlots(DriverProfile? profile) {
  final all = profile?.documents ?? const <DriverDocument>[];
  return [
    for (final type in requiredDocuments)
      _slot(type, _newestFirst(all.where((d) => d.type == type))),
  ];
}

DocumentSlot _slot(DocumentType type, List<DriverDocument> newestFirst) {
  final currentAt = newestFirst.indexWhere((d) => d.status == DocumentStatus.accepted);
  final newer = currentAt < 0 ? newestFirst : newestFirst.sublist(0, currentAt);
  final pendingAt = newer.indexWhere((d) => d.status == DocumentStatus.uploaded);
  final rejectedAt = newer.indexWhere((d) => d.status == DocumentStatus.rejected);
  return DocumentSlot(
    type: type,
    current: currentAt < 0 ? null : newestFirst[currentAt],
    pending: pendingAt < 0 ? null : newer[pendingAt],
    rejected: rejectedAt < 0 || (pendingAt >= 0 && pendingAt < rejectedAt)
        ? null
        : newer[rejectedAt],
  );
}

enum DocumentAlertKind { expired, expiringSoon }

/// A document in force that is expired or expires within [expiryWarningDays].
class DocumentAlert {
  const DocumentAlert({
    required this.type,
    required this.kind,
    required this.daysLeft,
    required this.replacementPending,
  });

  final DocumentType type;
  final DocumentAlertKind kind;
  final int daysLeft;

  /// A replacement is already waiting for the admin.
  final bool replacementPending;
}

/// Alerts about documents in force, expired first, then the soonest to expire. A pending
/// replacement never hides that the one in force expired (and vice versa a document without
/// a date raises nothing).
List<DocumentAlert> documentAlerts(DriverProfile? profile, DateTime today) {
  final alerts = <DocumentAlert>[];
  for (final slot in documentSlots(profile)) {
    final expiresOn = slot.current?.expiresOn;
    if (expiresOn == null) continue;
    final info = classifyExpiry(expiresOn, today);
    if (info.state == ExpiryState.valid) continue;
    alerts.add(
      DocumentAlert(
        type: slot.type,
        kind: info.state == ExpiryState.expired
            ? DocumentAlertKind.expired
            : DocumentAlertKind.expiringSoon,
        daysLeft: info.daysLeft,
        replacementPending: slot.pending != null,
      ),
    );
  }
  alerts.sort((a, b) => a.daysLeft.compareTo(b.daysLeft));
  return alerts;
}

bool hasExpiredDocument(List<DocumentAlert> alerts) =>
    alerts.any((a) => a.kind == DocumentAlertKind.expired);

/// „wygasł / wygasła / wygasło” in the form of the document name.
String _expiredVerb(DocumentType type) => switch (type) {
  DocumentType.drivingLicense => 'wygasło',
  DocumentType.vehicleRegistration => 'wygasł',
  DocumentType.insuranceOc => 'wygasła',
  DocumentType.driverPhoto => 'wygasło',
};

String documentAlertText(DocumentAlert alert) {
  final label = documentLabel(alert.type);
  if (alert.kind == DocumentAlertKind.expired) {
    final base = '$label ${_expiredVerb(alert.type)} — nie możesz przyjmować nowych kursów.';
    return alert.replacementPending ? '$base Nowy dokument czeka na akceptację.' : base;
  }
  final when = switch (alert.daysLeft) {
    0 => 'dziś jest ostatni dzień ważności',
    1 => 'wygasa jutro',
    final n => 'wygasa za $n dni',
  };
  final base = '$label $when.';
  return alert.replacementPending ? '$base Nowy dokument czeka na akceptację.' : base;
}
