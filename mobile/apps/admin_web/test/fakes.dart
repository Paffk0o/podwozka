import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_admin/app.dart';
import 'package:podwozka_admin/auth/browser_environment.dart';
import 'package:podwozka_admin/config/admin_config.dart';
import 'package:podwozka_admin/data/admin_repository.dart';
import 'package:podwozka_admin/features/drivers/drivers_providers.dart';
import 'package:podwozka_admin/ui/pdf_preview.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

class FakeBrowserEnvironment implements BrowserEnvironment {
  FakeBrowserEnvironment([String url = 'http://localhost:5173/']) : currentUrl = Uri.parse(url);

  @override
  Uri currentUrl;

  final Map<String, String> session = {};
  final List<Uri> navigations = [];
  final List<void Function()> _restoreCallbacks = [];

  /// The page comes back from the back/forward cache.
  void restorePageFromCache() {
    for (final callback in List.of(_restoreCallbacks)) {
      callback();
    }
  }

  @override
  void onPageRestored(void Function() callback) => _restoreCallbacks.add(callback);

  @override
  void navigateTo(Uri url) => navigations.add(url);

  @override
  void replaceUrl(Uri url) => currentUrl = url;

  @override
  String? readSession(String key) => session[key];

  @override
  void writeSession(String key, String value) => session[key] = value;

  @override
  void removeSession(String key) => session.remove(key);
}

/// Unsigned JWT with the given realm roles (the app only reads claims, never verifies).
String fakeJwt({List<String> roles = const ['admin'], String email = 'admin@podwozka.test'}) {
  String part(Map<String, Object?> json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  return '${part({'alg': 'none'})}.${part({
    'sub': 'u1',
    'email': email,
    'realm_access': {'roles': roles},
  })}.sig';
}

AuthTokens tokensWith({
  List<String> roles = const ['admin'],
  String email = 'admin@podwozka.test',
}) => AuthTokens(
  accessToken: fakeJwt(roles: roles, email: email),
  accessTokenExpiry: DateTime.now().add(const Duration(hours: 1)),
  refreshToken: 'refresh',
  idToken: 'id-token',
);

class FakeOidc implements OidcClient {
  FakeOidc({this.loginTokens});

  AuthTokens? loginTokens;
  final List<String?> endedSessions = [];

  @override
  Future<AuthTokens> login() async => loginTokens ?? (throw const LoginCancelledException());

  @override
  Future<AuthTokens> refresh(String refreshToken) async => throw const SessionExpiredException();

  @override
  Future<void> endSession(String? idToken) async => endedSessions.add(idToken);
}

final wieliczka = RegionDetail(
  id: 'reg-w',
  name: 'Gmina Wieliczka',
  teryt: '1219063',
  active: true,
  area: const {'type': 'Polygon'},
);
final niepolomice = RegionDetail(
  id: 'reg-n',
  name: 'Gmina Niepołomice',
  teryt: null,
  active: false,
  area: const {'type': 'Polygon'},
);

DriverDocument aDocument({
  String id = 'doc1',
  DocumentType type = DocumentType.drivingLicense,
  DocumentStatus status = DocumentStatus.uploaded,
  String contentType = 'image/jpeg',
  DateTime? expiresOn,
  bool withoutExpiry = false,
  String? comment,
}) => DriverDocument(
  id: id,
  type: type,
  status: status,
  contentType: contentType,
  expiresOn: withoutExpiry ? null : (expiresOn ?? DateTime.utc(2030, 5, 1)),
  uploadedAt: DateTime.utc(2026, 12, 1, 9),
  reviewComment: comment,
);

/// „Today” of the panel tests.
final testToday = DateTime(2026, 12, 10, 14, 30);

AdminDriver aDriver({
  String userId = 'd1',
  String name = 'Piotr Nowak',
  DriverStatus status = DriverStatus.pending,
  List<DriverDocument>? documents,
  String? reason,
}) => AdminDriver(
  userId: userId,
  status: status,
  regionId: wieliczka.id,
  vehicle: Vehicle(make: 'Toyota', model: 'Corolla', color: 'biały', plate: 'KWI10001', seats: 4),
  documents: documents ?? [aDocument()],
  rejectionReason: reason,
  ratingAvg: status == DriverStatus.approved ? 4.8 : null,
  online: false,
  approvedAt: status == DriverStatus.approved ? DateTime.utc(2026, 12, 2, 10) : null,
  fullName: name,
  email: 'kandydat@podwozka.test',
  phone: '+48600700800',
  submittedAt: DateTime.utc(2026, 12, 1, 9),
);

