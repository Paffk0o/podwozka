/// The few browser features the admin panel's login needs. An interface so the login flow
/// is tested on the Dart VM with a fake; the real implementation (`package:web`) lives in
/// `browser_environment_web.dart` and is imported only by `main.dart`.
abstract interface class BrowserEnvironment {
  /// Current address of the page (`window.location.href`).
  Uri get currentUrl;

  /// Leaves the app and opens [url] (Keycloak login / logout page).
  void navigateTo(Uri url);

  /// Changes the address bar without reloading (removes `?code=...` after login).
  void replaceUrl(Uri url);

  /// Calls [callback] when the browser shows this page again from its back/forward cache
  /// (`pageshow` with `persisted`) — the page then still has its old, "waiting for login" state.
  void onPageRestored(void Function() callback);

  /// `sessionStorage`: survives the redirect to Keycloak and back, dies with the tab.
  String? readSession(String key);
  void writeSession(String key, String value);
  void removeSession(String key);
}
