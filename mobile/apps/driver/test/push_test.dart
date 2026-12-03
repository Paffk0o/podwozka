import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_driver/app.dart';
import 'package:podwozka_driver/push_navigation.dart';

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
  test('a new offer opens „Praca”, a reservation reminder „Giełda”', () {
    const offer = PushMessage(data: {'type': 'offer.new', 'offer_id': 'o1', 'ride_id': 'r1'});
    const reminder = PushMessage(data: {'ride_id': 'r2'});
    expect(driverPushTab(offer), WorkTabs.work);
    expect(driverPushTab(reminder), WorkTabs.board);
    expect(driverPushTab(const PushMessage()), WorkTabs.work);
  });

  testWidgets('a tapped push selects the tab and goes home', (tester) async {
    final push = _TappedPush();
    addTearDown(push.opened.close);
    final container = ProviderContainer(
      overrides: [
        appConfigProvider.overrideWithValue(AppConfig.driver()),
        tokenStorageProvider.overrideWithValue(InMemoryTokenStorage()),
        oidcClientProvider.overrideWithValue(_NoopOidc()),
        pushMessagingProvider.overrideWithValue(push),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const DriverApp()),
    );
    await tester.pumpAndSettle();
    container.read(workTabProvider.notifier).select(WorkTabs.history);

    push.opened.add(const PushMessage(data: {'ride_id': 'r2'}));
    await tester.pumpAndSettle();
    expect(container.read(workTabProvider), WorkTabs.board);

    push.opened.add(const PushMessage(data: {'type': 'offer.new', 'ride_id': 'r1'}));
    await tester.pumpAndSettle();
    expect(container.read(workTabProvider), WorkTabs.work);
    // Signed out: the router guard keeps the login screen.
    expect(find.text('Zaloguj się lub załóż konto'), findsOneWidget);
  });
}
