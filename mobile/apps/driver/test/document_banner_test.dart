@Tags(['widget'])
library;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_driver/features/board/board_repository.dart';
import 'package:podwozka_driver/features/board/board_screen.dart';
import 'package:podwozka_driver/features/documents/my_documents_screen.dart';
import 'package:podwozka_driver/features/onboarding/data/onboarding_repository.dart';
import 'package:podwozka_driver/features/onboarding/providers/onboarding_controller.dart';
import 'package:podwozka_driver/features/work/data/location_publisher.dart';
import 'package:podwozka_driver/features/work/data/work_repository.dart';
import 'package:podwozka_driver/home_screen.dart';
import 'package:podwozka_driver/features/work/ui/work_screen.dart';
import 'package:podwozka_driver/router.dart';

import 'onboarding_fakes.dart' as ob;
import 'records_fakes.dart';
import 'work_fakes.dart';

const expiredOc = 'Polisa OC wygasła — nie możesz przyjmować nowych kursów.';

/// Four accepted documents, the policy with the given expiry (and extra documents).
List<DriverDocument> docs({DateTime? ocExpiry, List<DriverDocument> more = const []}) => [
  ob.doc(DocumentType.drivingLicense, DocumentStatus.accepted),
  ob.doc(DocumentType.vehicleRegistration, DocumentStatus.accepted),
  ob.doc(DocumentType.insuranceOc, DocumentStatus.accepted, expiresOn: ocExpiry),
  ob.doc(DocumentType.driverPhoto, DocumentStatus.accepted),
  ...more,
];

DioException conflict(String detail) => DioException(
  requestOptions: RequestOptions(),
  type: DioExceptionType.badResponse,
  response: Response(requestOptions: RequestOptions(), statusCode: 409, data: {'detail': detail}),
);

