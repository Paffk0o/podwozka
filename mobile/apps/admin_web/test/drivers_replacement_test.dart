@Tags(['widget'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_admin/features/drivers/drivers_providers.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'fakes.dart';

const _poll = Duration(seconds: 20);

/// Approved driver: the policy in force (`oc-old`) and a replacement waiting (`oc-new`).
AdminDriver withReplacement({
  String userId = 'd1',
  String name = 'Piotr Nowak',
  DriverStatus status = DriverStatus.approved,
}) => aDriver(
  userId: userId,
  name: name,
  status: status,
  documents: [
    aDocument(id: 'lic', status: DocumentStatus.accepted),
    aDocument(id: 'oc-old', type: DocumentType.insuranceOc, status: DocumentStatus.accepted),
    aDocument(id: 'oc-new', type: DocumentType.insuranceOc),
  ],
);

void main() {
  setUpAll(initPodwozkaFormatting);

  Finder accept() => find.widgetWithText(FilledButton, 'Zaakceptuj');
  Finder reject() => find.widgetWithText(OutlinedButton, 'Odrzuć dokument');

  Future<FakeAdminRepository> pumpReview(
    WidgetTester tester,
    List<AdminDriver> drivers, {
    bool openReviewFilter = true,
  }) async {
    final repo = await pumpAdminApp(
      tester,
      signedIn: tokensWith(),
      repository: FakeAdminRepository()..addDrivers(drivers),
    );
    if (openReviewFilter) {
      await tester.tap(find.textContaining('Dokumenty do sprawdzenia'));
      await tester.pumpAndSettle();
    }
    return repo;
  }

  /// The details are a long list: scroll the button into view first.
  Future<void> press(WidgetTester tester, Finder button) async {
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, String name) async {
    await tester.tap(find.text(name));
    await tester.pumpAndSettle();
  }

  Future<void> reasonDialog(WidgetTester tester, String reason, String action) async {
    await tester.enterText(find.byType(TextFormField), reason);
    await tester.tap(find.widgetWithText(FilledButton, action));
    await tester.pumpAndSettle();
  }

  group('Driver documents to review: filter with a counter', () {
    testWidgets('the chip shows the total from the API and the list holds only those drivers', (
      tester,
    ) async {
      final repo = await pumpReview(tester, [
        withReplacement(),
        aDriver(
          userId: 'd2',
          name: 'Ewa Spokojna',
          status: DriverStatus.approved,
          documents: [aDocument(status: DocumentStatus.accepted)],
        ),
        aDriver(userId: 'd3', name: 'Jan Oczekujący'),
      ], openReviewFilter: false);

      expect(find.text('Dokumenty do sprawdzenia (1)'), findsOneWidget);
      await tester.tap(find.textContaining('Dokumenty do sprawdzenia'));
      await tester.pumpAndSettle();

      expect(repo.calls, contains('drivers:review'));
      expect(find.text('Piotr Nowak'), findsOneWidget);
      expect(find.text('Ewa Spokojna'), findsNothing);
      expect(find.text('Jan Oczekujący'), findsNothing, reason: 'the status filter is off');
      expect(
        tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Oczekujące')).selected,
        isFalse,
      );

      // Back to a status filter.
      await tester.tap(find.text('Zatwierdzeni'));
      await tester.pumpAndSettle();
      expect(find.text('Ewa Spokojna'), findsOneWidget);
    });

    testWidgets('nothing waiting: counter 0 and an empty list', (tester) async {
      await pumpReview(tester, [aDriver()]);

      expect(find.text('Dokumenty do sprawdzenia (0)'), findsOneWidget);
      expect(find.text('Brak dokumentów do sprawdzenia.'), findsOneWidget);
    });

    testWidgets('the 20 s refresh updates the counter and the filtered list', (tester) async {
      final repo = await pumpReview(tester, [aDriver()]);
      expect(find.text('Dokumenty do sprawdzenia (0)'), findsOneWidget);

      repo.addDrivers([withReplacement()]);
      await tester.pump(_poll + const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(find.text('Dokumenty do sprawdzenia (1)'), findsOneWidget);
      expect(find.text('Piotr Nowak'), findsOneWidget);
    });
  });

  group('Driver documents to review: replacement of an approved driver', () {
    testWidgets('two documents of one type are told apart; only the new one has buttons', (
      tester,
    ) async {
      await pumpReview(tester, [withReplacement()]);
      await open(tester, 'Piotr Nowak');

      expect(find.text('Obowiązujący'), findsOneWidget);
      expect(find.text('Nowy, do sprawdzenia'), findsOneWidget);
      expect(find.text('Polisa OC'), findsNWidgets(2));
      expect(accept(), findsOneWidget);
      expect(reject(), findsOneWidget);
      // The documents of one type sit next to each other, the one in force first.
      final inForce = tester.getTopLeft(find.text('Obowiązujący'));
      final waiting = tester.getTopLeft(find.text('Nowy, do sprawdzenia'));
      expect(inForce.dy == waiting.dy ? inForce.dx < waiting.dx : inForce.dy < waiting.dy, isTrue);
    });

    testWidgets('a suspended driver gets the same buttons', (tester) async {
      await pumpReview(tester, [withReplacement(status: DriverStatus.suspended)]);
      await open(tester, 'Piotr Nowak');

      expect(accept(), findsOneWidget);
      expect(reject(), findsOneWidget);
    });

    testWidgets('an application (pending) keeps its behaviour: reject only, no „Zaakceptuj”', (
      tester,
    ) async {
      await pumpAdminApp(
        tester,
        signedIn: tokensWith(),
        repository: FakeAdminRepository()..addDrivers([aDriver()]),
      );
      await open(tester, 'Piotr Nowak');

      expect(reject(), findsOneWidget);
      expect(accept(), findsNothing);
      expect(find.text('Nowy, do sprawdzenia'), findsNothing);
      expect(find.text('Obowiązujący'), findsNothing);
    });

    testWidgets('accepting makes it the document in force; details, list and counter refresh', (
      tester,
    ) async {
      final repo = await pumpReview(tester, [withReplacement()]);
      await open(tester, 'Piotr Nowak');
      final listCalls = repo.calls.where((c) => c == 'drivers:review').length;

      await press(tester, accept());
      await tester.pumpAndSettle();

      expect(repo.calls, contains('acceptDocument:d1:oc-new'));
      expect(find.text('Dokument zaakceptowany.'), findsOneWidget);
      expect(find.text('Nowy, do sprawdzenia'), findsNothing);
      expect(find.text('Obowiązujący'), findsNothing);
      expect(find.text('Polisa OC'), findsOneWidget);
      expect(accept(), findsNothing);
      expect(reject(), findsNothing);
      expect(repo.calls.where((c) => c == 'drivers:review').length, greaterThan(listCalls));
      expect(find.text('Dokumenty do sprawdzenia (0)'), findsOneWidget);
      expect(find.text('Brak dokumentów do sprawdzenia.'), findsOneWidget);
    });

    testWidgets('rejecting needs a reason, keeps the driver approved and shows the reason', (
      tester,
    ) async {
      final repo = await pumpReview(tester, [withReplacement()]);
      await open(tester, 'Piotr Nowak');

      await press(tester, reject());
      await tester.pumpAndSettle();
      await reasonDialog(tester, 'ab', 'Odrzuć dokument');
      expect(find.text('Podaj powód (co najmniej 3 znaki).'), findsOneWidget);
      expect(repo.calls.where((c) => c.startsWith('rejectDocument')), isEmpty);

      await reasonDialog(tester, ' Polisa nieczytelna ', 'Odrzuć dokument');

      expect(repo.calls, contains('rejectDocument:d1:oc-new:Polisa nieczytelna'));
      expect(find.text('Dokument odrzucony.'), findsOneWidget);
      expect(find.text('Powód: Polisa nieczytelna'), findsOneWidget);
      expect(
        find.text('Zatwierdzony', skipOffstage: false),
        findsWidgets,
        reason: 'the driver stays approved',
      );
      expect(accept(), findsNothing);
      expect(reject(), findsNothing);
      expect(find.text('Nowy, do sprawdzenia'), findsNothing);
    });

    testWidgets('an API error is shown as sent by the backend and the buttons work again', (
      tester,
    ) async {
      final repo = await pumpReview(tester, [withReplacement()]);
      await open(tester, 'Piotr Nowak');

      repo.failNext = apiError(409, {'detail': 'Ten dokument został już rozpatrzony.'});
      await press(tester, accept());
      await tester.pumpAndSettle();

      expect(find.text('Ten dokument został już rozpatrzony.'), findsOneWidget);
      expect(tester.widget<FilledButton>(accept()).onPressed, isNotNull);
      expect(find.text('Nowy, do sprawdzenia'), findsOneWidget);

      await tester.pump(const Duration(seconds: 5)); // the error snackbar goes away
      await press(tester, accept());
      expect(find.text('Dokument zaakceptowany.'), findsOneWidget);
    });

    testWidgets('a rejection error leaves the document waiting', (tester) async {
      final repo = await pumpReview(tester, [withReplacement()]);
      await open(tester, 'Piotr Nowak');

      repo.failNext = apiError(500, null);
      await press(tester, reject());
      await tester.pumpAndSettle();
      await reasonDialog(tester, 'Zła data ważności', 'Odrzuć dokument');

      expect(find.text('Problem po stronie serwera. Spróbuj za chwilę.'), findsOneWidget);
      expect(find.text('Nowy, do sprawdzenia'), findsOneWidget);
    });
  });

  group('Driver documents to review: rules', () {
    test('„Zaakceptuj” only for an uploaded document of an approved or suspended driver', () {
      for (final status in DriverStatus.values) {
        final judged = status == DriverStatus.approved || status == DriverStatus.suspended;
        expect(canAcceptDocument(status, DocumentStatus.uploaded), judged, reason: '$status');
        expect(canAcceptDocument(status, DocumentStatus.accepted), isFalse);
        expect(canAcceptDocument(status, DocumentStatus.rejected), isFalse);
        expect(canAcceptDocument(status, DocumentStatus.awaitingUpload), isFalse);
      }
    });

    test('rejecting: applications as before, replacements of approved drivers added', () {
      expect(canRejectAnyDocument(DriverStatus.pending, DocumentStatus.accepted), isTrue);
      expect(canRejectAnyDocument(DriverStatus.approved, DocumentStatus.uploaded), isTrue);
      expect(canRejectAnyDocument(DriverStatus.suspended, DocumentStatus.uploaded), isTrue);
      expect(canRejectAnyDocument(DriverStatus.approved, DocumentStatus.accepted), isFalse);
      expect(canRejectAnyDocument(DriverStatus.approved, DocumentStatus.rejected), isFalse);
      expect(canRejectAnyDocument(DriverStatus.draft, DocumentStatus.uploaded), isFalse);
    });

    test('role labels appear only next to a waiting replacement of an approved driver', () {
      final driver = withReplacement();
      final labels = {for (final d in driver.documents) d.id: documentRoleLabel(driver, d)};
      expect(labels, {'lic': null, 'oc-old': 'Obowiązujący', 'oc-new': 'Nowy, do sprawdzenia'});

      final settled = aDriver(
        status: DriverStatus.approved,
        documents: [aDocument(status: DocumentStatus.accepted)],
      );
      expect(documentRoleLabel(settled, settled.documents.single), isNull);

      final application = aDriver(
        documents: [
          aDocument(),
          aDocument(id: 'x'),
        ],
      );
      expect(application.documents.map((d) => documentRoleLabel(application, d)), [null, null]);

      final rejected = aDriver(
        status: DriverStatus.approved,
        documents: [
          aDocument(status: DocumentStatus.accepted),
          aDocument(id: 'r', status: DocumentStatus.rejected, comment: 'Zły'),
        ],
      );
      expect(rejected.documents.map((d) => documentRoleLabel(rejected, d)), [null, null]);
    });

    test('documents of one type are grouped, the one in force first; applications keep order', () {
      final driver = aDriver(
        status: DriverStatus.approved,
        documents: [
          aDocument(id: 'oc-new', type: DocumentType.insuranceOc),
          aDocument(id: 'lic', status: DocumentStatus.accepted),
          aDocument(id: 'oc-old', type: DocumentType.insuranceOc, status: DocumentStatus.accepted),
        ],
      );
      expect(orderedDocuments(driver).map((d) => d.id), ['lic', 'oc-old', 'oc-new']);

      final application = aDriver(
        documents: [
          aDocument(id: 'b', type: DocumentType.insuranceOc),
          aDocument(id: 'a'),
        ],
      );
      expect(orderedDocuments(application).map((d) => d.id), ['b', 'a']);
    });
  });
}
