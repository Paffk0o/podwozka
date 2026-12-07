@Tags(['unit'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_core/podwozka_core.dart';

void main() {
  group('App config: insecure http switch', () {
    test('keeps plain http off unless ALLOW_INSECURE_HTTP=true is passed explicitly', () {
      // Tests run without --dart-define, i.e. with the defaults a release build gets.
      expect(AppConfig.passenger().allowInsecureHttp, isFalse);
      expect(AppConfig.driver().allowInsecureHttp, isFalse);
    });

    test('derives the device-token app and the OIDC redirects from the client', () {
      final passenger = AppConfig.passenger();
      expect(passenger.clientId, 'passenger-app');
      expect(passenger.deviceTokenApp, 'passenger');
      expect(passenger.redirectUrl, 'pl.podwozka.passenger:/oauthredirect');
      expect(passenger.postLogoutRedirectUrl, 'pl.podwozka.passenger:/logout');
      expect(AppConfig.driver().deviceTokenApp, 'driver');
      expect(AppConfig.driver().redirectUrl, 'pl.podwozka.driver:/oauthredirect');
    });

    test('does not ask for offline_access, so sessions end with the realm SSO session', () {
      expect(AppConfig.passenger().scopes, ['openid', 'profile', 'email']);
    });
  });
}
