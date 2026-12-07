@Tags(['unit'])
library;

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'push_fakes.dart';

void main() {
  group('Push notifications: token registration', () {
    late FakePushMessaging messaging;
    late FakeDeviceTokenApi api;
    late PushService service;

    setUp(() {
      messaging = FakePushMessaging();
      addTearDown(messaging.close);
      api = FakeDeviceTokenApi();
      service = PushService(
        messaging: messaging,
        api: () => api,
        unregisterTimeout: const Duration(milliseconds: 50),
      );
    });

    test('start: asks for permission and registers the token and every refreshed one', () async {
      await service.start();
      await service.start(); // already running: nothing twice
      expect(messaging.initializeCalls, 1);
      expect(messaging.permissionRequests, 1);
      expect(api.calls, ['register fcm-token-1']);

      messaging.refreshes.add('fcm-token-2');
      await pumpEventQueue();
      expect(api.calls, ['register fcm-token-1', 'register fcm-token-2']);

      // Logout: the latest token is removed in the API and in FCM; refreshes are ignored then.
      await service.stop();
      await service.stop();
      messaging.refreshes.add('fcm-token-3');
      await pumpEventQueue();
      expect(api.calls.last, 'unregister fcm-token-2');
      expect(api.calls, hasLength(3));
      expect(messaging.deletedTokens, 1);

      // The next login registers again.
      await service.start();
      expect(api.calls.last, 'register fcm-token-1');
      service.dispose();
    });

    test('without Firebase (no google-services.json) nothing is registered', () async {
      service = PushService(messaging: const DisabledPushMessaging(), api: () => api);
      await service.start();
      await service.stop();
      expect(api.calls, isEmpty);
      expect(await service.foregroundMessages().toList(), isEmpty);
      expect(await service.openedMessages().toList(), isEmpty);
      expect(await const DisabledPushMessaging().requestPermission(), isFalse);
      expect(await const DisabledPushMessaging().getToken(), isNull);
      await const DisabledPushMessaging().deleteToken();
    });

    test('no token yet (e.g. no Play services): nothing to register or unregister', () async {
      messaging.token = null;
      await service.start();
      await service.stop();
      expect(api.calls, isEmpty);
      expect(messaging.deletedTokens, 1);
    });

    test('API errors never break login or logout', () async {
      api.failWith = Exception('offline');
      await service.start();
      await service.stop();
      expect(api.calls, ['register fcm-token-1', 'unregister fcm-token-1']);
      expect(messaging.deletedTokens, 1);
    });

    test('a hanging unregister call does not block logout', () async {
      api.hangUnregister = Completer<void>();
      await service.start();
      await service.stop(); // returns after unregisterTimeout
      expect(api.calls.last, 'unregister fcm-token-1');
      expect(messaging.deletedTokens, 1);
    });

    test('a refused notification permission is exposed, token is still registered', () async {
      messaging.permissionGranted = false;
      expect(service.notificationsAllowed.value, isNull);
      await service.start();
      expect(service.notificationsAllowed.value, isFalse);
      expect(api.calls, ['register fcm-token-1']);
      await service.stop();
      expect(service.notificationsAllowed.value, isNull);
    });

    test('stop() without a start (session expired while the app was closed) drops the FCM token '
        'once, so the old account gets no pushes', () async {
      await service.stop();
      await service.stop();
      expect(messaging.deletedTokens, 1);
      expect(api.calls, isEmpty); // no token in memory, nothing to unregister over the API

      // The next login (another user) gets a fresh token and registers it.
      messaging.token = 'fcm-token-new';
      await service.start();
      expect(api.calls, ['register fcm-token-new']);
    });

    test(
      'session expiry while running: the API call fails, the FCM token is still deleted',
      () async {
        await service.start();
        api.failWith = const SessionExpiredException();
        await service.stop();
        expect(messaging.deletedTokens, 1);
      },
    );

    group('PendingPushOpen', () {
      final tokens = AuthTokens(accessToken: 'a', accessTokenExpiry: DateTime(2100));
      const loading = AsyncLoading<AuthTokens?>();

      test('signed in: opens at once', () {
        final opened = <PushMessage>[];
        PendingPushOpen().onMessage(offer, AsyncData(tokens), opened.add);
        expect(opened, [offer]);
      });

      test('cold start: the target is kept until the session is restored', () {
        final opened = <PushMessage>[];
        final gate = PendingPushOpen();
        gate.onMessage(offer, loading, opened.add);
        expect(opened, isEmpty);
        gate.onAuth(loading, opened.add); // still restoring
        expect(opened, isEmpty);
        gate.onAuth(AsyncData(tokens), opened.add);
        expect(opened, [offer]);
        gate.onAuth(AsyncData(tokens), opened.add); // only once
        expect(opened, hasLength(1));
      });

      test('session restored as signed out: the remembered target is dropped', () {
        final opened = <PushMessage>[];
        final gate = PendingPushOpen();
        gate.onMessage(offer, loading, opened.add);
        gate.onAuth(const AsyncData<AuthTokens?>(null), opened.add);
        gate.onAuth(AsyncData(tokens), opened.add);
        expect(opened, isEmpty);
        expect(gate.pending, isNull);
      });
    });

    test('opened notifications: the one that launched the app first, then taps', () async {
      messaging.initial = offer;
      final received = <PushMessage>[];
      final subscription = service.openedMessages().listen(received.add);
      await pumpEventQueue();
      const later = PushMessage(data: {'ride_id': 'r2'});
      messaging.opened.add(later);
      await pumpEventQueue();
      expect(received, [offer, later]);
      expect(received.first.type, 'offer.new');
      expect(received.first.rideId, 'r1');
      expect(received.last.type, isNull);
      await subscription.cancel();
    });

    test('FCM message → PushMessage (data values as strings)', () {
      final message = pushMessageFromRemote(
        const RemoteMessage(
          notification: RemoteNotification(title: 'Kierowca na miejscu', body: 'Kierowca czeka'),
          data: {'type': 'ride.status', 'ride_id': 'r1', 'n': 3},
        ),
      );
      expect(message.title, 'Kierowca na miejscu');
      expect(message.body, 'Kierowca czeka');
      expect(message.data, {'type': 'ride.status', 'ride_id': 'r1', 'n': '3'});
      expect(pushMessageFromRemote(const RemoteMessage()).title, isNull);
    });

    test('device token app comes from the OIDC client id', () {
      expect(AppConfig.passenger().deviceTokenApp, 'passenger');
      expect(AppConfig.driver().deviceTokenApp, 'driver');
    });

    test('the API adapter calls PUT and DELETE /me/device-tokens', () async {
      final requests = <String>[];
      final dio = Dio(BaseOptions(baseUrl: 'http://api.test'))
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requests.add('${options.method} ${options.path} ${options.data ?? ''}'.trim());
              handler.resolve(Response(requestOptions: options, statusCode: 204));
            },
          ),
        );
      final container = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(AppConfig.driver()),
          dioProvider.overrideWithValue(dio),
        ],
      );
      addTearDown(container.dispose);
      final tokens = container.read(deviceTokenApiProvider);
      await tokens.register('fcm-token-1');
      await tokens.unregister('fcm-token-1');
      expect(requests, [
        'PUT /me/device-tokens {"token":"fcm-token-1","platform":"android","app":"driver"}',
        'DELETE /me/device-tokens/fcm-token-1',
      ]);
    });
  });
}
