import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_stripe/flutter_stripe.dart' hide PaymentMethod;
import 'package:podwozka_api/podwozka_api.dart';

import '../../data/passenger_repository.dart';

/// How the user left the PaymentSheet. It says nothing about the payment itself — the app
/// never decides whether a payment succeeded (only `payment_status` from the API / WebSocket).
sealed class PaymentSheetResult {
  const PaymentSheetResult();
}

/// The user went through the sheet; confirmation still has to come from the server.
class PaymentSheetSubmitted extends PaymentSheetResult {
  const PaymentSheetSubmitted();
}

class PaymentSheetDismissed extends PaymentSheetResult {
  const PaymentSheetDismissed();
}

class PaymentSheetFailed extends PaymentSheetResult {
  const PaymentSheetFailed(this.message);

  /// Polish, ready for the UI.
  final String message;
}

/// Stripe PaymentSheet behind an interface (a fake in tests).
abstract interface class PaymentSheetService {
  Future<PaymentSheetResult> pay({
    required String clientSecret,
    required String publishableKey,
    required Brightness brightness,
  });
}

/// Shown when the sheet failed without a usable message (also for non-Stripe errors).
const paymentSheetGenericError = 'Płatność nie powiodła się.';

/// Shown when the ride waits for a card/BLIK payment but the app no longer has the
/// `client_secret` (it is never stored, so a restart loses it).
const paymentResumeLostMessage =
    'Nie można wznowić płatności po ponownym uruchomieniu aplikacji — '
    'anuluj zamówienie i zamów ponownie.';

/// Maps a Stripe error to what the UI shows.
PaymentSheetResult paymentSheetResultFromError(StripeException e) {
  if (e.error.code == FailureCode.Canceled) return const PaymentSheetDismissed();
  final detail = e.error.localizedMessage;
  return PaymentSheetFailed(
    detail == null || detail.isEmpty
        ? paymentSheetGenericError
        : 'Płatność nie powiodła się: $detail',
  );
}

class StripePaymentSheetService implements PaymentSheetService {
  const StripePaymentSheetService();

  @override
  Future<PaymentSheetResult> pay({
    required String clientSecret,
    required String publishableKey,
    required Brightness brightness,
  }) async {
    try {
      Stripe.publishableKey = publishableKey;
      await Stripe.instance.applySettings();
      await Stripe.instance.initPaymentSheet(
        paymentSheetParameters: SetupPaymentSheetParameters(
          paymentIntentClientSecret: clientSecret,
          merchantDisplayName: 'Podwózka',
          // BLIK is confirmed asynchronously (in the banking app).
          allowsDelayedPaymentMethods: true,
          style: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
        ),
      );
      await Stripe.instance.presentPaymentSheet();
      return const PaymentSheetSubmitted();
    } on StripeException catch (e) {
      return paymentSheetResultFromError(e);
    } on Object {
      // Plugin/platform errors (e.g. PlatformException, missing Activity) must not leave
      // the sheet "open" in the UI — the passenger can try again.
      return const PaymentSheetFailed(paymentSheetGenericError);
    }
  }
}

final paymentSheetServiceProvider = Provider<PaymentSheetService>(
  (ref) => const StripePaymentSheetService(),
);

/// Payment methods the backend has switched on (`GET /config`); cash when it cannot be read.
final availablePaymentMethodsProvider = FutureProvider<List<PaymentMethod>>((ref) async {
  try {
    final config = await ref.watch(passengerRepositoryProvider).config();
    final methods = config.paymentMethods;
    return methods == null || methods.isEmpty ? const [PaymentMethod.cash] : methods;
  } on Object {
    return const [PaymentMethod.cash];
  }
});

/// Polish payment line for a ride: „gotówka”, „karta — zablokowano”, „BLIK — opłacono”…
String paymentSummary(Ride ride) {
  final status = ride.paymentStatus;
  return switch (ride.paymentMethod) {
    PaymentMethod.cash => 'gotówka',
    PaymentMethod.card => 'karta — ${_cardStatus(status)}',
    PaymentMethod.blik => 'BLIK — ${_blikStatus(status)}',
  };
}

String _cardStatus(PaymentStatus status) => switch (status) {
  PaymentStatus.authorized => 'zablokowano',
  PaymentStatus.paid => 'pobrano',
  PaymentStatus.cancelled => 'zwolniono',
  PaymentStatus.refunded => 'zwrócono',
  PaymentStatus.failed => 'płatność nieudana',
  _ => 'czekamy na płatność',
};

String _blikStatus(PaymentStatus status) => switch (status) {
  PaymentStatus.paid => 'opłacono',
  PaymentStatus.refunded => 'zwrócono',
  PaymentStatus.cancelled => 'anulowano',
  PaymentStatus.failed => 'płatność nieudana',
  _ => 'czekamy na płatność',
};

/// `cancel_reason` the backend sets when it cancels an unpaid card/BLIK ride after the payment
/// timeout (`backend/app/modules/payments/service.py`). MUST match the backend text exactly;
/// the contract has no machine-readable code for it (a code field would be the clean fix).
const paymentNotConfirmedReason = 'Płatność nie została potwierdzona';

/// The backend cancels an unpaid card/BLIK ride after 15 minutes (`cancelled_by_passenger`,
/// reason [paymentNotConfirmedReason]). Other cancellations (by the passenger, by the system)
/// have other reasons and must not get the „nothing was charged” message.
bool paymentNotConfirmed(Ride ride) =>
    ride.paymentMethod != PaymentMethod.cash &&
    ride.status == RideStatus.cancelledByPassenger &&
    ride.cancelReason == paymentNotConfirmedReason;

/// Whether the payment of a finished ride reached its final state (nothing more to wait for).
bool paymentSettled(Ride ride) {
  if (ride.paymentMethod == PaymentMethod.cash) return true;
  return switch (ride.paymentStatus) {
    PaymentStatus.pending || PaymentStatus.authorized => false,
    // BLIK is paid up front: after a cancelled ride the refund is still to come.
    PaymentStatus.paid => ride.status == RideStatus.completed,
    _ => true,
  };
}