Future<void> pumpWork(
  WidgetTester tester,
  FakeWorkRepository repo, {
  Widget home = const WorkScreen(),
  Size size = const Size(1080, 2400),
  double dpr = 2.625,
  double textScale = 1.0,
  double keyboard = 0,
  FakeRecords? records,
  ob.FakeOnboardingRepository? onboarding,
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = dpr
    ..viewInsets = FakeViewPadding(bottom: keyboard * dpr);
  addTearDown(tester.view.reset);
  final ws = SocketHarness();
  addTearDown(ws.socket.dispose);
  final router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => home),
      GoRoute(path: Routes.documents, builder: (_, _) => const MyDocumentsScreen()),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        workRepositoryProvider.overrideWithValue(repo),
        locationServiceProvider.overrideWithValue(FakeLocation()),
        notificationPermissionProvider.overrideWithValue(FakeNotificationPermission()),
        podwozkaSocketProvider.overrideWithValue(ws.socket),
        todayProvider.overrideWithValue(ob.today),
        driverRecordsRepositoryProvider.overrideWithValue(records ?? FakeRecords()),
        onboardingRepositoryProvider.overrideWithValue(
          onboarding ?? (ob.FakeOnboardingRepository()..current = ob.profile()),
        ),
        mapTilesProvider.overrideWithValue(
          const MapTilesConfig(urlTemplate: 'about:blank', userAgentPackageName: 'test'),
        ),
      ],
      child: MaterialApp.router(
        theme: podwozkaTheme(Brightness.light),
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUpAll(initPodwozkaFormatting);

  group('Driver work: documents banner', () {
    testWidgets('an expired document in force is an error: no new rides', (tester) async {
      await pumpWork(
        tester,
        FakeWorkRepository()..documents = docs(ocExpiry: DateTime(2026, 12, 9)),
      );

      expect(find.textContaining(expiredOc), findsOneWidget);
      expect(find.text('Jesteś offline'), findsOneWidget);
    });

    testWidgets('a waiting replacement is mentioned, the expiry stays visible', (tester) async {
      await pumpWork(
        tester,
        FakeWorkRepository()
          ..documents = docs(
            ocExpiry: DateTime(2026, 12, 9),
            more: [ob.doc(DocumentType.insuranceOc, DocumentStatus.uploaded, minute: 5)],
          ),
      );

      expect(find.textContaining('$expiredOc Nowy dokument czeka na akceptację.'), findsOneWidget);
    });

    testWidgets('expiring today and in 30 days warns, in 31 days stays silent', (tester) async {
      await pumpWork(
        tester,
        FakeWorkRepository()..documents = docs(ocExpiry: DateTime(2026, 12, 10)),
      );
      expect(find.textContaining('Polisa OC dziś jest ostatni dzień ważności.'), findsOneWidget);
      expect(find.textContaining('nie możesz przyjmować'), findsNothing);

      await pumpWork(
        tester,
        FakeWorkRepository()..documents = docs(ocExpiry: DateTime(2027, 1, 9)),
      );
      expect(find.textContaining('Polisa OC wygasa za 30 dni.'), findsOneWidget);

      await pumpWork(
        tester,
        FakeWorkRepository()..documents = docs(ocExpiry: DateTime(2027, 1, 10)),
      );
      expect(find.textContaining('Dotknij, aby wymienić dokument.'), findsNothing);
    });

    testWidgets('tapping the banner opens „Moje dokumenty”, going back keeps work mode', (
      tester,
    ) async {
      final repo = FakeWorkRepository()
        ..online = true
        ..documents = docs(ocExpiry: DateTime(2026, 12, 9));
      await pumpWork(
        tester,
        repo,
        onboarding: ob.FakeOnboardingRepository()
          ..current = ob.profile(
            status: DriverStatus.approved,
            documents: docs(ocExpiry: DateTime(2026, 12, 9)),
          ),
      );

      await tester.tap(find.textContaining(expiredOc));
      await tester.pumpAndSettle();
      expect(find.text('Moje dokumenty'), findsOneWidget);
      expect(find.text('Dowód rejestracyjny'), findsOneWidget);

      await tester.pageBack();
      await tester.pump(const Duration(milliseconds: 600)); // online: endless progress bar
      expect(find.text('Jesteś online'), findsOneWidget);
      expect(find.textContaining(expiredOc), findsOneWidget);
    });

    testWidgets('the AppBar icon opens „Moje dokumenty”', (tester) async {
      await pumpWork(
        tester,
        FakeWorkRepository(),
        onboarding: ob.FakeOnboardingRepository()
          ..current = ob.profile(status: DriverStatus.approved, documents: docs()),
      );

      await tester.tap(find.byTooltip('Moje dokumenty'));
      await tester.pumpAndSettle();

      expect(find.text('Prawo jazdy'), findsOneWidget);
      expect(find.byTooltip('Dodaj zdjęcie: Polisa OC'), findsOneWidget);
    });

    for (final keyboard in [0.0, 250.0]) {
      testWidgets(
        'does not break an offer or a ride on 320x568, text 1.3 (keyboard ${keyboard.round()} dp)',
        (tester) async {
          final more = [
            for (final t in [DocumentType.drivingLicense, DocumentType.vehicleRegistration])
              ob.doc(t, DocumentStatus.accepted, minute: 3, expiresOn: DateTime(2026, 11, 1)),
          ];
          final documents = docs(ocExpiry: DateTime(2026, 12, 9), more: more);
          await pumpWork(
            tester,
            FakeWorkRepository()
              ..online = true
              ..documents = documents
              ..offer = anOffer(),
            home: const Scaffold(body: WorkPanelScreen()),
            size: const Size(320, 568),
            dpr: 1,
            textScale: 1.3,
            keyboard: keyboard,
          );
          expect(find.text('Przyjmij'), findsOneWidget);
          expect(tester.takeException(), isNull);

          await tester.ensureVisible(find.text('Przyjmij'));
          await tester.tap(find.text('Przyjmij'));
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.text('Nawiguj'), findsOneWidget);
          expect(find.textContaining(expiredOc), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('Driver work: 409 from the backend is shown as it is', () {
    const message = 'Polisa OC wygasła. Dodaj nowy dokument, aby przyjmować kursy.';

    testWidgets('going online', (tester) async {
      final repo = FakeWorkRepository()..setOnlineError = conflict(message);
      await pumpWork(tester, repo, home: const Scaffold(body: WorkPanelScreen()));

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rozumiem, włącz'));
      await tester.pumpAndSettle();

      expect(find.text(message), findsOneWidget);
      expect(find.text('Jesteś offline'), findsOneWidget);
    });

    testWidgets('taking a reservation from the board', (tester) async {
      final records = FakeRecords()
        ..boardRides = [reservation('soon', DateTime.utc(2026, 11, 19, 8))]
        ..claimError = conflict(message);
      await pumpWork(
        tester,
        FakeWorkRepository(),
        records: records,
        home: const Scaffold(body: BoardScreen()),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Przyjmij'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Przyjmuję'));
      await tester.pumpAndSettle();

      expect(find.text(message), findsOneWidget);
      expect(records.calls, isEmpty);
    });
  });
}