Ride aRide({
  String id = 'r1',
  RideStatus status = RideStatus.completed,
  PaymentMethod method = PaymentMethod.card,
  PaymentStatus payment = PaymentStatus.paid,
  int price = 6693,
}) => Ride(
  id: id,
  status: status,
  regionId: wieliczka.id,
  pickup: Place(location: GeoPoint(lat: 49.98, lng: 20.05), address: 'Rynek Górny 1, Wieliczka'),
  destination: Place(location: GeoPoint(lat: 50.06, lng: 19.94), address: 'Rynek Główny, Kraków'),
  scheduledAt: null,
  requestedAt: DateTime.utc(2026, 12, 1, 9),
  acceptedAt: null,
  startedAt: null,
  completedAt: null,
  cancelledAt: null,
  cancelReason: null,
  price: price,
  paymentMethod: method,
  paymentStatus: payment,
  distanceM: 15700,
  durationS: 1440,
  routePolyline: null,
  passengerNote: null,
  driver: null,
  passenger: RidePassengerInfo(id: 'p1', fullName: 'Anna Pasażerka', phone: null, ratingAvg: null),
);

Tariff aTariff({String id = 't1', required DateTime from, DateTime? to, int baseFare = 800}) =>
    Tariff(
      id: id,
      regionId: wieliczka.id,
      validFrom: from,
      validTo: to,
      baseFare: baseFare,
      perKm: 300,
      perMinute: 50,
      minimumFare: 1500,
      nightMultiplierPercent: 120,
      nightStartHour: 22,
      nightEndHour: 6,
      commissionPercent: 10,
    );

DioException apiError(int status, Object? data) {
  final options = RequestOptions(path: '/');
  return DioException(
    requestOptions: options,
    type: DioExceptionType.badResponse,
    response: Response<Object?>(requestOptions: options, statusCode: status, data: data),
  );
}

/// In-memory [AdminRepository] that records calls.
class FakeAdminRepository implements AdminRepository {
  FakeAdminRepository({List<AdminDriver>? drivers, List<Ride>? rides, this.ridesTotal});

  final Map<String, AdminDriver> driversById = {};
  List<Ride> ridesList = [];
  int? ridesTotal;
  List<RegionDetail> regionsList = [wieliczka, niepolomice];
  Map<String, List<Tariff>> tariffsByRegion = {};
  final List<String> calls = [];
  final List<({RideFilter filter, int offset})> rideQueries = [];
  Object? failNext;

  /// While set, [drivers] waits for it (a slow list request).
  Completer<void>? driversGate;

  void addDrivers(List<AdminDriver> drivers) {
    for (final d in drivers) {
      driversById[d.userId] = d;
    }
  }

  void _maybeFail() {
    final error = failNext;
    if (error != null) {
      failNext = null;
      throw error;
    }
  }

  AdminDriver _update(String userId, DriverStatus status, {String? reason}) {
    final current = driversById[userId]!;
    return driversById[userId] = aDriver(
      userId: userId,
      name: current.fullName!,
      status: status,
      documents: current.documents,
      reason: reason,
    );
  }

  @override
  Future<AdminDriverPage> drivers({
    DriverStatus? status,
    bool documentsToReview = false,
    int offset = 0,
    int limit = 50,
  }) async {
    // The count behind the filter chip (limit 1) is recorded apart from the list requests.
    calls.add(
      documentsToReview
          ? (limit == 1 ? 'reviewCount' : 'drivers:review')
          : 'drivers:${status?.value}',
    );
    final isCount = documentsToReview && limit == 1;
    if (!isCount) {
      await driversGate?.future;
      _maybeFail();
    }
    final items = driversById.values
        .where((d) => status == null || d.status == status)
        .where((d) => !documentsToReview || hasDocumentToReview(d))
        .toList();
    return AdminDriverPage(items: items, total: items.length, limit: limit, offset: offset);
  }

  @override
  Future<AdminDriver> driver(String userId) async {
    calls.add('driver:$userId');
    return driversById[userId]!;
  }

  @override
  Future<SignedUrl> documentUrl(String userId, String documentId) async {
    calls.add('documentUrl:$documentId');
    return SignedUrl(
      url: 'http://localhost:10000/devstoreaccount1/driver-documents/$documentId?sig=x',
      expiresAt: DateTime.now().add(const Duration(minutes: 5)),
    );
  }

