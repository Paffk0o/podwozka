@Tags(['unit'])
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_passenger/data/passenger_repository.dart';
import 'package:podwozka_passenger/features/payment/payment_sheet_service.dart';
import 'package:podwozka_passenger/features/ride_tracking/providers/active_ride_controller.dart';
import 'package:podwozka_passenger/features/ride_tracking/providers/ride_stage.dart';

import 'fakes.dart';

Ride cardRide({
  RideStatus status = RideStatus.requested,
  PaymentStatus payment = PaymentStatus.pending,
}) => aRide(status: status, method: PaymentMethod.card, payment: payment);

/// The signed-in account, switched by the test (stands in for the login flow).
class _Subject extends Notifier<String?> {
  @override
  String? build() => 'passenger-a';

  void signIn(String? subject) => state = subject;
}

final _subjectProvider = NotifierProvider<_Subject, String?>(_Subject.new);

void main() {
  group('Ride tracking: stale answers and account switch', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    setUpAll(initPodwozkaFormatting);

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
          sessionSubjectProvider.overrideWith((ref) => ref.watch(_subjectProvider)),
        ],
      );
      await pumpEventQueue();
      server().server({
        'type': 'auth_ok',
        'user_id': 'u1',
        'roles': ['passenger'],
      });
      await pumpEventQueue();
    });

    tearDown(() async {
      container.dispose();
      await socket.dispose();
    });

    group('PaymentSheet errors', () {
      test('a non-Stripe error leaves `presenting` and the payment can be retried', () async {
        sheet.error = PlatformException(code: 'no_activity');
        await start();
        controller().track(cardRide(), payment: aPaymentInit());
        await pumpEventQueue();

        expect(tracked()!.paymentPhase, PaymentPhase.interrupted);
        expect(tracked()!.paymentMessage, paymentSheetGenericError);

        await controller().payNow();

        expect(sheet.calls, hasLength(2));
        expect(tracked()!.paymentPhase, PaymentPhase.confirming);
      });

      test('the Stripe service maps a plugin failure to a failed result', () async {
        // No Stripe plugin in tests: the method channel fails with a non-Stripe error.
        final result = await const StripePaymentSheetService().pay(
          clientSecret: 'pi_1_secret_x',
          publishableKey: 'pk_test_x',
          brightness: Brightness.light,
        );

        expect(result, isA<PaymentSheetFailed>());
        expect((result as PaymentSheetFailed).message, paymentSheetGenericError);
      });
    });

    group('late REST answers ', () {
      test('an older answer does not overwrite a newer one', () async {
        await start();
        controller().track(cardRide());
        final answers = <Completer<Ride>>[];
        repo.onRide = (_) {
          final answer = Completer<Ride>();
          answers.add(answer);
          return answer.future;
        };

        final first = controller().refresh();
        final second = controller().refresh();
        answers[1].complete(
          cardRide(status: RideStatus.dispatching, payment: PaymentStatus.authorized),
        );
        await second;
        answers[0].complete(cardRide());
        await first;

        expect(tracked()!.ride.paymentStatus, PaymentStatus.authorized);
        expect(tracked()!.stage, PassengerStage.searching);
      });

      test(
        'an answer that comes after the sheet closed does not bring `presenting` back',
        () async {
          sheet.hold = Completer<PaymentSheetResult>();
          await start();
          controller().track(cardRide(), payment: aPaymentInit());
          await pumpEventQueue();
          expect(tracked()!.paymentPhase, PaymentPhase.presenting);

          // `ride.payment` arrives while the sheet is open; its REST read is slow.
          final slow = Completer<Ride>();
          repo.onRide = (_) => slow.future;
          server().server({'type': 'ride.payment', 'ride_id': 'r1', 'payment_status': 'failed'});
          await pumpEventQueue();

          sheet.hold!.complete(const PaymentSheetDismissed());
          await pumpEventQueue();
          expect(tracked()!.paymentPhase, PaymentPhase.interrupted);

          slow.complete(cardRide(payment: PaymentStatus.failed));
          await pumpEventQueue();

          expect(tracked()!.ride.paymentStatus, PaymentStatus.failed);
          expect(tracked()!.paymentPhase, PaymentPhase.interrupted);
          repo.onRide = null;
          sheet.hold = null;
          await controller().payNow();
          expect(sheet.calls, hasLength(2));
        },
      );

      test('a reload while the sheet is open still finishes the sheet', () async {
        sheet.hold = Completer<PaymentSheetResult>();
        repo.active = [cardRide()];
        await start();
        controller().track(cardRide(), payment: aPaymentInit());
        await pumpEventQueue();

        container.invalidate(activeRideProvider); // e.g. after a reconnect
        await container.read(activeRideProvider.future);
        expect(tracked()!.paymentPhase, PaymentPhase.presenting);

        sheet.hold!.complete(const PaymentSheetDismissed());
        await pumpEventQueue();

        expect(tracked()!.paymentPhase, PaymentPhase.interrupted);
        expect(tracked()!.canRetryPayment, isTrue);
      });

      test('a read that finishes after leaving the summary does not bring the ride back', () async {
        await start();
        controller().track(aRide(status: RideStatus.completed));
        final slow = Completer<Ride>();
        repo.onRide = (_) => slow.future;
        final pending = controller().refresh();

        controller().dismiss();
        slow.complete(aRide(status: RideStatus.completed));
        await pending;

        expect(tracked(), isNull);
      });
    });

    group('account switch ', () {
      test('the next account does not see the previous one\'s ride summary', () async {
        await start();
        controller().track(aRide(status: RideStatus.completed));
        expect(tracked()!.stage, PassengerStage.completed);

        container.read(_subjectProvider.notifier).signIn('passenger-b');
        await container.read(activeRideProvider.future);

        expect(tracked(), isNull);
      });

      test('a reload for the same account keeps the summary', () async {
        await start();
        controller().track(aRide(status: RideStatus.completed));

        container.invalidate(activeRideProvider);
        await container.read(activeRideProvider.future);

        expect(tracked()!.stage, PassengerStage.completed);
      });
    });
  });
}
