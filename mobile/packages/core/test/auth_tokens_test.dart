@Tags(['unit'])
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_core/podwozka_core.dart';

String _jwt(Map<String, Object?> claims) {
  String part(Map<String, Object?> json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  return '${part({'alg': 'RS256'})}.${part(claims)}.signature';
}

AuthTokens _tokens({Map<String, Object?> claims = const {}, DateTime? expiry}) => AuthTokens(
  accessToken: _jwt(claims),
  accessTokenExpiry: expiry ?? DateTime.utc(2026, 11, 18, 12),
  refreshToken: 'refresh',
  idToken: 'id',
);

void main() {
  group('Login session: token model', () {
    group('expiry', () {
      final expiry = DateTime.utc(2026, 11, 18, 12);
      final tokens = _tokens(expiry: expiry);

      test('is fresh more than 30 seconds before expiry', () {
        expect(tokens.isExpiringSoon(now: expiry.subtract(const Duration(seconds: 31))), isFalse);
      });

      test('counts as expiring within the 30 second margin and after expiry', () {
        expect(tokens.isExpiringSoon(now: expiry.subtract(const Duration(seconds: 30))), isTrue);
        expect(tokens.isExpiringSoon(now: expiry.subtract(const Duration(seconds: 5))), isTrue);
        expect(tokens.isExpiringSoon(now: expiry.add(const Duration(minutes: 1))), isTrue);
      });

      test('compares moments, not time zones', () {
        final localNow = expiry.subtract(const Duration(minutes: 10)).toLocal();
        expect(tokens.isExpiringSoon(now: localNow), isFalse);
      });

      test('respects a custom margin', () {
        final now = expiry.subtract(const Duration(minutes: 2));
        expect(tokens.isExpiringSoon(now: now, margin: const Duration(minutes: 5)), isTrue);
        expect(tokens.isExpiringSoon(now: now, margin: const Duration(minutes: 1)), isFalse);
      });
    });

    group('claims', () {
      test('read subject, e-mail, name and realm roles from the access token', () {
        final tokens = _tokens(
          claims: {
            'sub': 'user-1',
            'email': 'jan@podwozka.test',
            'name': 'Jan Kowalski',
            'realm_access': {
              'roles': ['passenger', 'driver', 7],
            },
          },
        );
        expect(tokens.subject, 'user-1');
        expect(tokens.email, 'jan@podwozka.test');
        expect(tokens.name, 'Jan Kowalski');
        expect(tokens.roles, {'passenger', 'driver'}, reason: 'non-string roles are ignored');
        expect(tokens.hasRole('driver'), isTrue);
        expect(tokens.hasRole('admin'), isFalse);
      });

      test('a token without realm_access or with a malformed one has no roles', () {
        expect(_tokens().roles, isEmpty);
        expect(_tokens(claims: {'realm_access': 'driver'}).roles, isEmpty);
        expect(
          _tokens(
            claims: {
              'realm_access': <String, Object?>{'roles': 'driver'},
            },
          ).roles,
          isEmpty,
        );
      });

      test('an opaque (non-JWT) access token yields no claims instead of crashing', () {
        final opaque = AuthTokens(accessToken: 'opaque', accessTokenExpiry: DateTime.utc(2100));
        expect(opaque.claims, isEmpty);
        expect(opaque.subject, isNull);
        expect(opaque.hasRole('passenger'), isFalse);
      });
    });

    group('persistence format', () {
      test('survives a JSON round trip with the expiry stored in UTC', () {
        final original = _tokens(expiry: DateTime(2026, 11, 18, 14, 30));
        final json = jsonDecode(jsonEncode(original.toJson())) as Map<String, Object?>;
        final restored = AuthTokens.fromJson(json);

        expect(restored.accessToken, original.accessToken);
        expect(restored.refreshToken, 'refresh');
        expect(restored.idToken, 'id');
        expect(restored.accessTokenExpiry.isAtSameMomentAs(original.accessTokenExpiry), isTrue);
        expect(json['access_token_expiry'], endsWith('Z'));
      });

      test('keeps optional tokens empty when they were never issued', () {
        final restored = AuthTokens.fromJson({
          'access_token': 'a.b.c',
          'access_token_expiry': '2026-11-18T12:00:00Z',
        });
        expect(restored.refreshToken, isNull);
        expect(restored.idToken, isNull);
      });
    });
  });
}
