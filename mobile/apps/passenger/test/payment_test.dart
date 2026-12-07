@Tags(['unit'])
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_stripe/flutter_stripe.dart' as stripe;
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_passenger/data/passenger_repository.dart';
import 'package:podwozka_passenger/features/ordering/providers/order_controller.dart';
import 'package:podwozka_passenger/features/payment/payment_sheet_service.dart';
import 'package:podwozka_passenger/features/ride_tracking/providers/active_ride_controller.dart';
import 'package:podwozka_passenger/features/ride_tracking/providers/ride_stage.dart';

import 'fakes.dart';
import 'payment_fakes.dart';

class _BrokenConfigRepo extends FakePassengerRepository {
  @override
  Future<PublicConfig> config() => Future.error(Exception('offline'));
}

void main() {
  // The controller reads WidgetsBinding.instance (brightness for the sheet) — needed without testWidgets.
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Payment: methods, PaymentSheet flow and statuses', () {
    setUpAll(initPodwozkaFormatting);

    group('payment labels and stages', () {
      test('card and BLIK show the status from the API, cash stays as it was', () {
        String label(PaymentMethod m, PaymentStatus p) =>
            paymentSummary(cardRide(method: m, payment: p));
        expect(label(PaymentMethod.cash, PaymentStatus.cashDue), 'gotówka');
        expect(label(PaymentMethod.card, PaymentStatus.authorized), 'karta — zablokowano');
        expect(label(PaymentMethod.card, PaymentStatus.paid), 'karta — pobrano');
        expect(label(PaymentMethod.card, PaymentStatus.cancelled), 'karta — zwolniono');
        expect(label(PaymentMethod.card, PaymentStatus.failed), 'karta — płatność nieudana');
        expect(label(PaymentMethod.card, PaymentStatus.pending), 'karta — czekamy na płatność');
        expect(label(PaymentMethod.card, PaymentStatus.refunded), 'karta — zwrócono');
        expect(label(PaymentMethod.blik, PaymentStatus.paid), 'BLIK — opłacono');
        expect(label(PaymentMethod.blik, PaymentStatus.refunded), 'BLIK — zwrócono');
        expect(label(PaymentMethod.blik, PaymentStatus.cancelled), 'BLIK — anulowano');
        expect(label(PaymentMethod.blik, PaymentStatus.failed), 'BLIK — płatność nieudana');
      });

      test('a ride waits for payment only while requested with pending/failed payment', () {
        expect(passengerStage(cardRide()), PassengerStage.awaitingPayment);
        expect(
          passengerStage(cardRide(payment: PaymentStatus.failed)),
          PassengerStage.awaitingPayment,
        );
        expect(
          passengerStage(cardRide(payment: PaymentStatus.authorized)),
          PassengerStage.searching,
        );
        expect(
          passengerStage(cardRide(method: PaymentMethod.blik, payment: PaymentStatus.paid)),
          PassengerStage.searching,
        );
        expect(passengerStage(aRide()), PassengerStage.searching); // cash
        expect(PassengerStage.awaitingPayment.canCancel, isTrue);
        expect(isOngoing(cardRide()), isTrue);
      });

      test('Stripe errors: closing the sheet is not a failure', () {
        stripe.StripeException error(stripe.FailureCode code, [String? message]) =>
            stripe.StripeException(
              error: stripe.LocalizedErrorMessage(code: code, localizedMessage: message),
            );
        expect(
          paymentSheetResultFromError(error(stripe.FailureCode.Canceled)),
          isA<PaymentSheetDismissed>(),
        );
        expect(
          (paymentSheetResultFromError(
            error(stripe.FailureCode.Failed, 'Karta odrzucona'),
          ) as PaymentSheetFailed).message,
          'Płatność nie powiodła się: Karta odrzucona',
        );
        expect(
          (paymentSheetResultFromError(
            error(stripe.FailureCode.Failed),
          ) as PaymentSheetFailed).message,
          'Płatność nie powiodła się.',
        );
      });

      test(
        'a payment timeout is recognised by the backend reason, other cancellations are not',
        () {
          Ride cancelled(String? reason, {PaymentMethod method = PaymentMethod.card}) => cardRide(
            status: RideStatus.cancelledByPassenger,
            payment: PaymentStatus.cancelled,
            method: method,
            cancelReason: reason,
          );
          expect(paymentNotConfirmed(cancelled(paymentNotConfirmedReason)), isTrue);
          expect(paymentNotConfirmed(cancelled('Płatność kartą została anulowana')), isFalse);
          expect(paymentNotConfirmed(cancelled(null)), isFalse);
          expect(
            paymentNotConfirmed(cancelled(paymentNotConfirmedReason, method: PaymentMethod.cash)),
            isFalse,
          );
          // A reservation the passenger cancelled themselves (card authorisation released).
          expect(
            paymentNotConfirmed(
              cardRide(
                status: RideStatus.cancelledByPassenger,
                payment: PaymentStatus.cancelled,
                scheduledAt: DateTime.utc(2026, 11, 20, 10),
              ),
            ),
            isFalse,
          );
          expect(paymentNotConfirmed(aRide(status: RideStatus.cancelledByPassenger)), isFalse);
        },
      );
    });

    group('available methods and ordering', () {
      late FakePassengerRepository repo;
      late ProviderContainer container;

      setUp(() {
        repo = FakePassengerRepository();
        container = ProviderContainer(
          overrides: [
            passengerRepositoryProvider.overrideWithValue(repo),
            locationServiceProvider.overrideWithValue(FakeLocationService()),
          ],
        );
      });
      tearDown(() => container.dispose());

      Future<void> readyToOrder() async {
        container.read(orderControllerProvider.notifier)
          ..setPickup(wieliczka)
          ..setDestination(krakow);
        await pumpEventQueue();
      }

      test('/config decides which methods are on', () async {
        repo.methods = [PaymentMethod.cash, PaymentMethod.card];
        expect(await container.read(availablePaymentMethodsProvider.future), [
          PaymentMethod.cash,
          PaymentMethod.card,
        ]);
      });

      test('an unreadable /config means cash only', () async {
        final broken = ProviderContainer(
          overrides: [passengerRepositoryProvider.overrideWithValue(_BrokenConfigRepo())],
        );
        addTearDown(broken.dispose);
        expect(await broken.read(availablePaymentMethodsProvider.future), [PaymentMethod.cash]);
      });

      test('an empty list from /config also means cash', () async {
        repo.methods = const [];
        expect(await container.read(availablePaymentMethodsProvider.future), [PaymentMethod.cash]);
      });

      test('card is ordered when switched on, and the PaymentSheet data comes back', () async {
        repo
          ..methods = [PaymentMethod.cash, PaymentMethod.card, PaymentMethod.blik]
          ..orderPayment = aPaymentInit()
          ..onOrder = () async => cardRide();
        await container.read(availablePaymentMethodsProvider.future);
        await readyToOrder();
        container.read(orderControllerProvider.notifier).setPaymentMethod(PaymentMethod.card);

        final created = await container.read(orderControllerProvider.notifier).submit();

        expect(repo.orders, ['q1/card']);
        expect(created!.payment!.clientSecret, 'pi_1_secret_x');
        expect(container.read(orderControllerProvider).paymentMethod, PaymentMethod.card);
      });

      test('a method that is not available falls back to cash', () async {
        await container.read(availablePaymentMethodsProvider.future);
        await readyToOrder();
        container.read(orderControllerProvider.notifier).setPaymentMethod(PaymentMethod.blik);

        await container.read(orderControllerProvider.notifier).submit();

        expect(repo.orders, ['q1/cash']);
      });
    });

    group('PaymentSheet flow', () {
      late FakePassengerRepository repo;
      late FakePaymentSheetService sheet;
      late List<FakeTransport> transports;
      late PodwozkaSocket socket;
      late ProviderContainer container;

      FakeTransport server() => transports.last;
      TrackedRide? tracked() => container.read(activeRideProvider).value;
      ActiveRideController controller() => container.read(activeRideProvider.notifier);

      Future<void> start() async {
        container.listen(activeRideProvider, (_, _) {});
        await container.read(activeRideProvider.future);
      }

      Future<void> connect() async {
        await pumpEventQueue();
        server().server({
          'type': 'auth_ok',
          'user_id': 'u1',
          'roles': ['passenger'],
        });
        await pumpEventQueue();
      }

      void serverPayment(String status) =>
          server().server({'type': 'ride.payment', 'ride_id': 'r1', 'payment_status': status});

      setUp(() async {
        repo = FakePassengerRepository();
        sheet = FakePaymentSheetService();
        transports = [];
        socket = PodwozkaSocket(
          url: Uri.parse('ws://test/ws'),
          tokenProvider: ({bool forceRefresh = false}) async => 'token',
          connect: (_) {
            final t = FakeTransport();
            transports.add(t);
            return t;
          },
          backoff: const [Duration.zero],
        )..start();
        container = ProviderContainer(
          overrides: [
            passengerRepositoryProvider.overrideWithValue(repo),
            podwozkaSocketProvider.overrideWithValue(socket),
            paymentSheetServiceProvider.overrideWithValue(sheet),
          ],
        );
        await connect();
      });

      tearDown(() async {
        container.dispose();
        await socket.dispose();
      });

      test('card: sheet opens with the secret, waits for the server, then dispatch', () async {
        await start();
        controller().track(cardRide(), payment: aPaymentInit());
        expect(server().subscribedRides(), contains('r1')); // subscribed right after POST
        await pumpEventQueue();

        expect(sheet.calls, ['pi_1_secret_x/pk_test_x']);
        expect(tracked()!.paymentPhase, PaymentPhase.confirming);
        // Finishing the sheet does NOT mean paid — the ride is still waiting.
        expect(tracked()!.stage, PassengerStage.awaitingPayment);

        repo.rides['r1'] = cardRide(
          status: RideStatus.dispatching,
          payment: PaymentStatus.authorized,
        );
        serverPayment('authorized');
        await pumpEventQueue();

        expect(tracked()!.ride.paymentStatus, PaymentStatus.authorized);
        expect(tracked()!.stage, PassengerStage.searching);
      });

      test('BLIK: paid from the WebSocket starts the dispatch', () async {
        await start();
        controller().track(cardRide(method: PaymentMethod.blik), payment: aPaymentInit());
        await pumpEventQueue();

        repo.rides['r1'] = cardRide(
          method: PaymentMethod.blik,
          status: RideStatus.dispatching,
          payment: PaymentStatus.paid,
        );
        serverPayment('paid');
        await pumpEventQueue();

        expect(tracked()!.stage, PassengerStage.searching);
      });

      test('the server may be faster than the sheet closing (REST read after submit)', () async {
        await start();
        repo.rides['r1'] = cardRide(
          status: RideStatus.dispatching,
          payment: PaymentStatus.authorized,
        );
        controller().track(cardRide(), payment: aPaymentInit());
        await pumpEventQueue();

        expect(tracked()!.stage, PassengerStage.searching);
      });

      test('closing the sheet, then retry with the same secret', () async {
        sheet.results.add(const PaymentSheetDismissed());
        await start();
        controller().track(cardRide(), payment: aPaymentInit());
        await pumpEventQueue();

        expect(tracked()!.paymentPhase, PaymentPhase.interrupted);
        expect(tracked()!.paymentMessage, contains('nie została dokończona'));
        expect(tracked()!.canRetryPayment, isTrue);

        await controller().payNow();

        expect(sheet.calls, ['pi_1_secret_x/pk_test_x', 'pi_1_secret_x/pk_test_x']);
        expect(tracked()!.paymentPhase, PaymentPhase.confirming);
        expect(tracked()!.paymentMessage, isNull);
      });

      test('a Stripe error keeps its message', () async {
        sheet.results.add(const PaymentSheetFailed('Płatność nie powiodła się: Karta odrzucona'));
        await start();
        controller().track(cardRide(), payment: aPaymentInit());
        await pumpEventQueue();

        expect(tracked()!.paymentPhase, PaymentPhase.interrupted);
        expect(tracked()!.paymentMessage, 'Płatność nie powiodła się: Karta odrzucona');
      });

      test('failed from the WebSocket leaves the ride waiting and retryable', () async {
        await start();
        controller().track(cardRide(), payment: aPaymentInit());
        await pumpEventQueue();

        repo.rides['r1'] = cardRide(payment: PaymentStatus.failed);
        serverPayment('failed');
        await pumpEventQueue();

        expect(tracked()!.stage, PassengerStage.awaitingPayment);
        expect(tracked()!.ride.paymentStatus, PaymentStatus.failed);
        expect(tracked()!.canRetryPayment, isTrue);
      });

      test('timeout: the server cancels the ride, nothing was paid', () async {
        await start();
        controller().track(cardRide(), payment: aPaymentInit());
        await pumpEventQueue();

        repo.rides['r1'] = cardRide(
          status: RideStatus.cancelledByPassenger,
          payment: PaymentStatus.cancelled,
          cancelReason: paymentNotConfirmedReason,
        );
        server().server({
          'type': 'ride.status',
          'ride_id': 'r1',
          'status': 'cancelled_by_passenger',
        });
        await pumpEventQueue();

        expect(tracked()!.stage, PassengerStage.cancelledByPassenger);
        expect(paymentNotConfirmed(tracked()!.ride), isTrue);
      });

      test('a finished card ride stays followed until the capture (`paid`) arrives', () async {
        repo.active = [cardRide(status: RideStatus.inProgress, payment: PaymentStatus.authorized)];
        await start();
        repo.rides['r1'] = cardRide(
          status: RideStatus.completed,
          payment: PaymentStatus.authorized,
        );
        server().server({'type': 'ride.status', 'ride_id': 'r1', 'status': 'completed'});
        await pumpEventQueue();
        expect(tracked()!.stage, PassengerStage.completed);
        expect(server().sent.where((m) => m['type'] == 'unsubscribe'), isEmpty);

        repo.rides['r1'] = cardRide(status: RideStatus.completed, payment: PaymentStatus.paid);
        serverPayment('paid');
        await pumpEventQueue();

        expect(tracked()!.ride.paymentStatus, PaymentStatus.paid);
        expect(server().sent.last, {'type': 'unsubscribe', 'ride_id': 'r1'});
      });

      test('a cancelled BLIK ride waits for the refund', () {
        bool settled(RideStatus s, PaymentStatus p) =>
            paymentSettled(cardRide(method: PaymentMethod.blik, status: s, payment: p));
        expect(settled(RideStatus.cancelledByDriver, PaymentStatus.paid), isFalse);
        expect(settled(RideStatus.cancelledByDriver, PaymentStatus.refunded), isTrue);
        expect(settled(RideStatus.completed, PaymentStatus.paid), isTrue);
        expect(paymentSettled(aRide(status: RideStatus.completed)), isTrue); // cash
        expect(
          paymentSettled(cardRide(status: RideStatus.noDriver, payment: PaymentStatus.cancelled)),
          isTrue,
        );
        expect(paymentSettled(cardRide(status: RideStatus.noDriver)), isFalse);
      });

      test('a paid reservation goes back to the order screen', () async {
        final at = DateTime.now().add(const Duration(days: 2));
        await start();
        controller().track(cardRide(scheduledAt: at), payment: aPaymentInit());
        await pumpEventQueue();

        repo.rides['r1'] = cardRide(
          status: RideStatus.scheduled,
          payment: PaymentStatus.authorized,
          scheduledAt: at,
        );
        serverPayment('authorized');
        await pumpEventQueue();

        expect(tracked(), isNull);
      });

      test('a reload after a reconnect keeps the secret for a retry', () async {
        sheet.results.add(const PaymentSheetDismissed());
        await start();
        repo.active = [cardRide()];
        controller().track(cardRide(), payment: aPaymentInit());
        await pumpEventQueue();

        server().drop();
        await pumpEventQueue();
        await Future<void>.delayed(Duration.zero);
        await connect();
        await container.read(activeRideProvider.future);

        expect(tracked()!.canRetryPayment, isTrue);
        expect(tracked()!.paymentPhase, PaymentPhase.interrupted);
      });

      test('after an app restart the ride waits without a secret (no retry)', () async {
        repo.active = [cardRide()];
        await start();

        expect(tracked()!.stage, PassengerStage.awaitingPayment);
        expect(tracked()!.canRetryPayment, isFalse);
        await controller().payNow();
        expect(sheet.calls, isEmpty);
      });

      test('opening the sheet twice at once does nothing', () async {
        await start();
        sheet.hold = Completer<PaymentSheetResult>();
        controller().track(cardRide(), payment: aPaymentInit());
        await pumpEventQueue();
        expect(tracked()!.paymentPhase, PaymentPhase.presenting);

        await controller().payNow();
        expect(sheet.calls, hasLength(1));
        sheet.hold!.complete(const PaymentSheetSubmitted());
        await pumpEventQueue();
      });

      test('the result for a ride that is no longer shown is ignored', () async {
        await start();
        sheet.hold = Completer<PaymentSheetResult>();
        controller().track(cardRide(), payment: aPaymentInit());
        await pumpEventQueue();
        controller().dismiss();

        sheet.hold!.complete(const PaymentSheetSubmitted());
        await pumpEventQueue();

        expect(tracked(), isNull);
      });
    });
  });
}
