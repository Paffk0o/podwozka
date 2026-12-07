import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_driver/features/board/board_repository.dart';

import 'work_fakes.dart';

Ride reservation(String id, DateTime at, {RideStatus status = RideStatus.scheduled}) =>
    aRide(id: id, status: status).copyWith(scheduledAt: at);

class FakeRecords implements DriverRecordsRepository {
  List<Ride> boardRides = [];
  List<Ride> mine = [];
  int boardLoads = 0;
  final calls = <String>[];
  Object? claimError;
  ({DateTime from, DateTime to})? lastRange;

  @override
  Future<List<Ride>> board() async {
    boardLoads++;
    return boardRides;
  }

  @override
  Future<Ride> claim(String rideId) async {
    final error = claimError;
    if (error != null) throw error;
    calls.add('claim:$rideId');
    final ride = boardRides.firstWhere((r) => r.id == rideId);
    boardRides = boardRides.where((r) => r.id != rideId).toList();
    final claimed = ride.copyWith(status: RideStatus.accepted);
    mine = [...mine, claimed];
    return claimed;
  }

  @override
  Future<Ride> giveBack(String rideId, {required String reason}) async {
    calls.add('giveBack:$rideId');
    final ride = mine.firstWhere((r) => r.id == rideId);
    mine = mine.where((r) => r.id != rideId).toList();
    boardRides = [...boardRides, ride.copyWith(status: RideStatus.scheduled)];
    return ride;
  }

  @override
  Future<EarningsSummary> earnings({required DateTime from, required DateTime to}) async {
    lastRange = (from: from, to: to);
    return EarningsSummary(
      dateFrom: from,
      dateTo: to,
      ridesCount: 3,
      gross: 20088,
      commission: 2010,
      net: 18078,
      cashCollected: 20088,
      commissionDueFromCash: 2010,
      items: [
        EarningEntry(
          rideId: 'r1',
          completedAt: DateTime.utc(2026, 11, 18, 9),
          paymentMethod: PaymentMethod.cash,
          gross: 6696,
          commission: 670,
          net: 6026,
        ),
      ],
    );
  }

  @override
  Future<RidePage> rides({required bool active, int offset = 0, int limit = 20}) async => RidePage(
    items: active ? mine : const [],
    total: active ? mine.length : 0,
    limit: limit,
    offset: offset,
  );
}
