@Tags(['widget'])
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_passenger/features/ordering/providers/order_controller.dart';
import 'package:podwozka_passenger/features/payment/payment_sheet_service.dart';
import 'package:podwozka_passenger/features/ride_tracking/providers/active_ride_controller.dart';

import 'fakes.dart';
import 'home_harness.dart';
import 'payment_fakes.dart';

void main() {
  group('Payment: screens', () {
    setUpAll(initPodwozkaFormatting);

    group('screens', () {
      Future<(ProviderContainer, FakePassengerRepository, FakePaymentSheetService)> order(
        WidgetTester tester, {
        List<PaymentSheetResult> sheetResults = const [],
      }) async {
        final repo = FakePassengerRepository()
          ..methods = [PaymentMethod.cash, PaymentMethod.card, PaymentMethod.blik]
          ..orderPayment = aPaymentInit()
          ..onOrder = () async => cardRide();
        final sheet = FakePaymentSheetService()..results.addAll(sheetResults);
        final container = await pumpHome(tester, repo, sheet: sheet);
        container.read(orderControllerProvider.notifier).setDestination(krakow);
        await tester.pump(tick);
        await tester.pump(tick);
        return (container, repo, sheet);
      }

      Future<void> orderWithCard(WidgetTester tester) async {
        await tester.ensureVisible(find.widgetWithText(PaymentOption, 'Karta'));
        await tester.pump();
        await tester.tap(find.widgetWithText(PaymentOption, 'Karta'));
        await tester.pump();
        await tester.tap(find.text('Zamów przejazd'));
        await tester.pump(tick);
        await tester.pump(tick);
      }

      testWidgets('card and BLIK are selectable when /config enables them', (tester) async {
        await order(tester);

        PaymentOption chip(String label) =>
            tester.widget<PaymentOption>(find.widgetWithText(PaymentOption, label));
        expect(chip('Karta').enabled, isTrue);
        expect(chip('BLIK').enabled, isTrue);
        expect(chip('Gotówka').selected, isTrue);

        await tester.ensureVisible(find.widgetWithText(PaymentOption, 'BLIK'));
        await tester.pump();
        await tester.tap(find.widgetWithText(PaymentOption, 'BLIK'));
        await tester.pump();
        expect(chip('BLIK').selected, isTrue);
        expect(chip('Gotówka').selected, isFalse);
      });

      testWidgets('card order: sheet, „Potwierdzamy płatność…”, then the search', (tester) async {
        final (container, repo, sheet) = await order(tester);

        await orderWithCard(tester);

        expect(repo.orders, ['q1/card']);
        expect(sheet.calls, ['pi_1_secret_x/pk_test_x']);
        expect(find.text('Potwierdzamy płatność…'), findsOneWidget);
        expect(find.text('Anuluj przejazd'), findsOneWidget);

        repo.rides['r1'] = cardRide(
          status: RideStatus.dispatching,
          payment: PaymentStatus.authorized,
        );
        await container.read(activeRideProvider.notifier).refresh();
        await tester.pump(tick);

        expect(find.text('Szukamy kierowcy…'), findsOneWidget);
        expect(find.textContaining('karta — zablokowano'), findsOneWidget);
      });

      testWidgets('closing the sheet offers a retry or cancelling the ride', (tester) async {
        final (_, repo, sheet) = await order(tester, sheetResults: [const PaymentSheetDismissed()]);
        await orderWithCard(tester);

        expect(find.text('Płatność nie została dokończona.'), findsOneWidget);
        expect(find.text('Spróbuj ponownie'), findsOneWidget);
        expect(find.text('Anuluj przejazd'), findsOneWidget);

        await tester.tap(find.text('Spróbuj ponownie'));
        await tester.pump(tick);
        expect(sheet.calls, hasLength(2));
        expect(find.text('Potwierdzamy płatność…'), findsOneWidget);

        await tester.tap(find.text('Anuluj przejazd'));
        await tester.pump(tick);
        await tester.pump(tick);
        await tester.tap(find.text('Zmiana planów'));
        await tester.pump(tick);
        expect(repo.cancels, [('r1', 'Zmiana planów')]);
      });

      testWidgets('payment failed on the server: message and retry', (tester) async {
        final (container, repo, _) = await order(tester);
        await orderWithCard(tester);

        repo.rides['r1'] = cardRide(payment: PaymentStatus.failed);
        await container.read(activeRideProvider.notifier).refresh();
        await tester.pump(tick);

        expect(find.text('Płatność nie powiodła się.'), findsOneWidget);
        expect(find.text('Spróbuj ponownie'), findsOneWidget);
      });

      testWidgets('a Stripe error from the sheet shows its message', (tester) async {
        await order(
          tester,
          sheetResults: [const PaymentSheetFailed('Płatność nie powiodła się: X')],
        );
        await orderWithCard(tester);

        expect(find.text('Płatność nie powiodła się: X'), findsOneWidget);
      });

      testWidgets('after a restart: explains the payment cannot be resumed, cancel stays', (
        tester,
      ) async {
        final repo = FakePassengerRepository()..active = [cardRide()];
        await pumpHome(tester, repo);

        expect(find.text(paymentResumeLostMessage), findsOneWidget);
        expect(find.text('Potwierdzamy płatność…'), findsNothing);
        expect(find.text('Spróbuj ponownie'), findsNothing);
        expect(find.text('Anuluj przejazd'), findsOneWidget);
      });

      testWidgets('timeout: the passenger is told nothing was charged', (tester) async {
        final repo = FakePassengerRepository();
        final container = await pumpHome(tester, repo);
        container
            .read(activeRideProvider.notifier)
            .track(
              cardRide(
                status: RideStatus.cancelledByPassenger,
                payment: PaymentStatus.cancelled,
                cancelReason: paymentNotConfirmedReason,
              ),
            );
        await tester.pump(tick);

        expect(find.textContaining('nie została potwierdzona w ciągu 15 minut'), findsOneWidget);
      });

      testWidgets('no driver after a BLIK payment: the refund status is shown', (tester) async {
        final container = await pumpHome(tester, FakePassengerRepository());
        container
            .read(activeRideProvider.notifier)
            .track(
              cardRide(
                method: PaymentMethod.blik,
                status: RideStatus.noDriver,
                payment: PaymentStatus.refunded,
              ),
            );
        await tester.pump(tick);

        expect(find.text('Płatność: BLIK — zwrócono'), findsOneWidget);
      });

      testWidgets('summary of a paid card ride', (tester) async {
        final repo = FakePassengerRepository();
        final container = await pumpHome(tester, repo);
        container
            .read(activeRideProvider.notifier)
            .track(cardRide(status: RideStatus.completed, payment: PaymentStatus.paid));
        await tester.pump(tick);

        expect(find.text('Cena: ${formatMoney(6693)}'), findsOneWidget);
        expect(find.textContaining('karta — pobrano'), findsOneWidget);
      });
    });
  });
}
