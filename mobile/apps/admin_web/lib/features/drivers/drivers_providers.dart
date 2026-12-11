import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:podwozka_api/podwozka_api.dart';

import '../../data/admin_repository.dart';

/// Status filter of the applications list; `null` = all. Starts on applications waiting
/// for a decision.
class DriverStatusFilter extends Notifier<DriverStatus?> {
  @override
  DriverStatus? build() => DriverStatus.pending;

  void select(DriverStatus? status) => state = status;
}

final driverStatusFilterProvider = NotifierProvider<DriverStatusFilter, DriverStatus?>(
  DriverStatusFilter.new,
);

/// „Dokumenty do sprawdzenia”: approved / suspended drivers with a replacement document waiting
/// (replaces the status filter while on).
class DocumentsToReviewFilter extends Notifier<bool> {
  @override
  bool build() => false;

  void select(bool value) => state = value;
}

final documentsToReviewFilterProvider = NotifierProvider<DocumentsToReviewFilter, bool>(
  DocumentsToReviewFilter.new,
);

/// How often the list and the open details refresh themselves.
final driversPollIntervalProvider = Provider<Duration>((ref) => const Duration(seconds: 20));

/// Today's date for the expiry marks (a provider so tests can pin it).
final todayProvider = Provider<DateTime>((ref) => DateTime.now());

final driversProvider = FutureProvider<AdminDriverPage>((ref) {
  final review = ref.watch(documentsToReviewFilterProvider);
  return ref
      .watch(adminRepositoryProvider)
      .drivers(
        status: review ? null : ref.watch(driverStatusFilterProvider),
        documentsToReview: review,
        limit: 100,
      );
});

/// Number of drivers with documents to review (`total` of the API) for the filter chip.
final documentsToReviewCountProvider = FutureProvider<int>(
  (ref) async =>
      (await ref.watch(adminRepositoryProvider).drivers(documentsToReview: true, limit: 1)).total,
);

/// Driver whose details are shown next to the list.
class SelectedDriver extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? userId) => state = userId;
}

final selectedDriverProvider = NotifierProvider<SelectedDriver, String?>(SelectedDriver.new);

final driverDetailProvider = FutureProvider.family<AdminDriver, String>(
  (ref, userId) => ref.watch(adminRepositoryProvider).driver(userId),
);

/// Short-lived read-only SAS link of one document (fresh on every open of the details).
final documentUrlProvider = FutureProvider.autoDispose
    .family<SignedUrl, ({String userId, String documentId})>(
      (ref, key) => ref.watch(adminRepositoryProvider).documentUrl(key.userId, key.documentId),
    );

/// Decisions on an application. Each refreshes the list and the details afterwards.
enum DriverDecision { approve, reject, suspend }

/// Documents of a pending or rejected application can be rejected one by one (the backend
/// answers 409 otherwise); only an uploaded file can be judged.
bool canRejectDocument(DriverStatus status, DocumentStatus documentStatus) =>
    (status == DriverStatus.pending || status == DriverStatus.rejected) &&
    (documentStatus == DocumentStatus.uploaded || documentStatus == DocumentStatus.accepted);

/// A replacement document (`uploaded`) of an approved or suspended driver is judged on its own:
/// „Zaakceptuj” makes it the document in force, „Odrzuć dokument” keeps the driver approved.
bool canAcceptDocument(DriverStatus status, DocumentStatus documentStatus) =>
    (status == DriverStatus.approved || status == DriverStatus.suspended) &&
    documentStatus == DocumentStatus.uploaded;

/// Rejecting is offered for a pending / rejected application ([canRejectDocument]) and for a
/// replacement document ([canAcceptDocument]).
bool canRejectAnyDocument(DriverStatus status, DocumentStatus documentStatus) =>
    canRejectDocument(status, documentStatus) || canAcceptDocument(status, documentStatus);

