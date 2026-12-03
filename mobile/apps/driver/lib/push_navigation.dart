import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:podwozka_core/podwozka_core.dart';

/// Tabs of the work mode (see `WorkScreen`).
abstract final class WorkTabs {
  static const work = 0;
  static const board = 1;
  static const earnings = 2;
  static const history = 3;
}

/// Selected tab of the work mode — a provider, so a tapped push can switch it.
class WorkTabController extends Notifier<int> {
  @override
  int build() {
    // Back to „Praca” after logging in again.
    ref.watch(authControllerProvider.select((auth) => auth.value?.subject));
    return WorkTabs.work;
  }

  void select(int tab) => state = tab;
}

final workTabProvider = NotifierProvider<WorkTabController, int>(WorkTabController.new);

/// Where a tapped push leads: a new offer → „Praca” (the offer card with its countdown);
/// reservation notices (only `ride_id`, e.g. the T−60 min reminder) → „Giełda” with
/// „Twoje rezerwacje”; anything else → „Praca”.
int driverPushTab(PushMessage message) =>
    message.type == null && message.rideId != null ? WorkTabs.board : WorkTabs.work;
