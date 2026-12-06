import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'browser_environment.dart';

/// [BrowserEnvironment] backed by the real browser (`window.location`, `sessionStorage`).
/// Web-only: import it from `main.dart` only, never from code that runs in tests.
class WebBrowserEnvironment implements BrowserEnvironment {
  const WebBrowserEnvironment();

  @override
  Uri get currentUrl => Uri.parse(web.window.location.href);

  @override
  void navigateTo(Uri url) => web.window.location.assign(url.toString());

  @override
  void replaceUrl(Uri url) => web.window.history.replaceState(null, '', url.toString());

  @override
  void onPageRestored(void Function() callback) {
    web.window.addEventListener(
      'pageshow',
      ((web.PageTransitionEvent event) {
        if (event.persisted) callback();
      }).toJS,
    );
  }

  @override
  String? readSession(String key) => web.window.sessionStorage.getItem(key);

  @override
  void writeSession(String key, String value) => web.window.sessionStorage.setItem(key, value);

  @override
  void removeSession(String key) => web.window.sessionStorage.removeItem(key);
}
