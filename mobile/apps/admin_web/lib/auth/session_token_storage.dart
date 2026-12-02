import 'dart:convert';

import 'package:podwozka_core/podwozka_core.dart';

import 'browser_environment.dart';

/// Keeps the admin's tokens in `sessionStorage`: they survive a page reload but not closing
/// the tab, and are never shared with other tabs (shorter exposure than `localStorage`).
class SessionTokenStorage implements TokenStorage {
  SessionTokenStorage(this._browser);

  static const key = 'podwozka.admin.tokens';

  final BrowserEnvironment _browser;

  @override
  Future<AuthTokens?> read() async {
    final raw = _browser.readSession(key);
    if (raw == null) return null;
    try {
      return AuthTokens.fromJson(jsonDecode(raw) as Map<String, Object?>);
    } on Object {
      // Corrupted / old format: force a fresh login.
      _browser.removeSession(key);
      return null;
    }
  }

  @override
  Future<void> write(AuthTokens tokens) async =>
      _browser.writeSession(key, jsonEncode(tokens.toJson()));

  @override
  Future<void> clear() async => _browser.removeSession(key);
}
