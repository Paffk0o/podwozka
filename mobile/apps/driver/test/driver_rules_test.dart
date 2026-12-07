@Tags(['unit'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_driver/features/board/board_screen.dart';
import 'package:podwozka_driver/features/history/history_screen.dart';
import 'package:podwozka_driver/features/onboarding/providers/onboarding_controller.dart';
import 'package:podwozka_driver/features/work/providers/ride_flow.dart';

import 'onboarding_fakes.dart';
import 'records_fakes.dart';
import 'work_fakes.dart' hide profile;

void main() {
  group('Driver rules: documents, labels and board order', () {
    test('a document counts as done only when uploaded or accepted', () {
      DriverDocument insurance(DocumentStatus status) => doc(DocumentType.insuranceOc, status);

      expect(isDocumentDone(null), isFalse);
      expect(isDocumentDone(insurance(DocumentStatus.awaitingUpload)), isFalse);
      expect(isDocumentDone(insurance(DocumentStatus.rejected)), isFalse);
      expect(isDocumentDone(insurance(DocumentStatus.uploaded)), isTrue);
      expect(isDocumentDone(insurance(DocumentStatus.accepted)), isTrue);
    });

    test('a rejected re-upload makes the document missing again', () {
      final application = profile(
        documents: [
          for (final type in requiredDocuments) doc(type, DocumentStatus.accepted),
          doc(DocumentType.insuranceOc, DocumentStatus.rejected, minute: 5),
        ],
      );
      expect(missingDocuments(application), [DocumentType.insuranceOc]);
      expect(canSubmit(application), isFalse);
    });

    test('required text names the missing field in the message', () {
      expect(requiredText('  ', 'markę pojazdu'), 'Podaj markę pojazdu.');
      expect(requiredText(null, 'model'), 'Podaj model.');
      expect(requiredText('Opel', 'markę pojazdu'), isNull);
    });

    test('every required document has a label and a hint for the driver', () {
      for (final type in requiredDocuments) {
        expect(documentLabel(type), isNotEmpty);
        expect(documentHint(type), isNotEmpty);
      }
      expect(documentLabel(DocumentType.insuranceOc), 'Polisa OC');
    });

    test('history labels finished, cancelled and unserved rides, anything else is in progress', () {
      expect(driverRideStatusLabel(RideStatus.completed), 'Zakończony');
      expect(driverRideStatusLabel(RideStatus.cancelledByPassenger), 'Anulowany przez pasażera');
      expect(driverRideStatusLabel(RideStatus.cancelledByDriver), 'Anulowany przez Ciebie');
      expect(driverRideStatusLabel(RideStatus.noDriver), 'Bez kierowcy');
      expect(driverRideStatusLabel(RideStatus.inProgress), 'W toku');
    });

    test('every ride stage has its own title', () {
      final titles = DriverStage.values.map(driverStageTitle).toSet();
      expect(titles, hasLength(DriverStage.values.length));
    });

    test('the board is ordered by pickup time, a ride without a schedule by its request time', () {
      final early = reservation('early', DateTime.utc(2026, 11, 19, 8));
      final late = reservation('late', DateTime.utc(2026, 11, 20, 8));
      final now = aRide(id: 'now'); // requested 2026-11-18 10:00, no schedule
      final sorted = [late, now, early]..sort(byPickupTime);
      expect(sorted.map((r) => r.id), ['now', 'early', 'late']);
    });
  });
}