/// Documents in the order shown. For approved / suspended drivers the documents of one type sit
/// next to each other, the one in force first; for an application the API order is kept.
List<DriverDocument> orderedDocuments(AdminDriver driver) {
  if (!_hasReplacements(driver.status)) return driver.documents;
  final indexed = driver.documents.asMap().entries.toList()
    ..sort((a, b) {
      final byType = a.value.type.index.compareTo(b.value.type.index);
      if (byType != 0) return byType;
      final byStatus = _rank(a.value.status).compareTo(_rank(b.value.status));
      if (byStatus != 0) return byStatus;
      final at = a.value.uploadedAt;
      final bt = b.value.uploadedAt;
      // Several documents in force (history): the newest first.
      final byTime = at == null || bt == null ? 0 : bt.compareTo(at);
      return byTime != 0 ? byTime : a.key.compareTo(b.key);
    });
  return [for (final e in indexed) e.value];
}

bool _hasReplacements(DriverStatus status) =>
    status == DriverStatus.approved || status == DriverStatus.suspended;

int _rank(DocumentStatus status) => status == DocumentStatus.accepted ? 0 : 1;

/// „Obowiązujący” / „Nowy, do sprawdzenia” for the documents of an approved or suspended driver
/// (null = no mark). „Obowiązujący” only when a replacement of the same type is waiting, so the
/// two cards of one type can be told apart.
String? documentRoleLabel(AdminDriver driver, DriverDocument document) {
  if (!_hasReplacements(driver.status)) return null;
  if (document.status == DocumentStatus.uploaded) return 'Nowy, do sprawdzenia';
  if (document.status != DocumentStatus.accepted) return null;
  final sameType = driver.documents.where((d) => d.type == document.type);
  if (!sameType.any((d) => d.status == DocumentStatus.uploaded)) return null;
  final newestAccepted = orderedDocuments(driver)
      .firstWhere((d) => d.type == document.type && d.status == DocumentStatus.accepted);
  return newestAccepted.id == document.id ? 'Obowiązujący' : null;
}

/// Which decisions make sense for a status (the backend enforces the same rules with 409).
Set<DriverDecision> allowedDecisions(DriverStatus status) => switch (status) {
  DriverStatus.pending => const {DriverDecision.approve, DriverDecision.reject},
  DriverStatus.approved => const {DriverDecision.suspend},
  DriverStatus.suspended => const {DriverDecision.approve},
  DriverStatus.rejected || DriverStatus.draft => const {},
};

class DriverActions {
  DriverActions(this._ref);

  final Ref _ref;

  Future<AdminDriver> decide(String userId, DriverDecision decision, {String? reason}) async {
    final repository = _ref.read(adminRepositoryProvider);
    final result = switch (decision) {
      DriverDecision.approve => await repository.approve(userId),
      DriverDecision.reject => await repository.reject(userId, reason!),
      DriverDecision.suspend => await repository.suspend(userId, reason!),
    };
    _ref
      ..invalidate(driversProvider)
      ..invalidate(documentsToReviewCountProvider)
      ..invalidate(driverDetailProvider(userId));
    return result;
  }

  /// Rejects one uploaded document with a reason the driver will see.
  Future<AdminDriver> rejectDocument(String userId, String documentId, String reason) async {
    final result = await _ref
        .read(adminRepositoryProvider)
        .rejectDocument(userId, documentId, reason);
    _ref
      ..invalidate(driversProvider)
      ..invalidate(documentsToReviewCountProvider)
      ..invalidate(driverDetailProvider(userId));
    return result;
  }

  /// Accepts a replacement document: it becomes the one in force.
  Future<AdminDriver> acceptDocument(String userId, String documentId) async {
    final result = await _ref.read(adminRepositoryProvider).acceptDocument(userId, documentId);
    _ref
      ..invalidate(driversProvider)
      ..invalidate(documentsToReviewCountProvider)
      ..invalidate(driverDetailProvider(userId));
    return result;
  }
}

final driverActionsProvider = Provider<DriverActions>(DriverActions.new);
