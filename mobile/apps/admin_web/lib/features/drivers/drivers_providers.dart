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
}

final driverActionsProvider = Provider<DriverActions>(DriverActions.new);
