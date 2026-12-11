@Tags(['widget'])
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'fakes.dart';

const _poll = Duration(seconds: 20);

void main() {
  setUpAll(initPodwozkaFormatting);

  FakeAdminRepository repoWith(List<AdminDriver> drivers) =>
      FakeAdminRepository()..addDrivers(drivers);

  Finder rejectButtons() => find.widgetWithText(OutlinedButton, 'Odrzuć dokument');

  Future<void> openDriver(WidgetTester tester, String name) async {
    await tester.tap(find.text(name));
    await tester.pumpAndSettle();
  }

  group('Driver applications: „W przygotowaniu” filter', () {
    testWidgets('shows drafts with their documents before the application is sent', (tester) async {
      final repo = await pumpAdminApp(
        tester,
        signedIn: tokensWith(),
        repository: repoWith([
          aDriver(name: 'Ewa Szkic', status: DriverStatus.draft),
          aDriver(userId: 'd2', name: 'Piotr Oczekujący'),
        ]),
      );
      expect(find.text('Ewa Szkic'), findsNothing);

      await tester.tap(find.text('W przygotowaniu'));
      await tester.pumpAndSettle();
      expect(repo.calls, contains('drivers:draft'));
      expect(find.text('Ewa Szkic'), findsOneWidget);
      expect(find.text('Piotr Oczekujący'), findsNothing);

      await openDriver(tester, 'Ewa Szkic');
      expect(find.text('Prawo jazdy'), findsOneWidget);
      expect(find.text('Szkic'), findsWidgets);
      expect(rejectButtons(), findsNothing, reason: 'nothing was submitted yet');
    });
  });

  group('Driver applications: automatic refresh', () {
    testWidgets('list and open details refresh every 20 s without losing the selection', (
      tester,
    ) async {
      final repo = await pumpAdminApp(
        tester,
        signedIn: tokensWith(),
        repository: repoWith([aDriver()]),
      );
      await openDriver(tester, 'Piotr Nowak');
      final listCalls = repo.calls.where((c) => c.startsWith('drivers:')).length;
      final detailCalls = repo.calls.where((c) => c == 'driver:d1').length;
      expect(find.text('Prawo jazdy'), findsOneWidget);

      // Between the polls nothing is requested.
      await tester.pump(_poll - const Duration(seconds: 5));
      expect(repo.calls.where((c) => c.startsWith('drivers:')).length, listCalls);

      // A new application and a new document arrive meanwhile.
      repo
        ..addDrivers([aDriver(userId: 'd2', name: 'Ewa Nowa')])
        ..addDrivers([
          aDriver(
            documents: [
              aDocument(),
              aDocument(id: 'doc9', type: DocumentType.insuranceOc),
            ],
          ),
        ]);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      expect(repo.calls.where((c) => c.startsWith('drivers:')).length, listCalls + 1);
      expect(repo.calls.where((c) => c == 'driver:d1').length, detailCalls + 1);
      expect(find.text('Ewa Nowa'), findsOneWidget);
      expect(find.text('Polisa OC'), findsOneWidget, reason: 'new document in the open details');
      expect(find.widgetWithText(ListTile, 'Piotr Nowak'), findsOneWidget);
      expect(
        tester.widget<ListTile>(find.widgetWithText(ListTile, 'Piotr Nowak')).selected,
        isTrue,
        reason: 'selection kept',
      );

      // And again after the next 20 s.
      await tester.pump(_poll);
      await tester.pumpAndSettle();
      expect(repo.calls.where((c) => c.startsWith('drivers:')).length, listCalls + 2);
    });

    testWidgets('a slow refresh does not blink: the old list stays, no spinner', (tester) async {
      final repo = await pumpAdminApp(
        tester,
        signedIn: tokensWith(),
        repository: repoWith([aDriver()]),
      );
      await openDriver(tester, 'Piotr Nowak');

      repo.driversGate = Completer<void>();
      await tester.pump(_poll);
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.widgetWithText(ListTile, 'Piotr Nowak'), findsOneWidget);
      expect(find.text('Prawo jazdy'), findsOneWidget);

      repo.addDrivers([aDriver(userId: 'd2', name: 'Ewa Nowa')]);
      repo.driversGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Ewa Nowa'), findsOneWidget);
    });

    testWidgets('a refresh failure keeps the data on screen', (tester) async {
      final repo = await pumpAdminApp(
        tester,
        signedIn: tokensWith(),
        repository: repoWith([aDriver()]),
      );
      repo.failNext = apiError(503, {'detail': 'Chwilowa awaria'});
      await tester.pump(_poll);
      await tester.pumpAndSettle();

      expect(find.widgetWithText(ListTile, 'Piotr Nowak'), findsOneWidget);
    });

    testWidgets('an open reason dialog and its text survive a refresh', (tester) async {
      await pumpAdminApp(tester, signedIn: tokensWith(), repository: repoWith([aDriver()]));
      await openDriver(tester, 'Piotr Nowak');

      await tester.tap(rejectButtons().first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'Nieostre zdjęcie');
      await tester.pump(_poll);
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Nieostre zdjęcie'), findsOneWidget);
    });

    testWidgets('the „Odśwież” button reloads immediately', (tester) async {
      final repo = await pumpAdminApp(
        tester,
        signedIn: tokensWith(),
        repository: repoWith([aDriver()]),
      );
      await openDriver(tester, 'Piotr Nowak');
      final before = repo.calls.where((c) => c.startsWith('drivers:')).length;
      final detailBefore = repo.calls.where((c) => c == 'driver:d1').length;

      await tester.tap(find.byTooltip('Odśwież'));
      await tester.pumpAndSettle();

      expect(repo.calls.where((c) => c.startsWith('drivers:')).length, before + 1);
      expect(repo.calls.where((c) => c == 'driver:d1').length, detailBefore + 1);
    });

    testWidgets('the timer is cancelled when the screen is left', (tester) async {
      final repo = await pumpAdminApp(
        tester,
        signedIn: tokensWith(),
        repository: repoWith([aDriver()]),
      );
      await tester.tap(find.text('Kursy'));
      await tester.pumpAndSettle();
      final before = repo.calls.where((c) => c.startsWith('drivers:')).length;

      await tester.pump(_poll * 3);
      await tester.pumpAndSettle();

      expect(repo.calls.where((c) => c.startsWith('drivers:')).length, before);
    });
  });

  group('Driver applications: rejecting a document', () {
    AdminDriver pendingWithDocs() => aDriver(
      documents: [
        aDocument(),
        aDocument(id: 'doc2', type: DocumentType.insuranceOc),
        aDocument(
          id: 'doc3',
          type: DocumentType.driverPhoto,
          status: DocumentStatus.awaitingUpload,
        ),
      ],
    );

    testWidgets('the button is on every uploaded document of a pending application', (
      tester,
    ) async {
      await pumpAdminApp(tester, signedIn: tokensWith(), repository: repoWith([pendingWithDocs()]));
      await openDriver(tester, 'Piotr Nowak');

      expect(rejectButtons(), findsNWidgets(2), reason: 'not on the file that was never sent');
    });

    testWidgets('no button on the documents in force of approved or suspended drivers', (
      tester,
    ) async {
      await pumpAdminApp(
        tester,
        signedIn: tokensWith(),
        repository: repoWith([
          aDriver(
            status: DriverStatus.approved,
            documents: [aDocument(status: DocumentStatus.accepted)],
          ),
        ]),
      );
      await tester.tap(find.text('Zatwierdzeni'));
      await tester.pumpAndSettle();
      await openDriver(tester, 'Piotr Nowak');

      expect(find.text('Prawo jazdy'), findsOneWidget);
      expect(rejectButtons(), findsNothing);
    });

    testWidgets('a reason is required; cancelling sends nothing', (tester) async {
      final repo = await pumpAdminApp(
        tester,
        signedIn: tokensWith(),
        repository: repoWith([pendingWithDocs()]),
      );
      await openDriver(tester, 'Piotr Nowak');

      await tester.tap(rejectButtons().first);
      await tester.pumpAndSettle();
      expect(find.textContaining('Odrzucić dokument'), findsOneWidget);
      await tester.tap(find.text('Anuluj'));
      await tester.pumpAndSettle();
      expect(repo.calls.where((c) => c.startsWith('rejectDocument')), isEmpty);

      await tester.tap(rejectButtons().first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), ' ab ');
      await tester.tap(find.widgetWithText(FilledButton, 'Odrzuć dokument'));
      await tester.pumpAndSettle();
      expect(find.text('Podaj powód (co najmniej 3 znaki).'), findsOneWidget);
      expect(repo.calls.where((c) => c.startsWith('rejectDocument')), isEmpty);
    });

    testWidgets('the reason is sent, shown on the card, and a second document can follow', (
      tester,
    ) async {
      final repo = await pumpAdminApp(
        tester,
        signedIn: tokensWith(),
        repository: repoWith([pendingWithDocs()]),
      );
      await openDriver(tester, 'Piotr Nowak');

      await tester.tap(rejectButtons().first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), '  Nieczytelne zdjęcie ');
      await tester.tap(find.widgetWithText(FilledButton, 'Odrzuć dokument'));
      await tester.pumpAndSettle();

      expect(repo.calls, contains('rejectDocument:d1:doc1:Nieczytelne zdjęcie'));
      expect(find.text('Dokument odrzucony.'), findsOneWidget);
      expect(find.text('Powód: Nieczytelne zdjęcie'), findsOneWidget);
      // The application is rejected now but the other document can still be judged.
      expect(rejectButtons(), findsOneWidget);

      await tester.ensureVisible(rejectButtons());
      await tester.pumpAndSettle();
      await tester.tap(rejectButtons());
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'Polisa przeterminowana');
      await tester.tap(find.widgetWithText(FilledButton, 'Odrzuć dokument'));
      await tester.pumpAndSettle();

      expect(repo.calls, contains('rejectDocument:d1:doc2:Polisa przeterminowana'));
      expect(find.text('Powód: Polisa przeterminowana'), findsOneWidget);
      expect(find.text('Powód: Nieczytelne zdjęcie'), findsOneWidget);
      expect(rejectButtons(), findsNothing);
    });

    testWidgets('an API error is shown in Polish and the button works again', (tester) async {
      final repo = await pumpAdminApp(
        tester,
        signedIn: tokensWith(),
        repository: repoWith([pendingWithDocs()]),
      );
      await openDriver(tester, 'Piotr Nowak');

      repo.failNext = apiError(409, {'detail': 'Odrzucić można tylko bieżący, wysłany dokument'});
      await tester.tap(rejectButtons().first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'Zły dokument');
      await tester.tap(find.widgetWithText(FilledButton, 'Odrzuć dokument'));
      await tester.pumpAndSettle();

      expect(find.text('Odrzucić można tylko bieżący, wysłany dokument'), findsOneWidget);
      expect(find.textContaining('Powód: Zły dokument'), findsNothing);
      expect(
        tester.widget<OutlinedButton>(rejectButtons().first).onPressed,
        isNotNull,
        reason: 'not stuck busy',
      );
    });

    testWidgets(
      'a rejected application keeps the button on documents still waiting for a decision',
      (tester) async {
        await pumpAdminApp(
          tester,
          signedIn: tokensWith(),
          repository: repoWith([
            aDriver(
              status: DriverStatus.rejected,
              documents: [
                aDocument(status: DocumentStatus.rejected, comment: 'Nieostre'),
                aDocument(id: 'doc2', type: DocumentType.insuranceOc),
              ],
            ),
          ]),
        );
        await tester.tap(find.text('Odrzuceni'));
        await tester.pumpAndSettle();
        await openDriver(tester, 'Piotr Nowak');

        expect(find.text('Powód: Nieostre'), findsOneWidget);
        expect(rejectButtons(), findsOneWidget);
      },
    );
  });

  group('Driver applications: expiry marks on the cards', () {
    testWidgets('shows invalid / expiring / valid / missing marks by the pinned today', (
      tester,
    ) async {
      await pumpAdminApp(
        tester,
        signedIn: tokensWith(),
        repository: repoWith([
          aDriver(
            documents: [
              aDocument(expiresOn: DateTime.utc(2026, 12, 9)),
              aDocument(
                id: 'doc2',
                type: DocumentType.insuranceOc,
                expiresOn: DateTime.utc(2026, 12, 20),
              ),
              aDocument(
                id: 'doc3',
                type: DocumentType.vehicleRegistration,
                expiresOn: DateTime.utc(2028, 1, 5),
              ),
              aDocument(id: 'doc4', type: DocumentType.driverPhoto, withoutExpiry: true),
            ],
          ),
        ]),
      );
      await openDriver(tester, 'Piotr Nowak');

      expect(find.text('Nieważny od 10.12.2026'), findsOneWidget);
      expect(find.text('Wygasa za 10 dni'), findsOneWidget);
      expect(find.text('Ważny do 5.01.2028'), findsOneWidget);
      expect(find.textContaining('Brak daty'), findsNothing, reason: 'a photo needs no date');
    });

    testWidgets('OC without a date is flagged', (tester) async {
      await pumpAdminApp(
        tester,
        signedIn: tokensWith(),
        repository: repoWith([
          aDriver(documents: [aDocument(type: DocumentType.insuranceOc, withoutExpiry: true)]),
        ]),
      );
      await openDriver(tester, 'Piotr Nowak');

      expect(find.text('Brak daty ważności'), findsOneWidget);
    });

    testWidgets('the pinned today moves the marks', (tester) async {
      await pumpAdminApp(
        tester,
        signedIn: tokensWith(),
        today: DateTime(2030, 5, 2),
        repository: repoWith([aDriver()]),
      );
      await openDriver(tester, 'Piotr Nowak');

      expect(find.text('Nieważny od 2.05.2030'), findsOneWidget);
    });
  });

  group('Driver applications: previews stay inside the panel', () {
    testWidgets('a PDF opens in a dialog with the preview widget, image too', (tester) async {
      await pumpAdminApp(
        tester,
        signedIn: tokensWith(),
        repository: repoWith([
          aDriver(
            documents: [
              aDocument(),
              aDocument(id: 'doc2', type: DocumentType.insuranceOc, contentType: 'application/pdf'),
            ],
          ),
        ]),
      );
      await openDriver(tester, 'Piotr Nowak');

      await tester.tap(find.text('Podgląd PDF'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byType(AlertDialog), matching: find.text('Polisa OC')),
        findsOneWidget,
      );
      expect(find.textContaining('PODGLĄD PDF'), findsOneWidget);
      expect(find.text('Zamknij'), findsOneWidget);
      await tester.tap(find.text('Zamknij'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });

    test('the panel contains no code that opens an external page or a new tab', () {
      final sources = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));
      for (final file in sources) {
        final text = file.readAsStringSync();
        expect(text, isNot(contains('url_launcher')), reason: file.path);
        expect(text, isNot(contains('launchUrl')), reason: file.path);
        expect(text, isNot(contains('_blank')), reason: file.path);
        expect(text, isNot(contains('window.open')), reason: file.path);
      }
      expect(File('pubspec.yaml').readAsStringSync(), isNot(contains('url_launcher')));
    });
  });
}
