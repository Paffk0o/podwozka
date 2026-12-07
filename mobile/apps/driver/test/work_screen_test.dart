@Tags(['widget'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_driver/features/work/data/location_publisher.dart';
import 'package:podwozka_driver/features/work/data/work_repository.dart';
import 'package:podwozka_driver/features/work/ui/work_screen.dart';

import 'work_fakes.dart';

void main() {
  group('Driver work: screen', () {
    group('screen', () {
      Future<FakeWorkRepository> pump(WidgetTester tester, FakeWorkRepository repo) async {
        tester.view
          ..physicalSize = const Size(1080, 2400)
          ..devicePixelRatio = 2.625;
        addTearDown(tester.view.reset);
        final ws = SocketHarness(); // not started — no network in widget tests
        addTearDown(ws.socket.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              workRepositoryProvider.overrideWithValue(repo),
              locationServiceProvider.overrideWithValue(FakeLocation()),
              notificationPermissionProvider.overrideWithValue(FakeNotificationPermission()),
              podwozkaSocketProvider.overrideWithValue(ws.socket),
              mapTilesProvider.overrideWithValue(
                const MapTilesConfig(urlTemplate: 'about:blank', userAgentPackageName: 'test'),
              ),
            ],
            child: MaterialApp(
              theme: podwozkaTheme(Brightness.light),
              home: const Scaffold(body: WorkPanelScreen()),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
        return repo;
      }

      for (final (width, height, keyboard) in [
        (411.0, 914.0, 0.0),
        (360.0, 690.0, 0.0),
        (411.0, 914.0, 300.0),
        (360.0, 690.0, 300.0),
      ]) {
        testWidgets(
          'offer panel does not overflow on a ${width.round()}x${height.round()} dp phone '
          '(keyboard ${keyboard.round()} dp)',
          (tester) async {
            await pump(
              tester,
              FakeWorkRepository()
                ..online = true
                ..offer = anOffer(),
            );
            tester.view
              ..physicalSize = Size(width * 2.625, height * 2.625)
              ..viewInsets = FakeViewPadding(bottom: keyboard * 2.625);
            addTearDown(tester.view.resetViewInsets);
            await tester.pump(const Duration(milliseconds: 300));

            expect(find.text('Przyjmij'), findsOneWidget);
            expect(tester.takeException(), isNull);
          },
        );
      }

      testWidgets('offer: countdown, route, price, accept / decline', (tester) async {
        final repo = await pump(
          tester,
          FakeWorkRepository()
            ..online = true
            ..offer = anOffer(),
        );

        expect(find.text('Nowe zlecenie'), findsOneWidget);
        expect(find.text('80,35 zł'), findsOneWidget);
        expect(find.textContaining('979 m od Ciebie'), findsOneWidget);
        expect(find.text('Uwagi: Czekam przy fontannie'), findsOneWidget);
        // Real clock: under load (CI, emulators) a second may pass before the first frame.
        expect(find.byWidgetPredicate((w) => w is Text && ['19', '20'].contains(w.data)), findsOne);

        await tester.tap(find.text('Przyjmij'));
        await tester.pump(const Duration(milliseconds: 300));

        expect(repo.calls, ['accept:o1']);
        expect(find.text('Jadę po pasażera'), findsOneWidget);
        expect(find.text('Nawiguj'), findsOneWidget);
        expect(find.byTooltip('Zadzwoń do pasażera'), findsOneWidget);
      });

      testWidgets('active card ride: paid-in-app note, no cash step', (tester) async {
        await pump(
          tester,
          FakeWorkRepository()
            ..online = true
            ..active = aRide(
              status: RideStatus.inProgress,
              method: PaymentMethod.card,
              payment: PaymentStatus.authorized,
            ),
        );

        expect(find.text('Płatność kartą — opłacone w aplikacji'), findsOneWidget);
        expect(find.text('Zakończ kurs'), findsOneWidget);
      });

      testWidgets('cash ride: no paid-in-app note', (tester) async {
        await pump(
          tester,
          FakeWorkRepository()
            ..online = true
            ..active = aRide(status: RideStatus.inProgress),
        );

        expect(find.textContaining('opłacone w aplikacji'), findsNothing);
      });

      testWidgets('offline driver sees the switch and an explanation before going online', (
        tester,
      ) async {
        await pump(tester, FakeWorkRepository());

        expect(find.text('Jesteś offline'), findsOneWidget);
        await tester.tap(find.byType(Switch));
        await tester.pumpAndSettle();

        expect(find.text('Przejść w tryb online?'), findsOneWidget);
        expect(find.textContaining('powiadomienie „Jesteś online”'), findsOneWidget);
      });
    });
  });
}
