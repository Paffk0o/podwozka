@Tags(['unit'])
library;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_driver/features/board/board_repository.dart';
import 'package:podwozka_driver/features/board/board_screen.dart';
import 'package:podwozka_driver/features/earnings/earnings_screen.dart';

import 'work_fakes.dart';
import 'records_fakes.dart';

void main() {
  group('Driver records: earnings periods and reservation board', () {
    setUpAll(initPodwozkaFormatting);

    group('earnings periods', () {
      final now = DateTime(2026, 11, 18, 21, 30);

      test('inclusive calendar days', () {
        expect(periodRange(EarningsPeriod.today, now), (
          from: DateTime(2026, 11, 18),
          to: DateTime(2026, 11, 18),
        ));
        expect(periodRange(EarningsPeriod.week, now).from, DateTime(2026, 11, 12));
        expect(periodRange(EarningsPeriod.month, now).from, DateTime(2026, 11));
      });

      test('picks the Polish plural of "kurs" (1 kurs, 2 kursy, 5 kursów, 22 kursy)', () {
        expect([1, 2, 4, 5, 11, 12, 14, 21, 22, 25, 112, 122].map(ridesWord), [
          'kurs',
          'kursy',
          'kursy',
          'kursów',
          'kursów',
          'kursów',
          'kursów',
          'kursów',
          'kursy',
          'kursów',
          'kursów',
          'kursy',
        ]);
      });
    });

    group('board', () {
      late FakeRecords records;
      late SocketHarness ws;
      late ProviderContainer container;

      setUp(() async {
        records = FakeRecords()
          ..boardRides = [
            reservation('late', DateTime.utc(2026, 11, 20, 10)),
            reservation('soon', DateTime.utc(2026, 11, 19, 8)),
          ];
        ws = SocketHarness()..socket.start();
        await ws.connect();
        container = ProviderContainer(
          overrides: [
            driverRecordsRepositoryProvider.overrideWithValue(records),
            podwozkaSocketProvider.overrideWithValue(ws.socket),
          ],
        );
        container
          ..listen(boardProvider, (_, _) {})
          ..listen(myReservationsProvider, (_, _) {});
      });

      tearDown(() async {
        container.dispose();
        await ws.socket.dispose();
      });

      test('soonest reservation first', () async {
        final board = await container.read(boardProvider.future);
        expect(board.map((r) => r.id), ['soon', 'late']);
      });

      test('reloads when another driver changes the board (board.updated)', () async {
        await container.read(boardProvider.future);
        final loads = records.boardLoads;

        records.boardRides = [reservation('late', DateTime.utc(2026, 11, 20, 10))];
        ws.server.server({'type': 'board.updated', 'region_id': 'reg'});
        await pumpQueue();
        final board = await container.read(boardProvider.future);

        expect(records.boardLoads, greaterThan(loads));
        expect(board.map((r) => r.id), ['late']);
      });

      test('claiming moves the reservation from the board to „Twoje rezerwacje”', () async {
        await container.read(boardProvider.future);

        await container.read(boardProvider.notifier).claim('soon');

        expect(records.calls, ['claim:soon']);
        expect((await container.read(boardProvider.future)).map((r) => r.id), ['late']);
        expect((await container.read(myReservationsProvider.future)).map((r) => r.id), ['soon']);
      });

      test('a reservation taken by someone else shows the backend message', () async {
        records.claimError = DioException(
          requestOptions: RequestOptions(),
          type: DioExceptionType.badResponse,
          response: Response(
            requestOptions: RequestOptions(),
            statusCode: 409,
            data: {'detail': 'Rezerwację wziął już inny kierowca'},
          ),
        );
        await container.read(boardProvider.future);

        await expectLater(
          container.read(boardProvider.notifier).claim('soon'),
          throwsA(
            predicate<Object>((e) => apiErrorMessage(e) == 'Rezerwację wziął już inny kierowca'),
          ),
        );
      });
    });
  });
}
