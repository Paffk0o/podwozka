@Tags(['unit'])
library;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_core/podwozka_core.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Login session: secure token storage', () {
    const key = 'podwozka.auth_tokens';
    final tokens = AuthTokens(
      accessToken: 'a.b.c',
      accessTokenExpiry: DateTime.utc(2026, 11, 18, 12),
      refreshToken: 'refresh',
    );

    test('stores tokens and reads them back', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final storage = SecureTokenStorage();

      expect(await storage.read(), isNull);
      await storage.write(tokens);
      final restored = await storage.read();

      expect(restored!.accessToken, 'a.b.c');
      expect(restored.refreshToken, 'refresh');
      expect(restored.accessTokenExpiry.isAtSameMomentAs(tokens.accessTokenExpiry), isTrue);
    });

    test('clear() forgets the session', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final storage = SecureTokenStorage();
      await storage.write(tokens);

      await storage.clear();

      expect(await storage.read(), isNull);
    });

    test('a corrupted value forces a new login and is removed', () async {
      FlutterSecureStorage.setMockInitialValues({key: '{not json'});
      final storage = SecureTokenStorage();

      expect(await storage.read(), isNull);
      expect(await const FlutterSecureStorage().read(key: key), isNull);
    });

    test('a value in an old format (missing fields) forces a new login', () async {
      FlutterSecureStorage.setMockInitialValues({key: '{"access_token":"x"}'});
      final storage = SecureTokenStorage();

      expect(await storage.read(), isNull);
      expect(await const FlutterSecureStorage().read(key: key), isNull);
    });
  });
}
