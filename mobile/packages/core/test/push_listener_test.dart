@Tags(['widget'])
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'push_fakes.dart';

void main() {
  group('Push notifications: in-app listener', () {
    late FakePushMessaging messaging;
    late FakeDeviceTokenApi api;

    setUp(() {
      messaging = FakePushMessaging();
      addTearDown(messaging.close);
      api = FakeDeviceTokenApi();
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

      testWidgets('signed in: registers, shows foreground pushes, opens tapped ones', (
        tester,
      ) async {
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

      testWidgets('refused permission: the app says what the user will miss', (tester) async {
        messaging.permissionGranted = false;
        await pumpListener(tester);
        expect(find.textContaining('Powiadomienia są wyłączone'), findsOneWidget);
      });

      testWidgets('cold start from a push: opens after the session is restored', (tester) async {
        final storage = _SlowStorage();
        messaging.initial = offer;
        openedInApp = [];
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
        expect(openedInApp, isEmpty); // the session is still being restored
        expect(messaging.deletedTokens, 0); // ...and the token is not dropped meanwhile

        storage.release(AuthTokens(accessToken: 'a.b.c', accessTokenExpiry: DateTime(2100)));
        await tester.pumpAndSettle();
        expect(openedInApp, [offer]);
      });

      testWidgets('logout: the beforeLogout hook runs first and its failure does not block', (
        tester,
      ) async {
        final order = <String>[];
        final storage = InMemoryTokenStorage();
        await storage.write(AuthTokens(accessToken: 'a.b.c', accessTokenExpiry: DateTime(2100)));
        final container = ProviderContainer(
          overrides: [
            appConfigProvider.overrideWithValue(AppConfig.passenger()),
            tokenStorageProvider.overrideWithValue(storage),
            oidcClientProvider.overrideWithValue(_NoopOidc()),
            pushMessagingProvider.overrideWithValue(messaging),
            deviceTokenApiProvider.overrideWithValue(api),
            beforeLogoutProvider.overrideWithValue(() async {
              order.add('hook');
              throw Exception('offline');
            }),
          ],
        );
        addTearDown(container.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              builder: (context, child) => PushNotificationListener(onOpen: (_) {}, child: child!),
              home: const Scaffold(body: Text('x')),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await container.read(authControllerProvider.notifier).logout();
        await tester.pumpAndSettle();
        expect(order, ['hook']);
        expect(container.read(authControllerProvider).value, isNull);
        expect(api.calls.last, 'unregister fcm-token-1');
      });

      testWidgets('signed out: no registration', (tester) async {
        await pumpListener(tester, signedIn: false);
        expect(api.calls, isEmpty);
      });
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

/// Token storage whose first read waits — the session is "being restored" meanwhile.
class _SlowStorage extends InMemoryTokenStorage {
  final _gate = Completer<AuthTokens?>();

  void release(AuthTokens? tokens) => _gate.complete(tokens);

  @override
  Future<AuthTokens?> read() => _gate.future;
}
