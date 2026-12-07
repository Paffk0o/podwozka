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
  });
}
