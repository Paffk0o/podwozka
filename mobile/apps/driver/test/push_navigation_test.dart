@Tags(['unit'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_driver/push_navigation.dart';

void main() {
  group('Driver push: target tab', () {
    test('maps a new-offer push to the „Praca” tab and a reservation reminder to „Giełda”', () {
      const offer = PushMessage(data: {'type': 'offer.new', 'offer_id': 'o1', 'ride_id': 'r1'});
      const reminder = PushMessage(data: {'ride_id': 'r2'});
      expect(driverPushTab(offer), WorkTabs.work);
      expect(driverPushTab(reminder), WorkTabs.board);
      expect(driverPushTab(const PushMessage()), WorkTabs.work);
    });
  });
}
