@Tags(['unit'])
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_admin/data/admin_repository.dart';
import 'package:podwozka_api/podwozka_api.dart';

import 'fakes.dart';

/// Answers every request with [respond] and records it.
class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);

  final Object? Function(RequestOptions options) respond;
  final List<RequestOptions> requests = [];
  final List<Object?> bodies = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    bodies.add(options.data);
    return ResponseBody.fromString(
      jsonEncode(respond(options)),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('Admin API: requests sent by the repository', () {
    final driverJson = aDriver().toJson();
    final rideJson = aRide().toJson();
    final tariffJson = aTariff(from: DateTime.utc(2026)).toJson();

    late _Adapter adapter;
    late ApiAdminRepository repository;

    setUp(() {
      adapter = _Adapter((options) {
        final path = options.path;
        if (path == '/admin/drivers') {
          return {
            'items': [driverJson],
            'total': 1,
            'limit': 100,
            'offset': 0,
          };
        }
        if (path.endsWith('/view-url')) {
          return {'url': 'https://blob/x?sig=1', 'expires_at': '2026-12-02T10:00:00Z'};
        }
        if (path.startsWith('/admin/drivers/')) return driverJson;
        if (path == '/admin/rides') {
          return {
            'items': [rideJson],
            'total': 1,
            'limit': 25,
            'offset': 0,
          };
        }
        if (path == '/admin/regions') return [wieliczka.toJson()];
        if (path.endsWith('/tariffs')) return [tariffJson];
        return null;
      });
      final dio = Dio(BaseOptions(baseUrl: 'http://api'))..httpClientAdapter = adapter;
      repository = ApiAdminRepository(PodwozkaApi(dio: dio));
    });

    test('drivers list passes the status filter and paging', () async {
      final page = await repository.drivers(status: DriverStatus.pending, limit: 100);
      expect(page.items.single.fullName, 'Piotr Nowak');
      expect(adapter.requests.single.uri.queryParameters, {
        'status': 'pending',
        'documents_to_review': 'false',
        'limit': '100',
        'offset': '0',
      });
    });

    test('driver details, document link and decisions hit the admin endpoints', () async {
      await repository.driver('d1');
      final url = await repository.documentUrl('d1', 'doc1');
      await repository.approve('d1');
      await repository.reject('d1', 'Nieczytelne prawo jazdy');
      await repository.suspend('d1', 'Skargi');
      expect(url.url, 'https://blob/x?sig=1');
      expect(adapter.requests.map((r) => '${r.method} ${r.path}'), [
        'GET /admin/drivers/d1',
        'GET /admin/drivers/d1/documents/doc1/view-url',
        'POST /admin/drivers/d1/approve',
        'POST /admin/drivers/d1/reject',
        'POST /admin/drivers/d1/suspend',
      ]);
      expect(jsonEncode(adapter.bodies[3]), contains('Nieczytelne prawo jazdy'));
      expect(jsonEncode(adapter.bodies[4]), contains('Skargi'));
    });

    test('rejecting one document posts the reason to that document', () async {
      final result = await repository.rejectDocument('d1', 'doc7', 'Nieostre zdjęcie');
      expect(result.userId, 'd1');
      final request = adapter.requests.single;
      expect('${request.method} ${request.path}', 'POST /admin/drivers/d1/documents/doc7/reject');
      expect(jsonDecode(adapter.bodies.single! as String), {'reason': 'Nieostre zdjęcie'});
    });

    test('rides: filters are sent, dates always in UTC (the API needs a timezone)', () async {
      final from = DateTime(2026, 12, 1);
      final to = DateTime(2026, 12, 3);
      final page = await repository.rides(
        RideFilter(status: RideStatus.completed, regionId: 'reg-w', dateFrom: from, dateTo: to),
        offset: 25,
      );
      expect(page.items.single.price, 6693);
      final query = adapter.requests.single.uri.queryParameters;
      expect(query['status'], 'completed');
      expect(query['region_id'], 'reg-w');
      expect(query['offset'], '25');
      expect(query['limit'], '25');
      expect(DateTime.parse(query['date_from']!), from.toUtc());
      expect(query['date_from'], endsWith('Z'));
      expect(DateTime.parse(query['date_to']!), to.toUtc());
    });

    test('rides without filters send no filter parameters', () async {
      await repository.rides(const RideFilter());
      expect(
        adapter.requests.single.uri.queryParameters.keys,
        unorderedEquals(['limit', 'offset']),
      );
    });

    test('regions and tariffs', () async {
      expect((await repository.regions()).single.name, 'Gmina Wieliczka');
      expect((await repository.tariffs('reg-w')).single.baseFare, 800);
      expect(adapter.requests.last.path, '/admin/regions/reg-w/tariffs');
    });
  });
}
