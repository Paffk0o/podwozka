@Tags(['widget'])
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_passenger/app.dart';

/// Only the tapped-notification stream matters here.
class _TappedPush extends DisabledPushMessaging {
  _TappedPush();

  // ignore: close_sinks — closed by the test (addTearDown).
  final opened = StreamController<PushMessage>.broadcast();

  @override
  Future<bool> initialize() async => true;

  @override
  Stream<PushMessage> get onMessageOpenedApp => opened.stream;
}

class _NoopOidc implements OidcClient {
  @override
  Future<AuthTokens> login() => throw const LoginCancelledException();

  @override
  Future<AuthTokens> refresh(String refreshToken) => throw const SessionExpiredException();

  @override
  Future<void> endSession(String? idToken) async {}
}

void main() {
  group('Passenger push: tap navigation', () {
    testWidgets('a tapped push navigates (signed out → stays on login)', (tester) async {
      final push = _TappedPush();
      addTearDown(push.opened.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appConfigProvider.overrideWithValue(AppConfig.passenger()),
            tokenStorageProvider.overrideWithValue(InMemoryTokenStorage()),
            oidcClientProvider.overrideWithValue(_NoopOidc()),
            pushMessagingProvider.overrideWithValue(push),
          ],
          child: const PassengerApp(),
        ),
      );
      await tester.pumpAndSettle();

      push.opened.add(const PushMessage(data: {'type': 'ride.driver_assigned', 'ride_id': 'r1'}));
      await tester.pumpAndSettle();
      // The router guard still applies: without a session the user logs in first.
      expect(find.text('Zaloguj się lub załóż konto'), findsOneWidget);
    });
  });
}
