@Tags(['widget'])
library;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_driver/features/documents/my_documents_screen.dart';
import 'package:podwozka_driver/features/onboarding/data/document_picker.dart';
import 'package:podwozka_driver/features/onboarding/data/onboarding_repository.dart';
import 'package:podwozka_driver/features/onboarding/providers/onboarding_controller.dart';

import 'onboarding_fakes.dart';

const pendingNote = 'Nowy dokument czeka na akceptację. Do tego czasu obowiązuje dotychczasowy.';

DriverProfile approved(List<DriverDocument> docs) =>
    profile(status: DriverStatus.approved, documents: docs);

/// Four accepted documents; [oc] / [more] let a test change the policy.
List<DriverDocument> accepted({DateTime? ocExpiry, List<DriverDocument> more = const []}) => [
  doc(DocumentType.drivingLicense, DocumentStatus.accepted),
  doc(DocumentType.vehicleRegistration, DocumentStatus.accepted),
  doc(DocumentType.insuranceOc, DocumentStatus.accepted, expiresOn: ocExpiry),
  doc(DocumentType.driverPhoto, DocumentStatus.accepted),
  ...more,
];

Future<({FakeOnboardingRepository repo, FakePicker picker})> pumpDocuments(
  WidgetTester tester, {
  required DriverProfile profile,
  Size size = const Size(1080, 3000),
  double dpr = 2.625,
  double textScale = 1.0,
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = dpr;
  addTearDown(tester.view.reset);
  final repo = FakeOnboardingRepository()..current = profile;
  final picker = FakePicker();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        onboardingRepositoryProvider.overrideWithValue(repo),
        documentPickerProvider.overrideWithValue(picker),
        todayProvider.overrideWithValue(today),
      ],
      child: MaterialApp(
        theme: podwozkaTheme(Brightness.light),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const MyDocumentsScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (repo: repo, picker: picker);
}

Future<void> openMenu(WidgetTester tester, String label) async {
  final button = find.byTooltip('Dodaj zdjęcie: $label');
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

DioException conflict(String detail) => DioException(
  requestOptions: RequestOptions(),
  type: DioExceptionType.badResponse,
  response: Response(requestOptions: RequestOptions(), statusCode: 409, data: {'detail': detail}),
);

void main() {
  setUpAll(initPodwozkaFormatting);

  group('Driver „Moje dokumenty”', () {
    testWidgets('shows the document in force and a note about the replacement waiting', (
      tester,
    ) async {
      await pumpDocuments(
        tester,
        profile: approved(
          accepted(
            ocExpiry: DateTime(2027, 6, 1),
            more: [doc(DocumentType.insuranceOc, DocumentStatus.uploaded, minute: 5)],
          ),
        ),
      );

      expect(find.text('Polisa OC'), findsOneWidget);
      expect(find.textContaining('Zaakceptowany. Ważny do 1.06.2027'), findsOneWidget);
      expect(find.text(pendingNote), findsOneWidget);
      expect(find.text('Brakuje'), findsNothing);
    });

    testWidgets('a rejected replacement shows the reason and the old document stays in force', (
      tester,
    ) async {
      await pumpDocuments(
        tester,
        profile: approved(
          accepted(
            ocExpiry: DateTime(2027, 6, 1),
            more: [
              doc(
                DocumentType.insuranceOc,
                DocumentStatus.rejected,
                minute: 5,
                comment: 'Nieczytelne zdjęcie',
              ),
            ],
          ),
        ),
      );

      expect(find.text('Odrzucony: Nieczytelne zdjęcie'), findsOneWidget);
      expect(find.textContaining('Zaakceptowany. Ważny do 1.06.2027'), findsOneWidget);
      expect(find.text('Brakuje'), findsNothing);
      expect(find.text(pendingNote), findsNothing);
    });

    testWidgets('an expired document in force is flagged even with a replacement waiting', (
      tester,
    ) async {
      await pumpDocuments(
        tester,
        profile: approved(
          accepted(
            ocExpiry: DateTime(2026, 12, 9),
            more: [doc(DocumentType.insuranceOc, DocumentStatus.uploaded, minute: 5)],
          ),
        ),
      );

      expect(find.textContaining('Zaakceptowany. Termin minął'), findsOneWidget);
      expect(find.text(pendingNote), findsOneWidget);
    });

    testWidgets('the last valid day is not flagged as expired', (tester) async {
      await pumpDocuments(tester, profile: approved(accepted(ocExpiry: DateTime(2026, 12, 10))));

      expect(find.textContaining('Ważny do 10.12.2026'), findsOneWidget);
      expect(find.textContaining('Termin minął'), findsNothing);
    });

    testWidgets('replacing a document: same menu, date asked, new one waits, old stays', (
      tester,
    ) async {
      final (:repo, :picker) = await pumpDocuments(
        tester,
        profile: approved(accepted(ocExpiry: DateTime(2027, 6, 1))),
      );
      repo.current = approved(accepted(ocExpiry: DateTime(2027, 6, 1)));

      await openMenu(tester, 'Polisa OC');
      expect(find.text('Wybierz plik PDF'), findsOneWidget);
      await tester.tap(find.text('Zrób zdjęcie'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      expect(picker.sources, [PickSource.camera]);
      expect(repo.uploads.single.$1, DocumentType.insuranceOc);
      expect(repo.expiries.single, DateTime.utc(2026, 12, 10));
      expect(find.text(pendingNote), findsOneWidget);
      expect(find.textContaining('Zaakceptowany. Ważny do 1.06.2027'), findsOneWidget);
    });

    testWidgets('an API error of the upload is shown under the document', (tester) async {
      final (:repo, picker: _) = await pumpDocuments(
        tester,
        profile: approved(accepted(ocExpiry: DateTime(2027, 6, 1))),
      );
      repo.uploadError = conflict('Nie można dodać dokumentu.');

      await openMenu(tester, 'Polisa OC');
      await tester.tap(find.text('Zrób zdjęcie'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      expect(find.text('Nie można dodać dokumentu.'), findsOneWidget);
      expect(find.text(pendingNote), findsNothing);
    });

    testWidgets('pull to refresh loads the admin decision', (tester) async {
      final (:repo, picker: _) = await pumpDocuments(
        tester,
        profile: approved(
          accepted(
            ocExpiry: DateTime(2027, 6, 1),
            more: [doc(DocumentType.insuranceOc, DocumentStatus.uploaded, minute: 5)],
          ),
        ),
      );
      expect(find.text(pendingNote), findsOneWidget);

      repo.current = approved(
        accepted(
          ocExpiry: DateTime(2027, 6, 1),
          more: [
            doc(DocumentType.insuranceOc, DocumentStatus.rejected, minute: 5, comment: 'Zła data'),
          ],
        ),
      );
      await tester.fling(find.byType(SingleChildScrollView).first, const Offset(0, 400), 1000);
      await tester.pumpAndSettle();

      expect(find.text(pendingNote), findsNothing);
      expect(find.text('Odrzucony: Zła data'), findsOneWidget);
    });

    testWidgets('fits a 320x568 phone with text scale 1.3 (everything at once)', (tester) async {
      await pumpDocuments(
        tester,
        size: const Size(320, 568),
        dpr: 1,
        textScale: 1.3,
        profile: approved(
          accepted(
            ocExpiry: DateTime(2026, 12, 9),
            more: [
              doc(DocumentType.insuranceOc, DocumentStatus.uploaded, minute: 5),
              doc(
                DocumentType.drivingLicense,
                DocumentStatus.rejected,
                minute: 5,
                comment:
                    'Zdjęcie jest bardzo nieczytelne, poproszę o nowe zdjęcie w lepszym świetle',
              ),
            ],
          ),
        ),
      );
      for (final label in ['Prawo jazdy', 'Dowód rejestracyjny', 'Polisa OC', 'Twoje zdjęcie']) {
        await tester.ensureVisible(find.byTooltip('Dodaj zdjęcie: $label'));
        expect(find.byTooltip('Dodaj zdjęcie: $label'), findsOneWidget);
      }

      expect(tester.takeException(), isNull);
    });
  });
}
