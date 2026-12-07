@Tags(['unit'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_passenger/features/ride_tracking/providers/ride_stage.dart';

import 'fakes.dart';

void main() {
  group('Ride tracking: payment wait and reservation window', () {
    test('a card or BLIK ride waits for payment only while requested and not yet authorized', () {
      bool waits(PaymentMethod method, RideStatus status, PaymentStatus payment) =>
          isAwaitingPayment(aRide(method: method, status: status, payment: payment));

      expect(waits(PaymentMethod.card, RideStatus.requested, PaymentStatus.pending), isTrue);
      expect(waits(PaymentMethod.blik, RideStatus.requested, PaymentStatus.failed), isTrue);
      expect(waits(PaymentMethod.card, RideStatus.requested, PaymentStatus.authorized), isFalse);
      expect(waits(PaymentMethod.card, RideStatus.dispatching, PaymentStatus.pending), isFalse);
      expect(waits(PaymentMethod.cash, RideStatus.requested, PaymentStatus.cashDue), isFalse);
    });

    test('a claimed reservation turns into a ride exactly 60 minutes before pickup', () {
      final now = DateTime.utc(2026, 11, 18, 10);
      Ride claimed(Duration before) =>
          aRide(status: RideStatus.accepted, scheduledAt: now.add(before), driver: jan);

      const justOutside = Duration(minutes: 61);
      expect(passengerStage(claimed(justOutside), now: now), PassengerStage.scheduled);
      expect(isOngoing(claimed(justOutside), now: now), isFalse);
      expect(passengerStage(claimed(reservationLeadTime), now: now), PassengerStage.driverAssigned);
      expect(isOngoing(claimed(reservationLeadTime), now: now), isTrue);
    });

    test('finished and cancelled rides are never ongoing', () {
      for (final status in [
        RideStatus.completed,
        RideStatus.cancelledByPassenger,
        RideStatus.cancelledByDriver,
        RideStatus.noDriver,
      ]) {
        expect(isOngoing(aRide(status: status)), isFalse, reason: status.value);
      }
    });
  });
}
