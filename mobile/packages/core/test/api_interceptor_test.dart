@Tags(['unit'])
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_core/podwozka_core.dart';

String _jwt(String id) {
  String part(Map<String, Object?> json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  return '${part({'alg': 'RS256'})}.${part({'sub': id})}.signature';
}

class _Oidc implements OidcClient {
  _Oidc(this.now);

  final DateTime now;
  int refreshCalls = 0;
  bool sessionOver = false;

  @override
  Future<AuthTokens> login() => throw UnimplementedError();

  @override
  Future<AuthTokens> refresh(String refreshToken) async {
    refreshCalls++;
    if (sessionOver) throw const SessionExpiredException();
    return AuthTokens(
      accessToken: _jwt('fresh'),
      accessTokenExpiry: now.add(const Duration(minutes: 5)),
      refreshToken: 'refresh-2',
    );
  }

  @override
  Future<void> endSession(String? idToken) async {}
}

/// Answers 401 to every token except the "fresh" one (the one issued by [_Oidc.refresh]).
class _Server implements HttpClientAdapter {
  final authHeaders = <String?>[];
  bool rejectEverything = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final header = options.headers['Authorization'] as String?;
    authHeaders.add(header);
    final ok = !rejectEverything && header == 'Bearer ${_jwt('fresh')}';
    return ResponseBody.fromString(
      '{}',
      ok || options.extra[skipAuthKey] == true ? 200 : 401,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('API client: bearer token and 401 retry', () {
    final now = DateTime.utc(2026, 11, 18, 12);
    late _Oidc oidc;
    late _Server server;
    late InMemoryTokenStorage storage;
    late Dio dio;

    Future<void> signIn({required String token, required Duration validFor}) => storage.write(
      AuthTokens(
        accessToken: token,
        accessTokenExpiry: now.add(validFor),
        refreshToken: 'refresh-1',
      ),
    );

    setUp(() {
      oidc = _Oidc(now);
      server = _Server();
      storage = InMemoryTokenStorage();
      final auth = AuthService(oidc: oidc, storage: storage, clock: () => now);
      dio = createApiDio(AppConfig.passenger(), auth)..httpClientAdapter = server;
    });

    test('sends the stored access token as a Bearer header', () async {
      await signIn(token: _jwt('fresh'), validFor: const Duration(minutes: 5));

      final response = await dio.get<Object?>('/rides');

      expect(response.statusCode, 200);
      expect(server.authHeaders, ['Bearer ${_jwt('fresh')}']);
      expect(oidc.refreshCalls, 0);
    });

    test('refreshes a token that is about to expire before the request is sent', () async {
      await signIn(token: _jwt('old'), validFor: const Duration(seconds: 10));

      await dio.get<Object?>('/rides');

      expect(oidc.refreshCalls, 1);
      expect(server.authHeaders, ['Bearer ${_jwt('fresh')}']);
    });

    test('a 401 refreshes the token once and repeats the request with the new one', () async {
      await signIn(token: _jwt('old'), validFor: const Duration(minutes: 5));

      final response = await dio.get<Object?>('/rides');

      expect(response.statusCode, 200);
      expect(server.authHeaders, ['Bearer ${_jwt('old')}', 'Bearer ${_jwt('fresh')}']);
      expect(oidc.refreshCalls, 1);
    });

    test('a second 401 is returned to the caller instead of looping', () async {
      await signIn(token: _jwt('old'), validFor: const Duration(minutes: 5));
      server.rejectEverything = true;

      await expectLater(
        dio.get<Object?>('/rides'),
        throwsA(isA<DioException>().having((e) => e.response?.statusCode, 'status', 401)),
      );
      expect(server.authHeaders, hasLength(2));
    });

    test('requests marked skipAuth carry no token and are never retried', () async {
      await signIn(token: _jwt('old'), validFor: const Duration(minutes: 5));

      final response = await dio.get<Object?>(
        '/config',
        options: Options(extra: {skipAuthKey: true}),
      );

      expect(response.statusCode, 200);
      expect(server.authHeaders, [null]);
      expect(oidc.refreshCalls, 0);
    });

    test(
      'without a session the request is not sent and fails with SessionExpiredException',
      () async {
        await expectLater(
          dio.get<Object?>('/rides'),
          throwsA(
            isA<DioException>().having((e) => e.error, 'error', isA<SessionExpiredException>()),
          ),
        );
        expect(server.authHeaders, isEmpty);
      },
    );

    test(
      'when the refresh fails with an ended session the original 401 reaches the caller',
      () async {
        await signIn(token: _jwt('old'), validFor: const Duration(minutes: 5));
        oidc.sessionOver = true;

        await expectLater(
          dio.get<Object?>('/rides'),
          throwsA(isA<DioException>().having((e) => e.response?.statusCode, 'status', 401)),
        );
        expect(server.authHeaders, hasLength(1));
      },
    );
  });
}
