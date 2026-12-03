import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:podwozka_api/podwozka_api.dart';

import '../api/me.dart';
import '../providers.dart';
import 'push_messaging.dart';

/// Device-token endpoints of the API (`PUT /me/device-tokens`, `DELETE /me/device-tokens/{t}`).
abstract interface class DeviceTokenApi {
  Future<void> register(String token);
  Future<void> unregister(String token);
}

class MeDeviceTokenApi implements DeviceTokenApi {
  MeDeviceTokenApi(this._api, {required this.app, required this.platform});

  final MeApi _api;

  /// `passenger` / `driver`.
  final String app;
  final DevicePlatform platform;

  @override
  Future<void> register(String token) => _api.registerDeviceToken(
    deviceTokenIn: DeviceTokenIn(token: token, platform: platform, app: app),
  );

  @override
  Future<void> unregister(String token) => _api.unregisterDeviceToken(token: token);
}

/// Keeps this device's FCM token registered for the signed-in user.
///
/// [start] after login: initialise FCM, ask for the notification permission, register the
/// token (and every refreshed one). [stop] before logout: unregister the token in the API and
/// delete it in FCM, so no push for the previous user reaches the device.
/// Without Firebase (no `google-services.json`) everything is a no-op and the app works as before.
class PushService {
  PushService({
    required PushMessaging messaging,
    required DeviceTokenApi Function() api,
    Duration unregisterTimeout = const Duration(seconds: 5),
  }) : _messaging = messaging,
       _api = api,
       _unregisterTimeout = unregisterTimeout;

  final PushMessaging _messaging;
  final DeviceTokenApi Function() _api;
  final Duration _unregisterTimeout;

  Future<bool>? _ready;
  bool _started = false;
  String? _token;
  StreamSubscription<String>? _refreshes;

  /// Whether FCM is usable (initialised once, on first use).
  Future<bool> get available => _ready ??= _messaging.initialize();

  Future<void> start() async {
    if (_started) return;
    _started = true;
    if (!await available) return;
    try {
      await _messaging.requestPermission();
      if (!_started) return; // logged out meanwhile
      _refreshes ??= _messaging.onTokenRefresh.listen(_register);
      final token = await _messaging.getToken();
      if (token != null && _started) await _register(token);
    } on Object catch (error) {
      // No Google Play services, no network… The app keeps working without push.
      debugPrint('Push registration failed: $error');
    }
  }

  Future<void> _register(String token) async {
    _token = token;
    try {
      await _api().register(token);
    } on Object catch (error) {
      debugPrint('Could not register the push token: $error');
    }
  }

  /// Best effort and bounded in time: logging out must work offline as well.
  Future<void> stop() async {
    if (!_started) return;
    _started = false;
    // Not awaited: the listener is gone at once, and the cancel future of a plugin's broadcast
    // stream completes in the root zone (it would never complete in a fake-async widget test).
    unawaited(_refreshes?.cancel());
    _refreshes = null;
    final token = _token;
    _token = null;
    if (token != null) {
      try {
        await _api().unregister(token).timeout(_unregisterTimeout);
      } on Object catch (error) {
        debugPrint('Could not unregister the push token: $error');
      }
    }
    if (!await available) return;
    try {
      await _messaging.deleteToken().timeout(_unregisterTimeout);
    } on Object catch (error) {
      debugPrint('Could not delete the push token: $error');
    }
  }

  /// Messages that arrive while the app is open.
  Stream<PushMessage> foregroundMessages() async* {
    if (!await available) return;
    yield* _messaging.onForegroundMessage;
  }

  /// Tapped notifications: the one that launched the app first, then later ones.
  Stream<PushMessage> openedMessages() async* {
    if (!await available) return;
    final initial = await _messaging.getInitialMessage();
    if (initial != null) yield initial;
    yield* _messaging.onMessageOpenedApp;
  }

  void dispose() {
    unawaited(_refreshes?.cancel());
    _refreshes = null;
  }
}

/// Apps override it in `main()` with [FirebasePushMessaging]; tests use a fake.
final pushMessagingProvider = Provider<PushMessaging>((ref) => const DisabledPushMessaging());

final deviceTokenApiProvider = Provider<DeviceTokenApi>((ref) {
  final config = ref.watch(appConfigProvider);
  return MeDeviceTokenApi(
    ref.watch(podwozkaApiProvider).getMeApi(),
    app: config.deviceTokenApp,
    platform: defaultTargetPlatform == TargetPlatform.iOS
        ? DevicePlatform.ios
        : DevicePlatform.android,
  );
});

final pushServiceProvider = Provider<PushService>((ref) {
  final service = PushService(
    messaging: ref.watch(pushMessagingProvider),
    api: () => ref.read(deviceTokenApiProvider),
  );
  ref.onDispose(service.dispose);
  return service;
});

/// Registers the device for push while a user is signed in; after the session ends (logout
/// or expiry) the token is dropped. Watched by [PushNotificationListener].
final pushRegistrationProvider = Provider<void>((ref) {
  final signedIn = ref.watch(authControllerProvider.select((auth) => auth.value != null));
  final service = ref.watch(pushServiceProvider);
  unawaited(signedIn ? service.start() : service.stop());
});

final pushForegroundMessagesProvider = StreamProvider<PushMessage>(
  (ref) => ref.watch(pushServiceProvider).foregroundMessages(),
);

final pushOpenedMessagesProvider = StreamProvider<PushMessage>(
  (ref) => ref.watch(pushServiceProvider).openedMessages(),
);

/// Put it in `MaterialApp.router(builder: …)`: keeps the push registration alive, shows
/// notifications that arrive while the app is open as a SnackBar („Pokaż” = [onOpen]) and
/// calls [onOpen] for tapped notifications.
class PushNotificationListener extends ConsumerWidget {
  const PushNotificationListener({super.key, required this.onOpen, required this.child});

  /// Navigate to what the notification is about (ride, offer…).
  final void Function(PushMessage message) onOpen;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(pushRegistrationProvider);
    ref.listen(pushOpenedMessagesProvider, (_, next) {
      if (next case AsyncData(:final value)) onOpen(value);
    });
    ref.listen(pushForegroundMessagesProvider, (_, next) {
      if (next case AsyncData(:final value)) _show(context, value);
    });
    return child;
  }

  void _show(BuildContext context, PushMessage message) {
    final text = [message.title, message.body].whereType<String>().join(' — ');
    if (text.isEmpty) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(text),
        action: SnackBarAction(label: 'Pokaż', onPressed: () => onOpen(message)),
      ),
    );
  }
}
