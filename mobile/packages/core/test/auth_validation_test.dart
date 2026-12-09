@Tags(['unit'])
library;

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'fake_http.dart';

DioException _status(int status, [Object? data]) => DioException(
  requestOptions: RequestOptions(),
  response: Response(requestOptions: RequestOptions(), statusCode: status, data: data),
  type: DioExceptionType.badResponse,
);

void main() {
  group('Registration form validation (mirrors the backend)', () {
    test('e-mail must look like an address', () {
      expect(validateEmail(''), isNotNull);
      expect(validateEmail('anna'), isNotNull);
      expect(validateEmail('anna@host'), isNotNull);
      expect(validateEmail(' anna@host.pl '), isNull);
    });

    test('password needs 8+ characters, a letter and a digit', () {
      expect(validateNewPassword(''), 'Podaj hasło.');
      expect(validateNewPassword('Ab1'), contains('8 znaków'));
      expect(validateNewPassword('abcdefgh'), contains('literę i cyfrę'));
      expect(validateNewPassword('12345678'), contains('literę i cyfrę'));
      expect(validateNewPassword('Zażółć12'), isNull, reason: 'Polish letters count as letters');
      expect(validateNewPassword('a' * 129 + '1'), contains('128'));
      expect(validateNewPassword('Haslo1234'), isNull);
    });

    test('password must differ from the e-mail', () {
      expect(validateNewPassword('anna1234@x.pl', email: 'Anna1234@x.pl'), contains('e-mail'));
      expect(validateNewPassword('Haslo1234', email: 'anna@x.pl'), isNull);
    });

    test('repeated password must match', () {
      expect(validatePasswordRepeat('', 'Haslo1234'), isNotNull);
      expect(validatePasswordRepeat('Haslo1235', 'Haslo1234'), contains('nie są takie same'));
      expect(validatePasswordRepeat('Haslo1234', 'Haslo1234'), isNull);
    });

    test('names are required and at most 100 characters', () {
      expect(validatePersonName(' ', label: 'imię'), 'Podaj imię.');
      expect(validatePersonName('a' * 101, label: 'imię'), contains('100'));
      expect(validatePersonName('Anna', label: 'imię'), isNull);
    });

    test('phone is optional but must match the backend pattern', () {
      expect(validateOptionalPhone(''), isNull);
      expect(validateOptionalPhone('+48 600 100 200'), isNull);
      expect(validateOptionalPhone('600100200'), isNull);
      expect(validateOptionalPhone('12345'), isNotNull);
      expect(validateOptionalPhone('600-100-200'), isNotNull);
      expect(validateOptionalPhone('+1234567890123456'), isNotNull);
    });

    test('login only asks for a password', () {
      expect(validateLoginPassword(''), isNotNull);
      expect(validateLoginPassword('x'), isNull);
    });
  });

  group('Registration and login error messages', () {
    test('register maps backend statuses to Polish messages', () {
      expect(registrationErrorMessage(_status(409)), 'Konto z tym adresem e-mail już istnieje');
      expect(registrationErrorMessage(_status(429)), contains('Zbyt wiele'));
      expect(registrationErrorMessage(_status(503)), contains('chwilowo niedostępna'));
      expect(
        registrationErrorMessage(_status(422, {'detail': 'Hasło jest za słabe'})),
        'Hasło jest za słabe',
      );
      expect(
        registrationErrorMessage(
          _status(422, {
            'detail': [
              {'msg': 'Value error, Nieprawidłowy numer telefonu'},
            ],
          }),
        ),
        'Nieprawidłowy numer telefonu',
      );
      expect(
        registrationErrorMessage(_status(422, <String, Object?>{'detail': <Object?>[]})),
        'Sprawdź wprowadzone dane.',
      );
      expect(registrationErrorMessage(_status(500)), contains('serwer'));
    });

    test('register without a response is a connection problem; other errors are generic', () {
      final offline = DioException(
        requestOptions: RequestOptions(),
        type: DioExceptionType.connectionError,
      );
      expect(registrationErrorMessage(offline), startsWith('Brak połączenia z serwerem'));
      expect(registrationErrorMessage(StateError('x')), contains('Nie udało się założyć konta'));
    });

    test('login failures map to the documented Polish messages', () {
      expect(
        loginErrorMessage(const InvalidCredentialsException()),
        'Nieprawidłowy e-mail lub hasło',
      );
      expect(
        loginErrorMessage(const AccountLockedException()),
        'Konto zablokowane — spróbuj za kilka minut',
      );
      expect(
        loginErrorMessage(const LoginNetworkException()),
        startsWith('Brak połączenia z serwerem'),
      );
      expect(
        loginErrorMessage(const LoginFailedException('x')),
        startsWith('Nie udało się zalogować'),
      );
      expect(loginErrorMessage(StateError('x')), startsWith('Nie udało się zalogować'));
    });
  });

  group('Anonymous register request', () {
    test(
      'is sent as skipAuth with the JSON body and never asks the auth service for a token',
      () async {
        final http = FakeHttp(status: 201, json: {'user_id': 'u-1'});
        final dio = Dio(BaseOptions(baseUrl: 'https://api.example'))..httpClientAdapter = http;
        final auth = _NeverAuthService();
        dio.interceptors.add(AuthInterceptor(auth, dio));

        await registerAccount(
          AuthApi(dio),
          RegisterRequest(
            email: 'anna@x.pl',
            password: 'Haslo1234',
            firstName: 'Anna',
            lastName: 'Nowak',
          ),
        );

        final request = http.requests.single;
        expect(request.uri.path, '/api/v1/auth/register');
        expect(request.options.headers.containsKey('Authorization'), isFalse);
        expect(request.body, contains('"first_name":"Anna"'));
        expect(auth.tokenRequests, 0);
      },
    );
  });
}

class _NeverAuthService extends AuthService {
  _NeverAuthService() : super(oidc: _NoOidc(), storage: InMemoryTokenStorage());

  int tokenRequests = 0;

  @override
  Future<String> validAccessToken({bool forceRefresh = false}) async {
    tokenRequests++;
    return 'token';
  }
}

class _NoOidc implements OidcClient {
  @override
  Future<AuthTokens> login() => throw UnimplementedError();

  @override
  Future<AuthTokens> refresh(String refreshToken) => throw UnimplementedError();

  @override
  Future<void> endSession(String? idToken) async {}
}
