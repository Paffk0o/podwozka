@Tags(['unit'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_driver/features/documents/document_slots.dart';
import 'package:podwozka_driver/features/onboarding/providers/onboarding_controller.dart';

import 'onboarding_fakes.dart';

final dec10 = DateTime(2026, 12, 10, 23, 59);

DriverProfile approved(List<DriverDocument> docs) =>
    profile(status: DriverStatus.approved, documents: docs);

DocumentSlot slotOf(DriverProfile p, DocumentType type) =>
    documentSlots(p).firstWhere((s) => s.type == type);

void main() {
  group('Driver documents: document in force vs replacement', () {
    test('the accepted document stays in force while a newer one waits for the admin', () {
      final slot = slotOf(
        approved([
          doc(DocumentType.insuranceOc, DocumentStatus.accepted, minute: 1),
          doc(DocumentType.insuranceOc, DocumentStatus.uploaded, minute: 5),
        ]),
        DocumentType.insuranceOc,
      );

      expect(slot.current?.status, DocumentStatus.accepted);
      expect(slot.pending?.id, 'insurance_oc-5');
      expect(slot.rejected, isNull);
      expect(slot.shown, slot.current);
    });

    test(
      'a rejected replacement is reported separately and does not look like a missing document',
      () {
        final slot = slotOf(
          approved([
            doc(DocumentType.drivingLicense, DocumentStatus.accepted, minute: 1),
            doc(
              DocumentType.drivingLicense,
              DocumentStatus.rejected,
              minute: 5,
              comment: 'Nieczytelne',
            ),
          ]),
          DocumentType.drivingLicense,
        );

        expect(slot.current, isNotNull);
        expect(slot.pending, isNull);
        expect(slot.rejected?.reviewComment, 'Nieczytelne');
        expect(slot.isEmpty, isFalse);
      },
    );

    test('a rejection older than the document in force is history', () {
      final slot = slotOf(
        approved([
          doc(DocumentType.insuranceOc, DocumentStatus.rejected, minute: 1, comment: 'Stare'),
          doc(DocumentType.insuranceOc, DocumentStatus.accepted, minute: 5),
        ]),
        DocumentType.insuranceOc,
      );

      expect(slot.current?.id, 'insurance_oc-5');
      expect(slot.rejected, isNull);
    });

    test(
      'a newer upload after a rejected one: the pending one is shown, the rejected is hidden',
      () {
        final slot = slotOf(
          approved([
            doc(DocumentType.insuranceOc, DocumentStatus.accepted, minute: 1),
            doc(DocumentType.insuranceOc, DocumentStatus.rejected, minute: 3, comment: 'Zła data'),
            doc(DocumentType.insuranceOc, DocumentStatus.uploaded, minute: 6),
          ]),
          DocumentType.insuranceOc,
        );

        expect(slot.pending?.id, 'insurance_oc-6');
        expect(slot.rejected, isNull);
      },
    );

    test('a rejection newer than a still pending upload is reported too', () {
      final slot = slotOf(
        approved([
          doc(DocumentType.insuranceOc, DocumentStatus.accepted, minute: 1),
          doc(DocumentType.insuranceOc, DocumentStatus.uploaded, minute: 3),
          doc(DocumentType.insuranceOc, DocumentStatus.rejected, minute: 6),
        ]),
        DocumentType.insuranceOc,
      );

      expect(slot.pending?.id, 'insurance_oc-3');
      expect(slot.rejected?.id, 'insurance_oc-6');
    });

    test(
      'the newest of two accepted documents is in force, the order in the list does not matter',
      () {
        final slot = slotOf(
          approved([
            doc(DocumentType.insuranceOc, DocumentStatus.accepted, minute: 9),
            doc(DocumentType.insuranceOc, DocumentStatus.accepted, minute: 2),
          ]),
          DocumentType.insuranceOc,
        );

        expect(slot.current?.id, 'insurance_oc-9');
      },
    );

    test('without a document in force the newest upload is shown; empty types stay empty', () {
      final p = approved([doc(DocumentType.insuranceOc, DocumentStatus.uploaded, minute: 2)]);

      expect(slotOf(p, DocumentType.insuranceOc).shown?.status, DocumentStatus.uploaded);
      expect(slotOf(p, DocumentType.driverPhoto).isEmpty, isTrue);
      expect(documentSlots(null).every((s) => s.isEmpty), isTrue);
      expect(documentSlots(p).map((s) => s.type), requiredDocuments);
    });
  });

  group('Driver documents: expiry alerts', () {
    DriverProfile withOc(DateTime? expiresOn, {List<DriverDocument> more = const []}) => approved([
      doc(DocumentType.insuranceOc, DocumentStatus.accepted, minute: 1, expiresOn: expiresOn),
      ...more,
    ]);

    test('the expiry day itself is only a warning, the day after is an error', () {
      final last = documentAlerts(withOc(DateTime(2026, 12, 10)), dec10).single;
      expect((last.kind, last.daysLeft), (DocumentAlertKind.expiringSoon, 0));
      expect(documentAlertText(last), 'Polisa OC dziś jest ostatni dzień ważności.');

      final gone = documentAlerts(withOc(DateTime(2026, 12, 9)), dec10).single;
      expect(gone.kind, DocumentAlertKind.expired);
      expect(documentAlertText(gone), 'Polisa OC wygasła — nie możesz przyjmować nowych kursów.');
    });

    test('30 days ahead warns, 31 does not', () {
      expect(documentAlerts(withOc(DateTime(2027, 1, 9)), dec10), hasLength(1));
      expect(documentAlerts(withOc(DateTime(2027, 1, 10)), dec10), isEmpty);
      expect(
        documentAlertText(documentAlerts(withOc(DateTime(2027, 1, 9)), dec10).single),
        'Polisa OC wygasa za 30 dni.',
      );
      expect(
        documentAlertText(documentAlerts(withOc(DateTime(2026, 12, 11)), dec10).single),
        'Polisa OC wygasa jutro.',
      );
    });

    test('no date means no alert (driving licence „Bezterminowe”)', () {
      expect(documentAlerts(withOc(null), dec10), isEmpty);
      expect(documentAlerts(null, dec10), isEmpty);
    });

    test('a pending replacement does not hide that the document in force expired', () {
      final alert = documentAlerts(
        withOc(
          DateTime(2026, 12, 1),
          more: [doc(DocumentType.insuranceOc, DocumentStatus.uploaded, minute: 5)],
        ),
        dec10,
      ).single;

      expect(alert.kind, DocumentAlertKind.expired);
      expect(alert.replacementPending, isTrue);
      expect(
        documentAlertText(alert),
        'Polisa OC wygasła — nie możesz przyjmować nowych kursów. Nowy dokument czeka na akceptację.',
      );
    });

    test('an expired pending upload does not matter, only the one in force', () {
      final alerts = documentAlerts(
        withOc(
          DateTime(2027, 6, 1),
          more: [
            doc(
              DocumentType.insuranceOc,
              DocumentStatus.uploaded,
              minute: 5,
              expiresOn: DateTime(2026, 1, 1),
            ),
          ],
        ),
        dec10,
      );

      expect(alerts, isEmpty);
    });

    test('a rejected replacement leaves the expired one expired (no pending note)', () {
      final alert = documentAlerts(
        withOc(
          DateTime(2026, 12, 1),
          more: [doc(DocumentType.insuranceOc, DocumentStatus.rejected, minute: 5)],
        ),
        dec10,
      ).single;

      expect(alert.kind, DocumentAlertKind.expired);
      expect(alert.replacementPending, isFalse);
    });

    test('expired come first, the form of „wygasł” follows the document name', () {
      final alerts = documentAlerts(
        approved([
          doc(DocumentType.insuranceOc, DocumentStatus.accepted, expiresOn: DateTime(2026, 12, 20)),
          doc(
            DocumentType.drivingLicense,
            DocumentStatus.accepted,
            expiresOn: DateTime(2026, 12, 1),
          ),
          doc(
            DocumentType.vehicleRegistration,
            DocumentStatus.accepted,
            expiresOn: DateTime(2026, 11, 1),
          ),
        ]),
        dec10,
      );

      expect(alerts.map((a) => a.type), [
        DocumentType.vehicleRegistration,
        DocumentType.drivingLicense,
        DocumentType.insuranceOc,
      ]);
      expect(hasExpiredDocument(alerts), isTrue);
      expect(documentAlertText(alerts[0]), startsWith('Dowód rejestracyjny wygasł —'));
      expect(documentAlertText(alerts[1]), startsWith('Prawo jazdy wygasło —'));
      expect(hasExpiredDocument([alerts[2]]), isFalse);
    });
  });
}
