import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_admin/features/drivers/drivers_providers.dart';
import 'package:podwozka_admin/ui/labels.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'fakes.dart';

void main() {
  setUpAll(initPodwozkaFormatting);

  test('allowed decisions follow the backend rules', () {
    expect(allowedDecisions(DriverStatus.pending), {DriverDecision.approve, DriverDecision.reject});
    expect(allowedDecisions(DriverStatus.approved), {DriverDecision.suspend});
    expect(allowedDecisions(DriverStatus.suspended), {DriverDecision.approve});
    expect(allowedDecisions(DriverStatus.rejected), isEmpty);
    expect(allowedDecisions(DriverStatus.draft), isEmpty);
  });

  test('every status, document and payment value has a Polish label', () {
    for (final s in DriverStatus.values) {
      expect(driverStatusLabel(s), isNotEmpty);
    }
    for (final t in DocumentType.values) {
      expect(documentTypeLabel(t), isNotEmpty);
    }
    for (final s in DocumentStatus.values) {
      expect(documentStatusLabel(s), isNotEmpty);
    }
    expect(paymentStatusLabel(PaymentStatus.authorized), 'Autoryzowana');
    expect(paymentStatusLabel(PaymentStatus.paid), 'Opłacona');
    expect(paymentStatusLabel(PaymentStatus.refunded), 'Zwrócona');
    expect(paymentStatusLabel(PaymentStatus.cancelled), 'Anulowana');
  });

  FakeAdminRepository repoWith() => FakeAdminRepository()
    ..addDrivers([
      aDriver(
        documents: [
          aDocument(),
          aDocument(id: 'doc2', type: DocumentType.insuranceOc, contentType: 'application/pdf'),
          aDocument(
            id: 'doc3',
            type: DocumentType.driverPhoto,
            status: DocumentStatus.awaitingUpload,
          ),
        ],
      ),
      aDriver(userId: 'd2', name: 'Ewa Kowalska'),
      aDriver(userId: 'd3', name: 'Jan Kierowca', status: DriverStatus.approved),
    ]);

  testWidgets('status filter lists only matching applications', (tester) async {
    final repo = await pumpAdminApp(tester, signedIn: tokensWith(), repository: repoWith());

    expect(find.text('Piotr Nowak'), findsOneWidget);
    expect(find.text('Ewa Kowalska'), findsOneWidget);
    expect(find.text('Jan Kierowca'), findsNothing);
    expect(find.textContaining('Gmina Wieliczka'), findsWidgets);

    await tester.tap(find.text('Zatwierdzeni'));
    await tester.pumpAndSettle();
    expect(find.text('Jan Kierowca'), findsOneWidget);
    expect(find.text('Piotr Nowak'), findsNothing);
    expect(repo.calls, contains('drivers:approved'));

    await tester.tap(find.text('Odrzuceni'));
    await tester.pumpAndSettle();
    expect(find.text('Brak wniosków o tym statusie.'), findsOneWidget);

    await tester.tap(find.text('Wszystkie'));
    await tester.pumpAndSettle();
    expect(find.text('Jan Kierowca'), findsOneWidget);
    expect(find.text('Piotr Nowak'), findsOneWidget);
    expect(repo.calls, contains('drivers:null'));
  });

  testWidgets('details show data, vehicle, region and document previews', (tester) async {
    final links = <Uri>[];
    final repo = await pumpAdminApp(
      tester,
      signedIn: tokensWith(),
      repository: repoWith(),
      openedLinks: links,
    );

    expect(find.text('Wybierz wniosek z listy.'), findsOneWidget);
    await tester.tap(find.text('Piotr Nowak'));
    await tester.pumpAndSettle();

    expect(find.text('kandydat@podwozka.test'), findsOneWidget);
    expect(find.text('+48600700800'), findsOneWidget);
    expect(find.text('Toyota Corolla, biały · KWI10001 · miejsc: 4'), findsOneWidget);
    expect(find.text('Prawo jazdy'), findsOneWidget);
    expect(find.text('Polisa OC'), findsOneWidget);
    expect(find.text('Plik nie został wysłany'), findsOneWidget);
    expect(repo.calls, containsAll(['documentUrl:doc1', 'documentUrl:doc2']));
    expect(repo.calls, isNot(contains('documentUrl:doc3')), reason: 'nothing to show yet');

    // Image → large preview dialog with a link to a new tab.
    await tester.tap(find.byType(Image).first);
    await tester.pumpAndSettle();
    expect(find.text('Otwórz w nowej karcie'), findsOneWidget);
    await tester.tap(find.text('Otwórz w nowej karcie'));
    await tester.tap(find.text('Zamknij'));
    await tester.pumpAndSettle();
    expect(links.single.path, endsWith('/doc1'));

    // PDF → opened in a new tab directly.
    await tester.tap(find.text('Otwórz plik w nowej karcie'));
    await tester.pumpAndSettle();
    expect(links.last.path, endsWith('/doc2'));
  });

  testWidgets('approve asks for confirmation, then refreshes list and details', (tester) async {
    final repo = await pumpAdminApp(tester, signedIn: tokensWith(), repository: repoWith());
    await tester.tap(find.text('Piotr Nowak'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Zatwierdź'));
    await tester.pumpAndSettle();
    expect(find.text('Zatwierdzić kierowcę?'), findsOneWidget);
    await tester.tap(find.text('Anuluj'));
    await tester.pumpAndSettle();
    expect(repo.calls, isNot(contains('approve:d1')));

    await tester.tap(find.widgetWithText(FilledButton, 'Zatwierdź'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Zatwierdź').last);
    await tester.pumpAndSettle();

    expect(repo.calls, contains('approve:d1'));
    expect(find.text('Kierowca zatwierdzony.'), findsOneWidget);
    // Gone from „Oczekujące”, details now show the approved driver with „Zawieś”.
    expect(find.widgetWithText(ListTile, 'Piotr Nowak'), findsNothing);
    expect(find.text('Zatwierdzony'), findsOneWidget);
    expect(find.text('Zawieś'), findsOneWidget);
  });

  testWidgets('reject requires a reason of at least 3 characters', (tester) async {
    final repo = await pumpAdminApp(tester, signedIn: tokensWith(), repository: repoWith());
    await tester.tap(find.text('Ewa Kowalska'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(OutlinedButton, 'Odrzuć'));
    await tester.pumpAndSettle();
    expect(find.text('Odrzucić wniosek?'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), ' a ');
    await tester.tap(find.widgetWithText(FilledButton, 'Odrzuć'));
    await tester.pumpAndSettle();
    expect(find.text('Podaj powód (co najmniej 3 znaki).'), findsOneWidget);
    expect(repo.calls.where((c) => c.startsWith('reject')), isEmpty);

    await tester.enterText(find.byType(TextFormField), '  Nieczytelne prawo jazdy ');
    await tester.tap(find.widgetWithText(FilledButton, 'Odrzuć'));
    await tester.pumpAndSettle();

    expect(repo.calls, contains('reject:d2:Nieczytelne prawo jazdy'));
    expect(find.text('Wniosek odrzucony.'), findsOneWidget);
    expect(find.text('Nieczytelne prawo jazdy'), findsOneWidget, reason: 'reason shown');
  });

  testWidgets('suspend an approved driver; cancelling the dialog does nothing', (tester) async {
    final repo = await pumpAdminApp(tester, signedIn: tokensWith(), repository: repoWith());
    await tester.tap(find.text('Zatwierdzeni'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Jan Kierowca'));
    await tester.pumpAndSettle();
    expect(find.text('Ocena'), findsOneWidget);

    await tester.tap(find.text('Zawieś'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Anuluj'));
    await tester.pumpAndSettle();
    expect(repo.calls.where((c) => c.startsWith('suspend')), isEmpty);

    await tester.tap(find.text('Zawieś'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Skargi pasażerów');
    await tester.tap(find.widgetWithText(FilledButton, 'Zawieś'));
    await tester.pumpAndSettle();

    expect(repo.calls, contains('suspend:d3:Skargi pasażerów'));
    expect(find.text('Kierowca zawieszony.'), findsOneWidget);
    // A suspended driver can be restored.
    expect(find.text('Przywróć'), findsOneWidget);
  });

  testWidgets('a refused decision shows the backend message', (tester) async {
    final repo = await pumpAdminApp(tester, signedIn: tokensWith(), repository: repoWith());
    await tester.tap(find.text('Piotr Nowak'));
    await tester.pumpAndSettle();

    repo.failNext = apiError(409, {
      'detail': 'Zatwierdzić można tylko wniosek oczekujący lub zawieszonego kierowcę',
    });
    await tester.tap(find.widgetWithText(FilledButton, 'Zatwierdź'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Zatwierdź').last);
    await tester.pumpAndSettle();

    expect(
      find.text('Zatwierdzić można tylko wniosek oczekujący lub zawieszonego kierowcę'),
      findsOneWidget,
    );
    expect(find.widgetWithText(FilledButton, 'Zatwierdź'), findsOneWidget, reason: 'enabled');
  });
}
