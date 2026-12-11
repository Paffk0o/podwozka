import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

/// Filters of `GET /admin/rides` (exactly what the backend supports).
class RideFilter {
  const RideFilter({this.status, this.regionId, this.dateFrom, this.dateTo});

  final RideStatus? status;
  final String? regionId;

  /// Start of the period (inclusive), compared with the order time (`requested_at`).
  final DateTime? dateFrom;

  /// End of the period (exclusive).
  final DateTime? dateTo;

  RideFilter copyWith({
    RideStatus? Function()? status,
    String? Function()? regionId,
    DateTime? Function()? dateFrom,
    DateTime? Function()? dateTo,
  }) => RideFilter(
    status: status != null ? status() : this.status,
    regionId: regionId != null ? regionId() : this.regionId,
    dateFrom: dateFrom != null ? dateFrom() : this.dateFrom,
    dateTo: dateTo != null ? dateTo() : this.dateTo,
  );

  @override
  bool operator ==(Object other) =>
      other is RideFilter &&
      other.status == status &&
      other.regionId == regionId &&
      other.dateFrom == dateFrom &&
      other.dateTo == dateTo;

  @override
  int get hashCode => Object.hash(status, regionId, dateFrom, dateTo);
}

/// Everything the admin panel asks the API for. An interface so screens and providers are
/// tested with an in-memory fake instead of HTTP.
abstract interface class AdminRepository {
  /// [documentsToReview]: approved / suspended drivers with a replacement document waiting.
  Future<AdminDriverPage> drivers({
    DriverStatus? status,
    bool documentsToReview = false,
    int offset = 0,
    int limit = 50,
  });
  Future<AdminDriver> driver(String userId);
  Future<SignedUrl> documentUrl(String userId, String documentId);
  Future<AdminDriver> approve(String userId);
  Future<AdminDriver> reject(String userId, String reason);
  Future<AdminDriver> suspend(String userId, String reason);
  Future<AdminDriver> rejectDocument(String userId, String documentId, String reason);
  Future<AdminDriver> acceptDocument(String userId, String documentId);

  Future<RidePage> rides(RideFilter filter, {int offset = 0, int limit = 25});

  Future<List<RegionDetail>> regions();
  Future<List<Tariff>> tariffs(String regionId);
}

class ApiAdminRepository implements AdminRepository {
  ApiAdminRepository(PodwozkaApi api) : _api = api.getAdminApi();

  final AdminApi _api;

  @override
  Future<AdminDriverPage> drivers({
    DriverStatus? status,
    bool documentsToReview = false,
    int offset = 0,
    int limit = 50,
  }) async => (await _api.adminListDrivers(
    status: status,
    documentsToReview: documentsToReview,
    offset: offset,
    limit: limit,
  )).data!;

  @override
  Future<AdminDriver> driver(String userId) async =>
      (await _api.adminGetDriver(userId: userId)).data!;

  @override
  Future<SignedUrl> documentUrl(String userId, String documentId) async =>
      (await _api.adminGetDocumentUrl(userId: userId, documentId: documentId)).data!;

  @override
  Future<AdminDriver> approve(String userId) async =>
      (await _api.adminApproveDriver(userId: userId)).data!;

  @override
  Future<AdminDriver> reject(String userId, String reason) async => (await _api.adminRejectDriver(
    userId: userId,
    reasonRequest: ReasonRequest(reason: reason),
  )).data!;

  @override
  Future<AdminDriver> suspend(String userId, String reason) async => (await _api.adminSuspendDriver(
    userId: userId,
    reasonRequest: ReasonRequest(reason: reason),
  )).data!;

  @override
  Future<AdminDriver> rejectDocument(String userId, String documentId, String reason) async =>
      (await _api.adminRejectDocument(
        userId: userId,
        documentId: documentId,
        reasonRequest: ReasonRequest(reason: reason),
      )).data!;

  @override
  Future<AdminDriver> acceptDocument(String userId, String documentId) async =>
      (await _api.adminAcceptDocument(userId: userId, documentId: documentId)).data!;

  @override
  Future<RidePage> rides(RideFilter filter, {int offset = 0, int limit = 25}) async =>
      (await _api.adminListRides(
        status: filter.status,
        regionId: filter.regionId,
        // The API rejects dates without a timezone — always send UTC.
        dateFrom: filter.dateFrom?.toUtc(),
        dateTo: filter.dateTo?.toUtc(),
        offset: offset,
        limit: limit,
      )).data!;

  @override
  Future<List<RegionDetail>> regions() async => (await _api.adminListRegions()).data ?? const [];

  @override
  Future<List<Tariff>> tariffs(String regionId) async =>
      (await _api.adminListTariffs(regionId: regionId)).data ?? const [];
}

final adminRepositoryProvider = Provider<AdminRepository>(
  (ref) => ApiAdminRepository(PodwozkaApi(dio: ref.watch(dioProvider))),
);
