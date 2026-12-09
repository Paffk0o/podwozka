import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';
import '../push/push_service.dart';
import 'auth_service.dart';
import 'auth_tokens.dart';

/// App-specific work that must happen while the access token is still valid, right before
/// the session ends (the driver app goes offline here). Failures never block the logout.
final beforeLogoutProvider = Provider<Future<void> Function()>((ref) => () async {});

/// How long the [beforeLogoutProvider] hook may delay the logout (e.g. offline network).
const beforeLogoutTimeout = Duration(seconds: 5);

/// Session state for the UI: `AsyncData(null)` = signed out, `AsyncData(tokens)` = signed in.
class AuthController extends AsyncNotifier<AuthTokens?> {
  @override
  Future<AuthTokens?> build() async {
    final service = ref.watch(authServiceProvider);
    final subscription = service.changes.listen((tokens) => state = AsyncData(tokens));
    ref.onDispose(subscription.cancel);
    return service.currentTokens();
  }

  Future<void> login() async {
    final service = ref.read(authServiceProvider);
    state = const AsyncLoading();
    try {
      state = AsyncData(await service.login());
    } on LoginCancelledException {
      state = const AsyncData(null);
    } on Object catch (error, stackTrace) {
      state = AsyncError(error, stackTrace);
    }
  }

  /// In-app login. Unlike [login] it does not switch the state to loading (the router would
  /// swap the login form for the splash and the typed text would be lost): the caller shows
  /// its own progress and gets the typed [LoginException] on failure.
  Future<void> loginWithPassword({required String email, required String password}) async {
    final tokens = await ref
        .read(authServiceProvider)
        .loginWithPassword(username: email, password: password);
    state = AsyncData(tokens);
  }

  /// Runs [beforeLogoutProvider] and unregisters the push token first — both API calls still
  /// need the access token. Neither can block the logout (bounded in time, errors ignored).
  Future<void> logout() async {
    try {
      await ref.read(beforeLogoutProvider)().timeout(beforeLogoutTimeout);
    } on Object catch (error) {
      debugPrint('Pre-logout step failed: $error');
    }
    await ref.read(pushServiceProvider).stop();
    await ref.read(authServiceProvider).logout();
  }
}
