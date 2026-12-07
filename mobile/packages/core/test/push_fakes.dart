import 'dart:async';

import 'package:podwozka_core/podwozka_core.dart';

class FakePushMessaging implements PushMessaging {
  FakePushMessaging({this.available = true, this.token = 'fcm-token-1'});

  final bool available;
  bool permissionGranted = true;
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
    return permissionGranted;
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
