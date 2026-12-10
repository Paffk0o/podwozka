@Tags(['unit'])
library;

import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:podwozka_driver/features/onboarding/data/document_picker.dart';
import 'package:podwozka_driver/features/onboarding/data/onboarding_repository.dart';
import 'package:podwozka_driver/features/onboarding/providers/onboarding_controller.dart';

import 'onboarding_fakes.dart';

Uint8List pdfBytes([int length = 100]) {
  final bytes = Uint8List(length);
  bytes.setRange(0, 4, [0x25, 0x50, 0x44, 0x46]);
  return bytes;
}

class _RecordingPicker implements DocumentPicker {
  _RecordingPicker(this.name, this.log);

  final String name;
  final List<String> log;

  @override
  Future<PickedDocument?> pick(PickSource source) async {
    log.add('$name:${source.name}');
    return null;
  }
}

void main() {
  setUpAll(initPodwozkaFormatting);

  group('Driver documents: expiry rules', () {
    test('only the OC policy and the driving licence ask for a date', () {
      expect(expiryRuleFor(DocumentType.insuranceOc), ExpiryRule.required);
      expect(expiryRuleFor(DocumentType.drivingLicense), ExpiryRule.requiredOrIndefinite);
      expect(expiryRuleFor(DocumentType.vehicleRegistration), ExpiryRule.none);
      expect(expiryRuleFor(DocumentType.driverPhoto), ExpiryRule.none);
    });

    test('the date is mandatory, not earlier than today, today is fine', () {
      expect(validateExpiry(DocumentType.insuranceOc, null, today), isNotNull);
      expect(validateExpiry(DocumentType.insuranceOc, DateTime(2026, 12, 9), today), isNotNull);
      expect(validateExpiry(DocumentType.insuranceOc, DateTime(2026, 12, 10), today), isNull);
      expect(validateExpiry(DocumentType.insuranceOc, DateTime(2027, 12, 10), today), isNull);
      expect(validateExpiry(DocumentType.drivingLicense, null, today), isNotNull);
    });

    test('only the driving licence may be „Bezterminowe”', () {
      expect(validateExpiry(DocumentType.drivingLicense, null, today, indefinite: true), isNull);
      expect(validateExpiry(DocumentType.insuranceOc, null, today, indefinite: true), isNotNull);
    });

    test('registration certificate and photo need no date', () {
      expect(validateExpiry(DocumentType.vehicleRegistration, null, today), isNull);
      expect(validateExpiry(DocumentType.driverPhoto, null, today), isNull);
    });

    test('tile label: valid until / expired / indefinite / nothing', () {
      DriverDocument withDate(DocumentType type, DateTime? date) =>
          doc(type, DocumentStatus.uploaded, expiresOn: date);
      expect(
        expiryLabel(withDate(DocumentType.insuranceOc, DateTime(2026, 12, 10)), today),
        'Ważny do 10.12.2026',
      );
      expect(
        expiryLabel(withDate(DocumentType.insuranceOc, DateTime(2026, 12, 9)), today),
        'Termin minął',
      );
      expect(expiryLabel(withDate(DocumentType.drivingLicense, null), today), 'Bezterminowe');
      expect(expiryLabel(withDate(DocumentType.vehicleRegistration, null), today), isNull);
    });
  });

  group('Driver documents: file validation', () {
    PickedDocument file(Uint8List bytes, String type) =>
        PickedDocument(bytes: bytes, contentType: type);

    test('an empty file is refused', () {
      expect(validatePickedDocument(file(Uint8List(0), 'image/jpeg')), 'Plik jest pusty.');
    });

    test('the 10 MB limit: exactly 10 MB passes, one byte more does not', () {
      expect(validatePickedDocument(file(pdfBytes(maxDocumentBytes), pdfContentType)), isNull);
      expect(
        validatePickedDocument(file(pdfBytes(maxDocumentBytes + 1), pdfContentType)),
        contains('10 MB'),
      );
    });

    test('a PDF has to start with %PDF; images are not checked for it', () {
      expect(validatePickedDocument(file(pdfBytes(), pdfContentType)), isNull);
      expect(
        validatePickedDocument(file(Uint8List.fromList([1, 2, 3, 4, 5]), pdfContentType)),
        'To nie jest prawidłowy plik PDF.',
      );
      expect(
        validatePickedDocument(file(Uint8List.fromList([0x25, 0x50, 0x44]), pdfContentType)),
        isNotNull,
      );
      expect(validatePickedDocument(file(Uint8List.fromList([1, 2, 3]), 'image/png')), isNull);
    });

    test(
      'the platform picker sends PDFs to the file chooser and photos to the image picker',
      () async {
        final log = <String>[];
        final picker = PlatformDocumentPicker(
          images: _RecordingPicker('images', log),
          files: _RecordingPicker('files', log),
        );
        await picker.pick(PickSource.pdf);
        await picker.pick(PickSource.camera);
        await picker.pick(PickSource.gallery);
        expect(log, ['files:pdf', 'images:camera', 'images:gallery']);
      },
    );
  });

  group('Driver documents: controller', () {
    late FakeOnboardingRepository repo;
    late FakePicker picker;
    late ProviderContainer container;

    OnboardingState state() => container.read(onboardingProvider).requireValue;
    OnboardingController controller() => container.read(onboardingProvider.notifier);

    setUp(() async {
      repo = FakeOnboardingRepository()..current = profile();
      picker = FakePicker();
      container = ProviderContainer(
        overrides: [
          onboardingRepositoryProvider.overrideWithValue(repo),
          documentPickerProvider.overrideWithValue(picker),
          todayProvider.overrideWithValue(today),
        ],
      );
      container.listen(onboardingProvider, (_, _) {});
      await container.read(onboardingProvider.future);
    });

    tearDown(() => container.dispose());

    test('OC without a date: error on the tile, picker not opened, nothing sent', () async {
      await controller().addDocument(DocumentType.insuranceOc, PickSource.gallery);

      expect(state().uploads[DocumentType.insuranceOc]!.error, 'Podaj datę ważności dokumentu.');
      expect(picker.sources, isEmpty);
      expect(repo.uploads, isEmpty);
    });

    test('a past date is refused and nothing is sent', () async {
      await controller().addDocument(
        DocumentType.insuranceOc,
        PickSource.gallery,
        expiresOn: DateTime(2026, 12, 9),
      );

      expect(state().uploads[DocumentType.insuranceOc]!.error, contains('z przeszłości'));
      expect(repo.uploads, isEmpty);
    });

    test('the OC date is sent as a calendar day (UTC midnight), today included', () async {
      await controller().addDocument(
        DocumentType.insuranceOc,
        PickSource.camera,
        expiresOn: DateTime(2026, 12, 10, 23, 59),
      );

      expect(repo.expiries.single, DateTime.utc(2026, 12, 10));
      expect(state().profile!.documents.single.expiresOn, DateTime.utc(2026, 12, 10));
    });

    test('„Bezterminowe” driving licence sends no date', () async {
      await controller().addDocument(
        DocumentType.drivingLicense,
        PickSource.camera,
        indefinite: true,
      );

      expect(repo.uploads.single.$1, DocumentType.drivingLicense);
      expect(repo.expiries.single, isNull);
    });

    test('a driving licence needs a date or „Bezterminowe”', () async {
      await controller().addDocument(DocumentType.drivingLicense, PickSource.camera);

      expect(repo.uploads, isEmpty);
      expect(state().uploads[DocumentType.drivingLicense]!.error, isNotNull);
    });

    test('the registration certificate and the photo are sent without a date', () async {
      await controller().addDocument(DocumentType.vehicleRegistration, PickSource.gallery);
      await controller().addDocument(DocumentType.driverPhoto, PickSource.camera);

      expect(repo.uploads, hasLength(2));
      expect(repo.expiries, [null, null]);
    });

    test('a PDF is uploaded as application/pdf', () async {
      picker.next = PickedDocument(bytes: pdfBytes(), contentType: pdfContentType);

      await controller().addDocument(
        DocumentType.insuranceOc,
        PickSource.pdf,
        expiresOn: DateTime(2027, 3, 1),
      );

      expect(picker.sources, [PickSource.pdf]);
      expect(repo.uploads.single, (DocumentType.insuranceOc, 100, 'application/pdf'));
    });

    test('a file that is not a PDF is refused before any request', () async {
      picker.next = PickedDocument(bytes: Uint8List(50), contentType: pdfContentType);

      await controller().addDocument(DocumentType.vehicleRegistration, PickSource.pdf);

      expect(
        state().uploads[DocumentType.vehicleRegistration]!.error,
        'To nie jest prawidłowy plik PDF.',
      );
      expect(repo.uploads, isEmpty);
    });

    test('a file over 10 MB is refused before any request', () async {
      picker.next = PickedDocument(
        bytes: pdfBytes(maxDocumentBytes + 1),
        contentType: pdfContentType,
      );

      await controller().addDocument(DocumentType.vehicleRegistration, PickSource.pdf);

      expect(state().uploads[DocumentType.vehicleRegistration]!.error, contains('10 MB'));
      expect(repo.uploads, isEmpty);
    });

    test('a file the picker itself refuses shows its message', () async {
      picker.error = const InvalidDocumentException(
        'Plik jest za duży. Maksymalny rozmiar to 10 MB.',
      );

      final picked = await controller().addDocument(
        DocumentType.vehicleRegistration,
        PickSource.pdf,
      );

      expect(picked, isTrue);
      expect(state().uploads[DocumentType.vehicleRegistration]!.error, contains('10 MB'));
      expect(repo.uploads, isEmpty);
    });

    test('rejected document: replacing only it makes the application submittable again', () async {
      repo.current = profile(
        status: DriverStatus.rejected,
        reason: 'Nieczytelna polisa',
        documents: [
          for (final t in requiredDocuments)
            doc(
              t,
              t == DocumentType.insuranceOc ? DocumentStatus.rejected : DocumentStatus.accepted,
              comment: t == DocumentType.insuranceOc ? 'Nieczytelna polisa' : null,
            ),
        ],
      );
      container.invalidate(onboardingProvider);
      await container.read(onboardingProvider.future);
      expect(canSubmit(state().profile), isFalse);

      await controller().addDocument(
        DocumentType.insuranceOc,
        PickSource.gallery,
        expiresOn: DateTime(2027, 1, 1),
      );
      expect(repo.uploads.map((u) => u.$1), [DocumentType.insuranceOc]);
      expect(canSubmit(state().profile), isTrue);

      await controller().submit();
      expect(repo.submits, 1);
      expect(repo.saves, 0, reason: 'vehicle data is not saved again');
      expect(state().profile!.status, DriverStatus.pending);
    });
  });

  test('the upload request carries expires_on as a date at UTC midnight', () async {
    final apiAdapter = RecordingAdapter((o) {
      if (o.path.endsWith('/drivers/me/documents')) {
        return json({
          'document_id': 'd1',
          'upload_url': 'http://blob.test/c/d1?sig=abc',
          'required_headers': {'x-ms-blob-type': 'BlockBlob'},
          'expires_at': '2026-12-10T10:15:00Z',
        }, status: 201);
      }
      return json({
        'id': 'd1',
        'type': 'insurance_oc',
        'status': 'uploaded',
        'content_type': 'application/pdf',
        'expires_on': '2027-05-01',
        'uploaded_at': '2026-12-10T10:01:00Z',
        'review_comment': null,
      });
    });
    final apiDio = Dio(BaseOptions(baseUrl: 'http://api.test'))..httpClientAdapter = apiAdapter;
    final blobDio = Dio()
      ..httpClientAdapter = RecordingAdapter((_) => ResponseBody.fromString('', 201));
    final repo = ApiOnboardingRepository(
      PodwozkaApi(dio: apiDio, interceptors: const []),
      blobDio: blobDio,
    );

    await repo.uploadDocument(
      type: DocumentType.insuranceOc,
      bytes: pdfBytes(),
      contentType: pdfContentType,
      expiresOn: DateTime.utc(2027, 5, 1),
    );

    expect(
      '${apiAdapter.requests.first.data}',
      contains('"expires_on":"2027-05-01T00:00:00.000Z"'),
    );
    expect('${apiAdapter.requests.first.data}', contains('"content_type":"application/pdf"'));
  });
}
