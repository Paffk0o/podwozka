import 'package:podwozka_api/podwozka_api.dart';

import 'fakes.dart';

Ride cardRide({
  RideStatus status = RideStatus.requested,
  PaymentStatus payment = PaymentStatus.pending,
  PaymentMethod method = PaymentMethod.card,
  DateTime? scheduledAt,
  String? cancelReason,
}) => aRide(
  status: status,
  method: method,
  payment: payment,
  scheduledAt: scheduledAt,
  cancelReason: cancelReason,
);

const tick = Duration(milliseconds: 300);
