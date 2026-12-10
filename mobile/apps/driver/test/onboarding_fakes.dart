import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_driver/features/onboarding/data/document_picker.dart';
import 'package:podwozka_driver/features/onboarding/data/onboarding_repository.dart';
import 'package:podwozka_driver/features/onboarding/providers/onboarding_controller.dart';

/// The pinned „today” of the tests.
final today = DateTime(2026, 12, 10, 14, 30);

final aVehicle = Vehicle(make: 'Opel', model: 'Astra', color: 'czerwony', plate: 'KWI7A8B9');

DriverDocument doc(
  DocumentType type,
  DocumentStatus status, {
  int minute = 0,
  String? comment,
  DateTime? expiresOn,
}) => DriverDocument(
  id: '${type.value}-$minute',
  type: type,
  status: status,
  contentType: 'image/jpeg',
  expiresOn: expiresOn,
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

  /// `expires_on` sent with each upload (same order as [uploads]).
  final expiries = <DateTime?>[];
  Object? uploadError;
  int submits = 0;
  int saves = 0;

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
  }) async {
    saves++;
    return current = profile(documents: current?.documents ?? const []);
  }

  @override
  Future<DriverDocument> uploadDocument({
    required DocumentType type,
    required Uint8List bytes,
    required String contentType,
    DateTime? expiresOn,
    void Function(double progress)? onProgress,
  }) async {
    final error = uploadError;
    if (error != null) throw error;
    onProgress?.call(0.5);
    uploads.add((type, bytes.length, contentType));
    expiries.add(expiresOn);
    final uploaded = doc(
      type,
      DocumentStatus.uploaded,
      minute: uploads.length,
      expiresOn: expiresOn,
    );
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
  Object? error;
  final sources = <PickSource>[];

  @override
  Future<PickedDocument?> pick(PickSource source) async {
    sources.add(source);
    final e = error;
    if (e != null) throw e;
    return next;
  }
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
