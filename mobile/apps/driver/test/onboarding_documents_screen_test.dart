@Tags(['widget'])
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_driver/features/onboarding/data/document_picker.dart';
import 'package:podwozka_driver/features/onboarding/data/onboarding_repository.dart';
import 'package:podwozka_driver/features/onboarding/providers/onboarding_controller.dart';
import 'package:podwozka_driver/features/onboarding/ui/onboarding_screen.dart';

import 'onboarding_fakes.dart';

Future<({FakeOnboardingRepository repo, FakePicker picker})> pumpScreen(
  WidgetTester tester, {
  required DriverProfile profile,
}) async {
  tester.view
    ..physicalSize = const Size(1080, 3000)
    ..devicePixelRatio = 2.625;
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
      child: MaterialApp(theme: podwozkaTheme(Brightness.light), home: const OnboardingScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return (repo: repo, picker: picker);
}

Future<void> openMenu(WidgetTester tester, String documentLabel) async {
  final button = find.byTooltip('Dodaj zdjęcie: $documentLabel');
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

Future<void> choose(WidgetTester tester, String item) async {
  await tester.tap(find.text(item));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(initPodwozkaFormatting);

  group('Driver onboarding: document dates, PDF and rejected documents', () {
    testWidgets('the menu offers a PDF for documents but not for the driver photo', (tester) async {
      await pumpScreen(tester, profile: profile());

      await openMenu(tester, 'Polisa OC');
      expect(find.text('Wybierz plik PDF'), findsOneWidget);
      expect(find.text('Zrób zdjęcie'), findsOneWidget);
      expect(find.text('Wybierz z galerii'), findsOneWidget);
      await tester.tapAt(const Offset(5, 5)); // dismiss the menu
      await tester.pumpAndSettle();

      await openMenu(tester, 'Twoje zdjęcie');
      expect(find.text('Wybierz plik PDF'), findsNothing);
    });

    testWidgets('OC: cancelling the date picker sends nothing, confirming sends the date', (
      tester,
    ) async {
      final (:repo, :picker) = await pumpScreen(tester, profile: profile());

      await openMenu(tester, 'Polisa OC');
      await choose(tester, 'Zrób zdjęcie');
      expect(find.text('Data ważności polisy OC'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(picker.sources, isEmpty);
      expect(repo.uploads, isEmpty);

      await openMenu(tester, 'Polisa OC');
      await choose(tester, 'Zrób zdjęcie');
      await tester.tap(find.text('OK')); // initial date = today, the earliest allowed
      await tester.pumpAndSettle();

      expect(repo.uploads.single.$1, DocumentType.insuranceOc);
      expect(repo.expiries.single, DateTime.utc(2026, 12, 10));
      expect(find.textContaining('Ważny do 10.12.2026'), findsOneWidget);
    });

    testWidgets('OC: days before today cannot be chosen', (tester) async {
      final (:repo, picker: _) = await pumpScreen(tester, profile: profile());

      await openMenu(tester, 'Polisa OC');
      await choose(tester, 'Zrób zdjęcie');
      await tester.tap(find.text('9').first); // yesterday: disabled, the selection stays on today
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      expect(repo.expiries.single, DateTime.utc(2026, 12, 10));
    });

    testWidgets('driving licence: „Bezterminowe” uploads without a date', (tester) async {
      final (:repo, :picker) = await pumpScreen(tester, profile: profile());

      await openMenu(tester, 'Prawo jazdy');
      await choose(tester, 'Wybierz z galerii');
      expect(find.text('Data ważności prawa jazdy'), findsOneWidget);
      await tester.tap(find.text('Bezterminowe'));
      await tester.pumpAndSettle();

      expect(picker.sources, [PickSource.gallery]);
      expect(repo.uploads.single.$1, DocumentType.drivingLicense);
      expect(repo.expiries.single, isNull);
      expect(find.textContaining('Bezterminowe'), findsOneWidget);
    });

    testWidgets('driving licence: cancelling the dialog sends nothing, a chosen date is sent', (
      tester,
    ) async {
      final (:repo, :picker) = await pumpScreen(tester, profile: profile());

      await openMenu(tester, 'Prawo jazdy');
      await choose(tester, 'Zrób zdjęcie');
      await tester.tap(find.text('Anuluj'));
      await tester.pumpAndSettle();
      expect(picker.sources, isEmpty);

      await openMenu(tester, 'Prawo jazdy');
      await choose(tester, 'Zrób zdjęcie');
      await tester.tap(find.text('Wybierz datę'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel')); // backing out of the date picker too
      await tester.pumpAndSettle();
      expect(picker.sources, isEmpty);
      expect(repo.uploads, isEmpty);

      await openMenu(tester, 'Prawo jazdy');
      await choose(tester, 'Zrób zdjęcie');
      await tester.tap(find.text('Wybierz datę'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(repo.expiries.single, DateTime.utc(2026, 12, 10));
    });

    testWidgets('registration certificate: no date is asked for', (tester) async {
      final (:repo, picker: _) = await pumpScreen(tester, profile: profile());

      await openMenu(tester, 'Dowód rejestracyjny');
      await choose(tester, 'Zrób zdjęcie');

      expect(find.text('OK'), findsNothing);
      expect(repo.uploads.single.$1, DocumentType.vehicleRegistration);
      expect(repo.expiries.single, isNull);
    });

    testWidgets('a PDF is uploaded; a fake PDF and an oversized file get a Polish message', (
      tester,
    ) async {
      final (:repo, :picker) = await pumpScreen(tester, profile: profile());

      picker.next = PickedDocument(
        bytes: Uint8List.fromList([0x25, 0x50, 0x44, 0x46, 1, 2]),
        contentType: pdfContentType,
      );
      await openMenu(tester, 'Dowód rejestracyjny');
      await choose(tester, 'Wybierz plik PDF');
      expect(repo.uploads.single, (DocumentType.vehicleRegistration, 6, 'application/pdf'));

      picker.next = PickedDocument(bytes: Uint8List(20), contentType: pdfContentType);
      await openMenu(tester, 'Dowód rejestracyjny');
      await choose(tester, 'Wybierz plik PDF');
      expect(find.text('To nie jest prawidłowy plik PDF.'), findsOneWidget);
      expect(repo.uploads, hasLength(1));

      picker.error = const InvalidDocumentException(
        'Plik jest za duży. Maksymalny rozmiar to 10 MB.',
      );
      await openMenu(tester, 'Dowód rejestracyjny');
      await choose(tester, 'Wybierz plik PDF');
      expect(find.textContaining('10 MB'), findsOneWidget);
      expect(repo.uploads, hasLength(1));
    });

    testWidgets('tiles show „Ważny do …” and „Termin minął” by the pinned today', (tester) async {
      await pumpScreen(
        tester,
        profile: profile(
          documents: [
            doc(
              DocumentType.insuranceOc,
              DocumentStatus.uploaded,
              expiresOn: DateTime(2026, 12, 9),
            ),
            doc(
              DocumentType.drivingLicense,
              DocumentStatus.accepted,
              expiresOn: DateTime(2026, 12, 10),
            ),
          ],
        ),
      );

      expect(find.textContaining('Termin minął'), findsOneWidget);
      expect(find.textContaining('Zaakceptowany. Ważny do 10.12.2026'), findsOneWidget);
    });

    testWidgets('a rejected document shows the reason; replacing only it enables submitting', (
      tester,
    ) async {
      final (:repo, picker: _) = await pumpScreen(
        tester,
        profile: profile(
          status: DriverStatus.rejected,
          documents: [
            for (final t in requiredDocuments)
              doc(
                t,
                t == DocumentType.vehicleRegistration
                    ? DocumentStatus.rejected
                    : DocumentStatus.accepted,
                comment: t == DocumentType.vehicleRegistration ? 'Zdjęcie jest nieostre' : null,
                expiresOn: expiryRuleFor(t) == ExpiryRule.none ? null : DateTime(2027, 6, 1),
              ),
          ],
        ),
      );

      expect(find.textContaining('Powód: Zdjęcie jest nieostre'), findsOneWidget);
      final submit = find.widgetWithText(FilledButton, 'Wyślij wniosek');
      await tester.scrollUntilVisible(submit, 200, scrollable: find.byType(Scrollable).first);
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);

      await openMenu(tester, 'Dowód rejestracyjny');
      await choose(tester, 'Zrób zdjęcie');
      expect(repo.uploads.map((u) => u.$1), [DocumentType.vehicleRegistration]);
      expect(find.textContaining('Powód:'), findsNothing);

      await tester.ensureVisible(submit);
      expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(repo.submits, 1);
      expect(repo.saves, 0);
    });
  });
}
