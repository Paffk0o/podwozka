import 'dart:async';

import 'package:dio/dio.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_core/podwozka_core.dart';

class FakePushMessaging implements PushMessaging {
  FakePushMessaging({this.available = true, this.token = 'fcm-token-1'});

  final bool available;
  String? token;
  PushMessage? initial;
  int initializeCalls = 0;
  int permissionRequests = 0;
  int deletedTokens = 0;
  final refreshes = StreamController<String>.broadcast();
  final foreground = StreamController<PushMessage>.broadcast();
  final opened = StreamController<PushMessage>.broadcast();

  Future<void> close() async {
    await refreshes.close();
    await foreground.close();
    await opened.close();
  }

  @override
  Future<bool> initialize() async {
    initializeCalls++;
    return available;
  }

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    return true;
  }

  @override
  Future<String?> getToken() async => token;

  @override
  Stream<String> get onTokenRefresh => refreshes.stream;

  @override
  Future<void> deleteToken() async {
    deletedTokens++;
  }

  @override
  Stream<PushMessage> get onForegroundMessage => foreground.stream;

  @override
  Stream<PushMessage> get onMessageOpenedApp => opened.stream;

  @override
  Future<PushMessage?> getInitialMessage() async => initial;
}

class FakeDeviceTokenApi implements DeviceTokenApi {
  final calls = <String>[];
  Object? failWith;
  Completer<void>? hangUnregister;

  @override
  Future<void> register(String token) async {
    calls.add('register $token');
    if (failWith case final error?) throw error;
  }

  @override
  Future<void> unregister(String token) async {
    calls.add('unregister $token');
    if (failWith case final error?) throw error;
    if (hangUnregister case final hang?) await hang.future;
  }
}

const offer = PushMessage(
  title: 'Nowe zlecenie',
  body: 'Odbiór: Rynek 1',
  data: {'type': 'offer.new', 'ride_id': 'r1', 'offer_id': 'o1'},
);

void main() {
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

  group('PushNotificationListener', () {
    late List<PushMessage> openedInApp;

    Future<ProviderContainer> pumpListener(WidgetTester tester, {bool signedIn = true}) async {
      openedInApp = [];
      final storage = InMemoryTokenStorage();
      if (signedIn) {
        await storage.write(AuthTokens(accessToken: 'a.b.c', accessTokenExpiry: DateTime(2100)));
      }
      final container = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(AppConfig.passenger()),
          tokenStorageProvider.overrideWithValue(storage),
          oidcClientProvider.overrideWithValue(_NoopOidc()),
          pushMessagingProvider.overrideWithValue(messaging),
          deviceTokenApiProvider.overrideWithValue(api),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            builder: (context, child) =>
                PushNotificationListener(onOpen: openedInApp.add, child: child!),
            home: const Scaffold(body: Text('Ekran główny')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('signed in: registers, shows foreground pushes, opens tapped ones', (tester) async {
      final container = await pumpListener(tester);
      expect(api.calls, ['register fcm-token-1']);

      messaging.foreground.add(offer);
      await tester.pumpAndSettle();
      expect(find.text('Nowe zlecenie — Odbiór: Rynek 1'), findsOneWidget);
      await tester.tap(find.text('Pokaż'));
      expect(openedInApp, [offer]);

      // A data-only message has nothing to show.
      messaging.foreground.add(const PushMessage(data: {'ride_id': 'r1'}));
      await tester.pumpAndSettle();

      messaging.opened.add(offer);
      await tester.pumpAndSettle();
      expect(openedInApp, [offer, offer]);

      // Logout unregisters while the access token is still there.
      await container.read(authControllerProvider.notifier).logout();
      await tester.pumpAndSettle();
      expect(api.calls.last, 'unregister fcm-token-1');
      expect(messaging.deletedTokens, 1);
      expect(container.read(authControllerProvider).value, isNull);
    });

    testWidgets('signed out: no registration', (tester) async {
      await pumpListener(tester, signedIn: false);
      expect(api.calls, isEmpty);
    });
  });
}

class _NoopOidc implements OidcClient {
  @override
  Future<AuthTokens> login() => throw const LoginCancelledException();

  @override
  Future<AuthTokens> refresh(String refreshToken) => throw const SessionExpiredException();

  @override
  Future<void> endSession(String? idToken) async {}
}
