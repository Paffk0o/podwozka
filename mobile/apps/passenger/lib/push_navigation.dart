import 'package:podwozka_core/podwozka_core.dart';

import 'routes.dart';

/// Where a tapped push leads: the ongoing ride („Kierowca w drodze”, „Kierowca na miejscu”,
/// status changes) is on the home screen; reservation notices open the ride's details.
String passengerPushTarget(PushMessage message) {
  final rideId = message.rideId;
  return switch (message.type) {
    'ride.driver_assigned' || 'ride.status' => Routes.home,
    _ when rideId != null => Routes.rideDetails(rideId),
    _ => Routes.home,
  };
}
