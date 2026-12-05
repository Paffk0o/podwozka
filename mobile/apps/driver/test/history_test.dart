import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_driver/features/board/board_repository.dart';
import 'package:podwozka_driver/features/board/board_screen.dart';
import 'package:podwozka_driver/features/earnings/earnings_screen.dart';
import 'package:podwozka_driver/features/history/history_screen.dart';

import 'records_test.dart' show FakeRecords, reservation;
import 'work_fakes.dart';

/// [FakeRecords] with a finished-rides list and switchable failures.
class HistoryRecords extends FakeRecords {
  List<Ride> finished = [];
  bool failing = false;
  int loads = 0;

  @override
  Future<RidePage> rides({required bool active, int offset = 0, int limit = 20}) async {
    if (active) return super.rides(active: true, offset: offset, limit: limit);
    loads++;
    if (failing) {
      throw DioException(requestOptions: RequestOptions(), type: DioExceptionType.connectionError);
    }
    return RidePage(items: finished, total: finished.length, limit: limit, offset: offset);
  }

  @override
  Future<EarningsSummary> earnings({required DateTime from, required DateTime to}) async {
    if (failing) {
      throw DioException(requestOptions: RequestOptions(), type: DioExceptionType.connectionError);
    }
    return super.earnings(from: from, to: to);
  }
}

Future<void> _pump(WidgetTester tester, HistoryRecords records, Widget screen) async {
  tester.view
    ..physicalSize = const Size(1080, 2400)
    ..devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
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
        home: Scaffold(body: screen),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(initPodwozkaFormatting);

  testWidgets('history: rides as cards with a status chip, meta and price', (tester) async {
    final records = HistoryRecords()
      ..finished = [
        aRide(id: 'done', status: RideStatus.completed),
        aRide(id: 'cancelled', status: RideStatus.cancelledByPassenger),
      ];
    await _pump(tester, records, const DriverHistoryScreen());

    expect(find.byType(RideCard), findsNWidgets(2));
    expect(find.text('Zakończony'), findsOneWidget);
    expect(find.text('Anulowany przez pasażera'), findsOneWidget);
    expect(find.textContaining('gotówka · '), findsNWidgets(2));
    expect(find.text('Rynek Górny 1, Wieliczka'), findsNWidgets(2));
  });

  testWidgets('history: empty list explains itself', (tester) async {
    await _pump(tester, HistoryRecords(), const DriverHistoryScreen());

    expect(find.text('Nie masz jeszcze kursów.'), findsOneWidget);
    expect(find.byType(RideCard), findsNothing);
  });

  testWidgets('history: a load error offers a retry that reloads', (tester) async {
    final records = HistoryRecords()..failing = true;
    await _pump(tester, records, const DriverHistoryScreen());

    expect(find.text('Spróbuj ponownie'), findsOneWidget);
    final before = records.loads;
    records
      ..failing = false
      ..finished = [aRide(id: 'done', status: RideStatus.completed)];
    await tester.tap(find.text('Spróbuj ponownie'));
    await tester.pumpAndSettle();

    expect(records.loads, greaterThan(before));
    expect(find.byType(RideCard), findsOneWidget);
  });

  testWidgets('earnings: an API error is shown as a state view, no breakdown', (tester) async {
    final records = HistoryRecords()..failing = true;
    await _pump(tester, records, const EarningsScreen());

    expect(find.text('Na rękę'), findsNothing);
    expect(find.byIcon(Icons.error), findsOneWidget);
    expect(find.text('Dziś'), findsOneWidget);
  });

  testWidgets('board: my reservation can be given back after confirmation', (tester) async {
    final records = HistoryRecords()
      ..mine = [reservation('mine', DateTime.utc(2026, 11, 19, 8), status: RideStatus.accepted)];
    await _pump(tester, records, const BoardScreen());

    expect(find.text('Twoje rezerwacje'), findsOneWidget);
    expect(find.text('Na giełdzie nie ma teraz rezerwacji.'), findsOneWidget);
    await tester.tap(find.text('Oddaj'));
    await tester.pumpAndSettle();
    expect(find.text('Oddać rezerwację?'), findsOneWidget);
    await tester.tap(find.text('Oddaj').last);
    await tester.pumpAndSettle();

    expect(records.calls, ['giveBack:mine']);
  });
}
