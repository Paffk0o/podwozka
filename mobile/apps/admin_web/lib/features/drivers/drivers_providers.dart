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

/// How often the list and the open details refresh themselves.
final driversPollIntervalProvider = Provider<Duration>((ref) => const Duration(seconds: 20));

/// Today's date for the expiry marks (a provider so tests can pin it).
final todayProvider = Provider<DateTime>((ref) => DateTime.now());

final driversProvider = FutureProvider<AdminDriverPage>(
  (ref) => ref
      .watch(adminRepositoryProvider)
      .drivers(status: ref.watch(driverStatusFilterProvider), limit: 100),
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
      ..invalidate(driverDetailProvider(userId));
    return result;
  }
}

final driverActionsProvider = Provider<DriverActions>(DriverActions.new);
