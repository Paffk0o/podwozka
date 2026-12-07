@Tags(['widget'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_admin/auth/login_error.dart';
import 'package:podwozka_admin/router.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'fakes.dart';

void main() {
  group('Admin panel: login, roles and navigation', () {
    setUpAll(initPodwozkaFormatting);

    testWidgets('signed-out user sees the login card', (tester) async {
      await pumpAdminApp(tester);
      expect(find.text('Podwózka — panel admina'), findsOneWidget);
      expect(find.text('Zaloguj się lub załóż konto'), findsOneWidget);
    });

    testWidgets('login card shows why the last login failed and warns about a second tab', (
      tester,
    ) async {
      await pumpAdminApp(
        tester,
        extra: [loginRedirectErrorProvider.overrideWithValue('Logowanie zostało anulowane.')],
      );
      expect(find.text('Logowanie zostało anulowane.'), findsOneWidget);
      expect(find.text(adminSingleTabHint), findsOneWidget);
      expect(find.text('Zaloguj się lub załóż konto'), findsOneWidget);
    });

    testWidgets('admin logs in and lands on driver applications', (tester) async {
      final oidc = FakeOidc(loginTokens: tokensWith());
      final repo = FakeAdminRepository()..addDrivers([aDriver()]);
      await pumpAdminApp(tester, oidc: oidc, repository: repo);

      await tester.tap(find.text('Zaloguj się lub załóż konto'));
      await tester.pumpAndSettle();

      expect(find.text('Wnioski kierowców'), findsOneWidget);
      expect(find.text('Piotr Nowak'), findsOneWidget);
      expect(repo.calls, contains('drivers:pending'));
    });

    testWidgets('user without the admin role sees „Brak uprawnień” and can log out', (
      tester,
    ) async {
      final oidc = FakeOidc();
      final repo = await pumpAdminApp(
        tester,
        oidc: oidc,
        signedIn: tokensWith(roles: ['passenger'], email: 'pasazer@podwozka.test'),
      );

      expect(find.text('Brak uprawnień'), findsOneWidget);
      expect(find.textContaining('pasazer@podwozka.test'), findsOneWidget);
      expect(find.text('Wnioski kierowców'), findsNothing);
      expect(repo.calls, isEmpty, reason: 'no admin API calls for a non-admin');

      await tester.tap(find.text('Wyloguj'));
      await tester.pumpAndSettle();

      expect(oidc.endedSessions, ['id-token']);
      expect(find.text('Zaloguj się lub załóż konto'), findsOneWidget);
    });

    testWidgets('navigation rail switches sections; logout returns to login', (tester) async {
      final oidc = FakeOidc();
      final repo = FakeAdminRepository()..ridesList = [aRide()];
      await pumpAdminApp(tester, oidc: oidc, signedIn: tokensWith(), repository: repo);

      await tester.tap(find.text('Kursy'));
      await tester.pumpAndSettle();
      expect(find.text('Rynek Górny 1, Wieliczka → Rynek Główny, Kraków'), findsOneWidget);

      await tester.tap(find.text('Gminy'));
      await tester.pumpAndSettle();
      expect(find.text('Gminy i cenniki'), findsOneWidget);

      await tester.tap(find.text('Wnioski'));
      await tester.pumpAndSettle();
      expect(find.text('Wnioski kierowców'), findsOneWidget);

      await tester.tap(find.byTooltip('Wyloguj'));
      await tester.pumpAndSettle();
      expect(oidc.endedSessions, ['id-token']);
      expect(find.text('Zaloguj się lub załóż konto'), findsOneWidget);
    });

    testWidgets('API errors are shown in Polish with a retry', (tester) async {
      final repo = FakeAdminRepository()
        ..addDrivers([aDriver()])
        ..failNext = apiError(500, null);
      await pumpAdminApp(tester, signedIn: tokensWith(), repository: repo);

      expect(find.text('Problem po stronie serwera. Spróbuj za chwilę.'), findsOneWidget);
      await tester.tap(find.text('Spróbuj ponownie'));
      await tester.pumpAndSettle();
      expect(find.text('Piotr Nowak'), findsOneWidget);
    });
  });
}
