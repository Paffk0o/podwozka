@Tags(['unit'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_passenger/push_navigation.dart';
import 'package:podwozka_passenger/routes.dart';

/// Only the tapped-notification stream matters here.

void main() {
  group('Passenger push: target screen', () {
    test('maps a ride push to the home screen and a reservation notice to the ride details', () {
      const assigned = PushMessage(data: {'type': 'ride.driver_assigned', 'ride_id': 'r1'});
      const arrived = PushMessage(
        data: {'type': 'ride.status', 'ride_id': 'r1', 'status': 'arrived'},
      );
      const reservation = PushMessage(data: {'ride_id': 'r2'});
      expect(passengerPushTarget(assigned), Routes.home);
      expect(passengerPushTarget(arrived), Routes.home);
      expect(passengerPushTarget(reservation), Routes.rideDetails('r2'));
      expect(passengerPushTarget(const PushMessage()), Routes.home);
    });
  });
}
