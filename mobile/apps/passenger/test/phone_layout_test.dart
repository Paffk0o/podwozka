@Tags(['widget'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_passenger/features/ordering/providers/order_controller.dart';

import 'fakes.dart';
import 'home_harness.dart';

/// Phone screens in dp: a tall modern one and a small one.
const _phones = [(411.0, 914.0), (360.0, 690.0)];

/// Resizes the test view; [keyboard] is the height (dp) of the on-screen keyboard.
void _resize(WidgetTester tester, (double, double) size, {double keyboard = 0}) {
  const ratio = 2.625;
  tester.view
    ..devicePixelRatio = ratio
    ..physicalSize = Size(size.$1 * ratio, size.$2 * ratio)
    ..viewInsets = FakeViewPadding(bottom: keyboard * ratio);
  addTearDown(tester.view.resetViewInsets);
}

void main() {
  group('Passenger on a phone screen: the bottom panel never overflows', () {
    setUpAll(initPodwozkaFormatting);

    for (final phone in _phones) {
      for (final keyboard in [0.0, 300.0]) {
        final where = '${phone.$1.round()}x${phone.$2.round()} dp, keyboard ${keyboard.round()} dp';

        testWidgets('ordering with a quote ($where)', (tester) async {
          final container = await pumpHome(tester, FakePassengerRepository());
          container.read(orderControllerProvider.notifier).setDestination(krakow);
          await tester.pump(const Duration(milliseconds: 300));
          _resize(tester, phone, keyboard: keyboard);
          await tester.pump(const Duration(milliseconds: 300));

          expect(find.text('Zamów przejazd'), findsOneWidget);
          expect(tester.takeException(), isNull);
        });

        testWidgets('ride with a driver ($where)', (tester) async {
          final repo = FakePassengerRepository()
            ..active = [aRide(status: RideStatus.driverArriving, driver: jan)];
          await pumpHome(tester, repo);
          _resize(tester, phone, keyboard: keyboard);
          await tester.pump(const Duration(milliseconds: 300));

          expect(find.text('Anuluj przejazd'), findsOneWidget);
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}