  @override
  Future<AdminDriver> approve(String userId) async {
    calls.add('approve:$userId');
    _maybeFail();
    return _update(userId, DriverStatus.approved);
  }

  @override
  Future<AdminDriver> reject(String userId, String reason) async {
    calls.add('reject:$userId:$reason');
    _maybeFail();
    return _update(userId, DriverStatus.rejected, reason: reason);
  }

  @override
  Future<AdminDriver> suspend(String userId, String reason) async {
    calls.add('suspend:$userId:$reason');
    _maybeFail();
    return _update(userId, DriverStatus.suspended, reason: reason);
  }

  /// Approved / suspended driver with an `uploaded` replacement (what the API filter returns).
  static bool hasDocumentToReview(AdminDriver d) =>
      (d.status == DriverStatus.approved || d.status == DriverStatus.suspended) &&
      d.documents.any((doc) => doc.status == DocumentStatus.uploaded);

  @override
  Future<AdminDriver> acceptDocument(String userId, String documentId) async {
    calls.add('acceptDocument:$userId:$documentId');
    _maybeFail();
    final current = driversById[userId]!;
    final replaced = current.documents.firstWhere((d) => d.id == documentId);
    return driversById[userId] = aDriver(
      userId: userId,
      name: current.fullName!,
      status: current.status,
      // The accepted replacement takes the place of the document that was in force.
      documents: [
        for (final d in current.documents)
          if (d.id == documentId)
            d.copyWith(status: DocumentStatus.accepted)
          else if (d.type != replaced.type || d.status != DocumentStatus.accepted)
            d,
      ],
    );
  }

  @override
  Future<AdminDriver> rejectDocument(String userId, String documentId, String reason) async {
    calls.add('rejectDocument:$userId:$documentId:$reason');
    _maybeFail();
    final current = driversById[userId]!;
    return driversById[userId] = aDriver(
      userId: userId,
      name: current.fullName!,
      // A replacement of an approved driver does not touch the driver's status.
      status: current.status == DriverStatus.approved || current.status == DriverStatus.suspended
          ? current.status
          : DriverStatus.rejected,
      reason: current.status == DriverStatus.approved || current.status == DriverStatus.suspended
          ? current.rejectionReason
          : 'Dokument „$documentId”: $reason',
      documents: [
        for (final d in current.documents)
          d.id == documentId
              ? d.copyWith(status: DocumentStatus.rejected, reviewComment: reason)
              : d,
      ],
    );
  }

  @override
  Future<RidePage> rides(RideFilter filter, {int offset = 0, int limit = 25}) async {
    rideQueries.add((filter: filter, offset: offset));
    _maybeFail();
    final items = ridesList.where((r) => filter.status == null || r.status == filter.status);
    return RidePage(
      items: items.toList(),
      total: ridesTotal ?? items.length,
      limit: limit,
      offset: offset,
    );
  }

  @override
  Future<List<RegionDetail>> regions() async {
    calls.add('regions');
    return regionsList;
  }

  @override
  Future<List<Tariff>> tariffs(String regionId) async {
    calls.add('tariffs:$regionId');
    return tariffsByRegion[regionId] ?? const [];
  }
}

class InMemoryStorageWith extends InMemoryTokenStorage {
  InMemoryStorageWith(AuthTokens? tokens) {
    if (tokens != null) write(tokens);
  }
}

/// Pumps the whole app (router, shell, auth) with fakes, desktop-sized.
Future<FakeAdminRepository> pumpAdminApp(
  WidgetTester tester, {
  AuthTokens? signedIn,
  FakeOidc? oidc,
  FakeAdminRepository? repository,
  DateTime? today,
  Duration? pollInterval,
  List<Override> extra = const [],
}) async {
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = repository ?? FakeAdminRepository();
  await tester.pumpWidget(
    ProviderScope(
      retry: noAutoRetry,
      overrides: [
        appConfigProvider.overrideWithValue(adminConfig()),
        tokenStorageProvider.overrideWithValue(InMemoryStorageWith(signedIn)),
        oidcClientProvider.overrideWithValue(oidc ?? FakeOidc()),
        adminRepositoryProvider.overrideWithValue(repo),
        todayProvider.overrideWithValue(today ?? testToday),
        if (pollInterval != null) driversPollIntervalProvider.overrideWithValue(pollInterval),
        pdfPreviewBuilderProvider.overrideWithValue(
          (context, url) => Center(child: Text('PODGLĄD PDF $url')),
        ),
        ...extra,
      ],
      child: const AdminApp(),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}
