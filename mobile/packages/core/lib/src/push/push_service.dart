import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:podwozka_api/podwozka_api.dart';

import '../api/me.dart';
import '../auth/auth_tokens.dart';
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
  bool _fcmTokenDropped = false;

  /// Result of the last notification-permission request: null = not asked yet (or push is
  /// unavailable), false = refused — the apps tell the user what they will miss.
  final ValueNotifier<bool?> notificationsAllowed = ValueNotifier(null);
  String? _token;
  StreamSubscription<String>? _refreshes;

  /// Whether FCM is usable (initialised once, on first use).
  Future<bool> get available => _ready ??= _messaging.initialize();

  Future<void> start() async {
    if (_started) return;
    _started = true;
    _fcmTokenDropped = false;
    if (!await available) return;
    try {
      final allowed = await _messaging.requestPermission();
      if (!_started) return; // logged out meanwhile
      notificationsAllowed.value = allowed;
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
  ///
  /// Also when nothing was started in this process (the session expired while the app was
  /// closed): the FCM token of the previous account is deleted once, so that account gets no
  /// more pushes on this device. A later login (any user) gets a fresh token and registers it.
  Future<void> stop() async {
    if (!_started) {
      await _dropFcmToken();
      return;
    }
    _started = false;
    notificationsAllowed.value = null;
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
    await _dropFcmToken();
  }

  Future<void> _dropFcmToken() async {
    if (_fcmTokenDropped) return;
    _fcmTokenDropped = true;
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
    notificationsAllowed.dispose();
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
  // null = the session is still being restored / a login is in progress: do nothing yet
  // (stopping now would drop a valid token on every app start).
  final signedIn = ref.watch(
    authControllerProvider.select((auth) => auth.hasValue ? auth.value != null : null),
  );
  final service = ref.watch(pushServiceProvider);
  if (signedIn == null) return;
  unawaited(signedIn ? service.start() : service.stop());
});

/// Whether the user allowed notifications (null = not asked / push unavailable).
final pushNotificationsAllowedProvider = NotifierProvider<_PushAllowedNotifier, bool?>(
  _PushAllowedNotifier.new,
);

class _PushAllowedNotifier extends Notifier<bool?> {
  @override
  bool? build() {
    final value = ref.watch(pushServiceProvider).notificationsAllowed;
    void listener() => state = value.value;
    value.addListener(listener);
    ref.onDispose(() => value.removeListener(listener));
    return value.value;
  }
}

/// Decides what a tapped push does while the session may not be ready (cold start from a
/// notification: the app still restores the login and sits on the splash screen).
/// Session known → open now (the router guard decides what a signed-out user sees); session
/// loading → remember the target and open it once signed in (dropped if there is no session).
class PendingPushOpen {
  PushMessage? _pending;

  PushMessage? get pending => _pending;

  void onMessage(
    PushMessage message,
    AsyncValue<AuthTokens?> auth,
    void Function(PushMessage) open,
  ) {
    if (auth.hasValue) {
      open(message);
    } else {
      _pending = message;
    }
  }

  void onAuth(AsyncValue<AuthTokens?> auth, void Function(PushMessage) open) {
    if (!auth.hasValue) return;
    final message = _pending;
    _pending = null;
    if (message != null && auth.value != null) open(message);
  }
}

final pushForegroundMessagesProvider = StreamProvider<PushMessage>(
  (ref) => ref.watch(pushServiceProvider).foregroundMessages(),
);

final pushOpenedMessagesProvider = StreamProvider<PushMessage>(
  (ref) => ref.watch(pushServiceProvider).openedMessages(),
);

/// Put it in `MaterialApp.router(builder: …)`: keeps the push registration alive, shows
/// notifications that arrive while the app is open as a SnackBar („Pokaż” = [onOpen]) and
/// calls [onOpen] for tapped notifications.
class PushNotificationListener extends ConsumerStatefulWidget {
  const PushNotificationListener({
    super.key,
    required this.onOpen,
    required this.child,
    this.deniedMessage = defaultPushDeniedMessage,
  });

  /// Navigate to what the notification is about (ride, offer…). A tap that launched the app
  /// is delivered only after the session is restored.
  final void Function(PushMessage message) onOpen;
  final Widget child;

  /// Shown once when the user refuses the notification permission.
  final String deniedMessage;

  @override
  ConsumerState<PushNotificationListener> createState() => _PushNotificationListenerState();
}

const defaultPushDeniedMessage =
    'Powiadomienia są wyłączone — nie dostaniesz informacji o kursie, gdy aplikacja jest w tle. '
    'Możesz je włączyć w ustawieniach telefonu.';

class _PushNotificationListenerState extends ConsumerState<PushNotificationListener> {
  final _gate = PendingPushOpen();

  void _open(PushMessage message) {
    // After the frame: the router has already left the splash screen for the home screen.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onOpen(message);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(pushRegistrationProvider);
    ref.listen(authControllerProvider, (_, next) => _gate.onAuth(next, _open));
    ref.listen(pushOpenedMessagesProvider, (_, next) {
      if (next case AsyncData(:final value)) {
        _gate.onMessage(value, ref.read(authControllerProvider), _open);
      }
    });
    ref.listen(pushNotificationsAllowedProvider, (_, next) {
      if (next == false) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(widget.deniedMessage), duration: const Duration(seconds: 8)),
        );
      }
    });
    ref.listen(pushForegroundMessagesProvider, (_, next) {
      if (next case AsyncData(:final value)) _show(context, value);
    });
    return widget.child;
  }

  void _show(BuildContext context, PushMessage message) {
    final text = [message.title, message.body].whereType<String>().join(' — ');
    if (text.isEmpty) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(text),
        action: SnackBarAction(label: 'Pokaż', onPressed: () => widget.onOpen(message)),
      ),
    );
  }
}
