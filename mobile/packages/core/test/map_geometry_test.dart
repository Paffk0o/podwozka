@Tags(['unit'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

void main() {
  group('Map: polyline decoding and coordinates', () {
    group('decodePolyline', () {
      test('decodes the reference example from the Google documentation', () {
        final points = decodePolyline('_p~iF~ps|U_ulLnnqC_mqNvxq`@');
        expect(points, hasLength(3));
        expect(points[0].latitude, closeTo(38.5, 1e-6));
        expect(points[0].longitude, closeTo(-120.2, 1e-6));
        expect(points[1].latitude, closeTo(40.7, 1e-6));
        expect(points[1].longitude, closeTo(-120.95, 1e-6));
        expect(points[2].latitude, closeTo(43.252, 1e-6));
        expect(points[2].longitude, closeTo(-126.453, 1e-6));
      });

      test('missing or truncated polyline → no route (straight line fallback)', () {
        expect(decodePolyline(null), isEmpty);
        expect(decodePolyline(''), isEmpty);
        expect(decodePolyline('_p~iF~ps'), isEmpty);
      });
    });

    test('converts API places and map coordinates both ways', () {
      final place = Place(location: GeoPoint(lat: 50.1, lng: 19.9), address: 'Rynek 1');
      expect(place.toLatLng(), const LatLng(50.1, 19.9));
      expect(const LatLng(50.1, 19.9).toGeoPoint().lat, 50.1);
    });
  });
}
