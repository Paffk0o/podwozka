import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_driver/features/onboarding/data/document_picker.dart';
import 'package:podwozka_driver/features/onboarding/data/onboarding_repository.dart';
import 'package:podwozka_driver/features/onboarding/providers/onboarding_controller.dart';

final aVehicle = Vehicle(make: 'Opel', model: 'Astra', color: 'czerwony', plate: 'KWI7A8B9');

DriverDocument doc(DocumentType type, DocumentStatus status, {int minute = 0, String? comment}) =>
    DriverDocument(
      id: '${type.value}-$minute',
      type: type,
      status: status,
      contentType: 'image/jpeg',
      expiresOn: null,
      uploadedAt: DateTime.utc(2026, 11, 18, 10, minute),
      reviewComment: comment,
    );

DriverProfile profile({
  DriverStatus status = DriverStatus.draft,
  List<DriverDocument> documents = const [],
  String? reason,
}) => DriverProfile(
  userId: 'u1',
  status: status,
  regionId: 'wieliczka',
  vehicle: aVehicle,
  documents: documents,
  rejectionReason: reason,
  ratingAvg: null,
  online: false,
  approvedAt: null,
);

List<DriverDocument> allUploaded() => [
  for (final t in requiredDocuments) doc(t, DocumentStatus.uploaded),
];

class FakeOnboardingRepository implements OnboardingRepository {
  DriverProfile? current;
  final uploads = <(DocumentType, int, String)>[];
  Object? uploadError;
  int submits = 0;

  @override
  Future<DriverProfile?> myProfile() async => current;

  @override
  Future<List<Region>> regions() async => [
    Region(id: 'wieliczka', name: 'Gmina Wieliczka', teryt: null, active: true),
  ];

  @override
  Future<DriverProfile> saveApplication({
    required String regionId,
    required Vehicle vehicle,
  }) async => current = profile(documents: current?.documents ?? const []);

  @override
  Future<DriverDocument> uploadDocument({
    required DocumentType type,
    required Uint8List bytes,
    required String contentType,
    void Function(double progress)? onProgress,
  }) async {
    final error = uploadError;
    if (error != null) throw error;
    onProgress?.call(0.5);
    uploads.add((type, bytes.length, contentType));
    final uploaded = doc(type, DocumentStatus.uploaded, minute: uploads.length);
    current = profile(status: current!.status, documents: [...current!.documents, uploaded]);
    return uploaded;
  }

  @override
  Future<DriverProfile> submit() async {
    submits++;
    return current = profile(status: DriverStatus.pending, documents: current!.documents);
  }
}

class FakePicker implements DocumentPicker {
  PickedDocument? next = PickedDocument(bytes: Uint8List(1234), contentType: 'image/jpeg');

  @override
  Future<PickedDocument?> pick(PickSource source) async => next;
}

/// Records requests and answers like the API / Blob Storage.
class RecordingAdapter implements HttpClientAdapter {
  RecordingAdapter(this.respond);

  final ResponseBody Function(RequestOptions options) respond;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    await requestStream?.drain<void>();
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody json(Object body, {int status = 200}) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);
