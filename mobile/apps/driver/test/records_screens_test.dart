@Tags(['widget'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_driver/features/board/board_repository.dart';
import 'package:podwozka_driver/features/board/board_screen.dart';
import 'package:podwozka_driver/features/earnings/earnings_screen.dart';

import 'work_fakes.dart';
import 'records_fakes.dart';

void main() {
  group('Driver records: earnings and board screens', () {
    setUpAll(initPodwozkaFormatting);

    testWidgets(
      'earnings screen shows the net amount, breakdown and the cash commission to settle',
      (tester) async {
        tester.view
          ..physicalSize = const Size(1080, 2400)
          ..devicePixelRatio = 2.625;
        addTearDown(tester.view.reset);
        final records = FakeRecords();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [driverRecordsRepositoryProvider.overrideWithValue(records)],
            child: MaterialApp(
              theme: podwozkaTheme(Brightness.light),
              home: const Scaffold(body: EarningsScreen()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('180,78 zł'), findsOneWidget);
        expect(find.text('3 kursy'), findsOneWidget);
        expect(find.text('− 20,10 zł'), findsOneWidget);
        expect(find.textContaining('Prowizja do rozliczenia z gotówki: 20,10'), findsOneWidget);

        await tester.tap(find.text('7 dni'));
        await tester.pumpAndSettle();
        expect(records.lastRange!.to.difference(records.lastRange!.from).inDays, 6);
      },
    );

    testWidgets('board screen asks for confirmation before claiming a reservation', (tester) async {
      tester.view
        ..physicalSize = const Size(1080, 2400)
        ..devicePixelRatio = 2.625;
      addTearDown(tester.view.reset);
      final records = FakeRecords()
        ..boardRides = [reservation('soon', DateTime.utc(2026, 11, 19, 8))];
      final ws = SocketHarness();
      addTearDown(ws.socket.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            driverRecordsRepositoryProvider.overrideWithValue(records),
            podwozkaSocketProvider.overrideWithValue(ws.socket),
          ],
          child: MaterialApp(
            theme: podwozkaTheme(Brightness.light),
            home: const Scaffold(body: BoardScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Rynek Górny 1, Wieliczka'), findsOneWidget);
      await tester.tap(find.text('Przyjmij'));
      await tester.pumpAndSettle();
      expect(find.text('Przyjąć rezerwację?'), findsOneWidget);
      await tester.tap(find.text('Przyjmuję'));
      await tester.pumpAndSettle();

      expect(records.calls, ['claim:soon']);
      expect(find.text('Twoje rezerwacje'), findsOneWidget);
      expect(find.text('Oddaj'), findsOneWidget);
      expect(find.text('Na giełdzie nie ma teraz rezerwacji.'), findsOneWidget);
    });
  });
}
