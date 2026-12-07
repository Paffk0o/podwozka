@Tags(['unit'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_admin/features/drivers/drivers_providers.dart';
import 'package:podwozka_admin/ui/labels.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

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
  });
}
