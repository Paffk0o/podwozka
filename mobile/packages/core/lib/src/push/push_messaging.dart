import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

/// A push notification as the app sees it: the visible text and the `data` the backend
/// attaches (`type`, `ride_id`, …) to decide where a tap leads.
class PushMessage {
  const PushMessage({this.title, this.body, this.data = const {}});

  final String? title;
  final String? body;
  final Map<String, String> data;

  /// `offer.new`, `ride.driver_assigned`, `ride.status`… (null for plain reminders).
  String? get type => data['type'];
  String? get rideId => data['ride_id'];
}

/// Push messaging platform (FCM) behind an interface: a fake in tests,
/// [DisabledPushMessaging] where push is not available (tests, admin panel).
abstract interface class PushMessaging {
  /// Prepares the SDK. False = push unavailable (e.g. a build without `google-services.json`).
  Future<bool> initialize();

  /// Asks for permission to show notifications (Android 13+, iOS). True when allowed.
  Future<bool> requestPermission();

  Future<String?> getToken();
  Stream<String> get onTokenRefresh;

  /// Invalidates the current token (after logout no push reaches this device).
  Future<void> deleteToken();

  /// Messages received while the app is in the foreground (the system shows nothing then).
  Stream<PushMessage> get onForegroundMessage;

  /// A notification tapped while the app was in the background.
  Stream<PushMessage> get onMessageOpenedApp;

  /// The notification that launched a terminated app, if any.
  Future<PushMessage?> getInitialMessage();
}

/// No push at all: [initialize] reports it as unavailable.
class DisabledPushMessaging implements PushMessaging {
  const DisabledPushMessaging();

  @override
  Future<bool> initialize() async => false;

  @override
  Future<bool> requestPermission() async => false;

  @override
  Future<String?> getToken() async => null;

  @override
  Stream<String> get onTokenRefresh => const Stream.empty();

  @override
  Future<void> deleteToken() async {}

  @override
  Stream<PushMessage> get onForegroundMessage => const Stream.empty();

  @override
  Stream<PushMessage> get onMessageOpenedApp => const Stream.empty();

  @override
  Future<PushMessage?> getInitialMessage() async => null;
}

/// FCM message → [PushMessage]. FCM `data` values are strings already; others are stringified.
PushMessage pushMessageFromRemote(RemoteMessage message) => PushMessage(
  title: message.notification?.title,
  body: message.notification?.body,
  data: message.data.map((key, value) => MapEntry(key, '$value')),
);

/// Firebase Cloud Messaging. Android reads the Firebase project from `google-services.json`
/// (applied by the Gradle plugin only when the file exists — see README, „Powiadomienia push”).
class FirebasePushMessaging implements PushMessaging {
  const FirebasePushMessaging();

  FirebaseMessaging get _messaging => FirebaseMessaging.instance;

  @override
  Future<bool> initialize() async {
    try {
      await Firebase.initializeApp();
      return true;
    } on Object catch (error) {
      debugPrint('Push notifications disabled: Firebase is not configured ($error)');
      return false;
    }
  }

  @override
  Future<bool> requestPermission() async {
    final settings = await _messaging.requestPermission();
    return switch (settings.authorizationStatus) {
      AuthorizationStatus.authorized || AuthorizationStatus.provisional => true,
      _ => false,
    };
  }

  @override
  Future<String?> getToken() => _messaging.getToken();

  @override
  Stream<String> get onTokenRefresh => _messaging.onTokenRefresh;

  @override
  Future<void> deleteToken() => _messaging.deleteToken();

  @override
  Stream<PushMessage> get onForegroundMessage =>
      FirebaseMessaging.onMessage.map(pushMessageFromRemote);

  @override
  Stream<PushMessage> get onMessageOpenedApp =>
      FirebaseMessaging.onMessageOpenedApp.map(pushMessageFromRemote);

  @override
  Future<PushMessage?> getInitialMessage() async {
    final message = await _messaging.getInitialMessage();
    return message == null ? null : pushMessageFromRemote(message);
  }
}
