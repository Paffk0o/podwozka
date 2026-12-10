@Tags(['unit'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_admin/features/drivers/drivers_providers.dart';
import 'package:podwozka_admin/ui/labels.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'fakes.dart';

void main() {
  group('Driver applications: decision rules and labels', () {
    setUpAll(initPodwozkaFormatting);

    test('offers only the decisions the backend allows for each application status', () {
      expect(allowedDecisions(DriverStatus.pending), {
        DriverDecision.approve,
        DriverDecision.reject,
      });
      expect(allowedDecisions(DriverStatus.approved), {DriverDecision.suspend});
      expect(allowedDecisions(DriverStatus.suspended), {DriverDecision.approve});
      expect(allowedDecisions(DriverStatus.rejected), isEmpty);
      expect(allowedDecisions(DriverStatus.draft), isEmpty);
    });

    test('labels every status, document type and payment status in Polish', () {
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

    test('only an uploaded document of a pending or rejected application can be rejected', () {
      for (final status in [DriverStatus.pending, DriverStatus.rejected]) {
        expect(canRejectDocument(status, DocumentStatus.uploaded), isTrue);
        expect(canRejectDocument(status, DocumentStatus.accepted), isTrue);
        expect(canRejectDocument(status, DocumentStatus.rejected), isFalse);
        expect(canRejectDocument(status, DocumentStatus.awaitingUpload), isFalse);
      }
      for (final status in [DriverStatus.draft, DriverStatus.approved, DriverStatus.suspended]) {
        expect(canRejectDocument(status, DocumentStatus.uploaded), isFalse);
      }
    });

    group('document expiry marks (today = 10.12.2026)', () {
      final today = DateTime(2026, 12, 10, 23, 59);
      ({String text, DocumentExpiryTone tone})? mark(
        DateTime? expiresOn, {
        DocumentType type = DocumentType.insuranceOc,
        DocumentStatus status = DocumentStatus.uploaded,
      }) => documentExpiry(
        aDocument(
          type: type,
          status: status,
          expiresOn: expiresOn,
          withoutExpiry: expiresOn == null,
        ),
        today,
      );

      test('expired: invalid since the day after the expiry date', () {
        expect(mark(DateTime.utc(2026, 12, 9)), (
          text: 'Nieważny od 10.12.2026',
          tone: DocumentExpiryTone.error,
        ));
        expect(mark(DateTime.utc(2025, 12, 31))!.text, 'Nieważny od 1.01.2026');
      });

      test('the expiry day itself is still valid, with a warning', () {
        expect(mark(DateTime.utc(2026, 12, 10)), (
          text: 'Wygasa dziś',
          tone: DocumentExpiryTone.warning,
        ));
        expect(mark(DateTime.utc(2026, 12, 11))!.text, 'Wygasa za 1 dzień');
        expect(mark(DateTime.utc(2026, 12, 15))!.text, 'Wygasa za 5 dni');
      });

      test('the warning reaches 30 days ahead, day 31 is plain „Ważny do”', () {
        expect(mark(DateTime.utc(2027, 1, 9)), (
          text: 'Wygasa za 30 dni',
          tone: DocumentExpiryTone.warning,
        ));
        expect(mark(DateTime.utc(2027, 1, 10)), (
          text: 'Ważny do 10.01.2027',
          tone: DocumentExpiryTone.ok,
        ));
      });

      test('OC and driving licence without a date are flagged, other types are not', () {
        expect(mark(null), (text: 'Brak daty ważności', tone: DocumentExpiryTone.missing));
        expect(mark(null, type: DocumentType.drivingLicense)!.text, 'Brak daty ważności');
        expect(mark(null, type: DocumentType.vehicleRegistration), isNull);
        expect(mark(null, type: DocumentType.driverPhoto), isNull);
      });

      test('a file that was never sent has no mark', () {
        expect(mark(null, status: DocumentStatus.awaitingUpload), isNull);
        expect(mark(DateTime.utc(2020), status: DocumentStatus.awaitingUpload), isNull);
      });
    });
  });
}
