@Tags(['widget'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'auth_service_test.dart' show fakeJwt;

Me _me({String? name, String? phone}) => Me(
  id: 'u1',
  email: 'anna@podwozka.test',
  fullName: name,
  phone: phone,
  phoneVerified: false,
  roles: const ['passenger'],
);

/// The input of a [PodwozkaTextField] (its label is a separate Text above the box).
Finder fieldLabelled(String label) => find.descendant(
  of: find.widgetWithText(PodwozkaTextField, label),
  matching: find.byType(TextFormField),
);

/// Replaces the API-backed profile with an in-memory one.
class FakeMeController extends MeController {
  FakeMeController(this.initial);

  final Me initial;
  final saved = <(String, String)>[];

  @override
  Future<Me> build() async => initial;

  @override
  Future<void> save({required String fullName, required String phone}) async {
    saved.add((fullName, phone));
    state = AsyncData(_me(name: fullName, phone: phone));
  }
}

Future<FakeMeController> _pump(WidgetTester tester, Me me) async {
  final fake = FakeMeController(me);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [meProvider.overrideWith(() => fake)],
      child: const MaterialApp(home: ProfileGate(child: Text('EKRAN GŁÓWNY'))),
    ),
  );
  await tester.pumpAndSettle();
  return fake;
}

/// Signed-in session whose token carries the name given at registration.
class FakeSessionController extends AuthController {
  FakeSessionController(this.claims);

  final Map<String, Object?> claims;

  @override
  Future<AuthTokens?> build() async =>
      AuthTokens(accessToken: fakeJwt(claims), accessTokenExpiry: DateTime.utc(2030));
}

void main() {
  group('Profile gate: first-login form', () {
    testWidgets('complete profile goes straight to the home screen', (tester) async {
      await _pump(tester, _me(name: 'Anna Nowak', phone: '+48600100200'));

      expect(find.text('EKRAN GŁÓWNY'), findsOneWidget);
      expect(find.text('Uzupełnij profil'), findsNothing);
    });

    testWidgets('first login: form validates, saves E.164 phone and opens the app', (tester) async {
      final fake = await _pump(tester, _me());
      expect(find.text('Uzupełnij profil'), findsOneWidget);

      await tester.tap(find.text('Zapisz i przejdź dalej'));
      await tester.pumpAndSettle();
      expect(find.text('Podaj imię i nazwisko.'), findsOneWidget);
      expect(find.text('Podaj numer telefonu.'), findsOneWidget);
      expect(fake.saved, isEmpty);

      await tester.enterText(fieldLabelled('Imię i nazwisko'), ' Anna Nowak ');
      await tester.enterText(fieldLabelled('Telefon'), '600 100 200');
      await tester.tap(find.text('Zapisz i przejdź dalej'));
      await tester.pumpAndSettle();

      expect(fake.saved, [('Anna Nowak', '+48600100200')]);
      expect(find.text('EKRAN GŁÓWNY'), findsOneWidget);
    });

    testWidgets('a stored Polish number is edited without the +48 prefix', (tester) async {
      await _pump(tester, _me(phone: '+48600100200'));

      expect(find.text('600100200'), findsOneWidget);
    });
  });

  group('Profile gate: prefill from the registration data in the token', () {
    Future<void> pumpWithToken(WidgetTester tester, Me me, Map<String, Object?> claims) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            meProvider.overrideWith(() => FakeMeController(me)),
            authControllerProvider.overrideWith(() => FakeSessionController(claims)),
          ],
          child: const MaterialApp(home: ProfileGate(child: Text('EKRAN GŁÓWNY'))),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('an empty profile starts with the name and phone from the token', (tester) async {
      await pumpWithToken(tester, _me(), {'name': 'Anna Nowak', 'phone_number': '+48 600 100 200'});

      expect(find.text('Uzupełnij profil'), findsOneWidget);
      expect(find.text('Anna Nowak'), findsOneWidget);
      expect(
        tester.widget<TextFormField>(fieldLabelled('Telefon')).controller!.text,
        contains('600 100 200'),
      );
    });

    testWidgets('a name already in the profile wins over the token', (tester) async {
      await pumpWithToken(tester, _me(name: 'Anna Kowalska'), {'name': 'Anna Nowak'});

      expect(find.text('Anna Kowalska'), findsOneWidget);
      expect(find.text('Anna Nowak'), findsNothing);
    });
  });
}
