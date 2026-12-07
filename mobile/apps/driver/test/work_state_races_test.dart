@Tags(['unit'])
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_driver/features/work/data/location_publisher.dart';
import 'package:podwozka_driver/features/work/data/work_repository.dart';
import 'package:podwozka_driver/features/work/providers/work_controller.dart';

import 'work_fakes.dart';

/// The signed-in account, switched by the test (stands in for the login flow).
class _Subject extends Notifier<String?> {
  @override
  String? build() => 'driver-a';

  void signIn(String? subject) => state = subject;
}

final _subjectProvider = NotifierProvider<_Subject, String?>(_Subject.new);

void main() {
  group('Driver work: stale answers and account switch', () {
    late FakeWorkRepository repo;
    late SocketHarness ws;
    late ProviderContainer container;

    WorkState state() => container.read(workProvider).requireValue;
    WorkController controller() => container.read(workProvider.notifier);

    Future<void> start() async {
      container.listen(workProvider, (_, _) {});
      await container.read(workProvider.future);
    }

    setUp(() async {
      repo = FakeWorkRepository();
      ws = SocketHarness()..socket.start();
      await ws.connect();
      container = ProviderContainer(
        overrides: [
          workRepositoryProvider.overrideWithValue(repo),
          locationServiceProvider.overrideWithValue(FakeLocation()),
          notificationPermissionProvider.overrideWithValue(FakeNotificationPermission()),
          podwozkaSocketProvider.overrideWithValue(ws.socket),
          sessionSubjectProvider.overrideWith((ref) => ref.watch(_subjectProvider)),
        ],
      );
    });

    tearDown(() async {
      container.dispose();
      await ws.socket.dispose();
    });

    test('an older REST answer does not overwrite a newer one ', () async {
      repo
        ..online = true
        ..offer = anOffer();
      await start();
      final stale = repo.snapshot(); // still with the offer
      final answers = <Completer<DriverCurrentState>>[];
      repo.onCurrent = () {
        final answer = Completer<DriverCurrentState>();
        answers.add(answer);
        return answer.future;
      };

      final first = controller().refresh();
      final second = controller().refresh();
      repo
        ..offer = null
        ..active = aRide();
      answers[1].complete(repo.snapshot()); // accepted: the ride is active
      await second;
      answers[0].complete(stale);
      await first;

      expect(state().offer, isNull);
      expect(state().ride!.status, RideStatus.accepted);
      expect(state().finishedRide, isNull);
    });

    test('the next account does not see the previous one\'s finished ride ', () async {
      repo
        ..online = true
        ..active = aRide(status: RideStatus.inProgress);
      await start();
      await controller().advance(); // complete → kept on screen for cash and rating
      expect(state().finishedRide, isNotNull);

      repo
        ..online = false
        ..active = null;
      container.read(_subjectProvider.notifier).signIn('driver-b');
      await container.read(workProvider.future);

      expect(state().finishedRide, isNull);
      expect(state().ride, isNull);
    });

    test('a reload for the same account keeps the finished ride', () async {
      repo
        ..online = true
        ..active = aRide(status: RideStatus.inProgress);
      await start();
      await controller().advance();

      container.invalidate(workProvider);
      await container.read(workProvider.future);

      expect(state().finishedRide, isNotNull);
    });
  });
}
