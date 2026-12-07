@Tags(['widget'])
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_core/podwozka_core.dart';

/// 1×1 transparent PNG — tiles without network access.
final _transparentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

class _OfflineTiles extends TileProvider {
  int requests = 0;

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    requests++;
    return MemoryImage(_transparentPng);
  }
}

Future<_OfflineTiles> _pumpMap(WidgetTester tester, PodwozkaMap map) async {
  final tiles = _OfflineTiles();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        mapTilesProvider.overrideWithValue(
          MapTilesConfig(
            urlTemplate: 'https://tiles.test/{z}/{x}/{y}.png',
            userAgentPackageName: 'pl.podwozka.test',
            tileProvider: tiles,
          ),
        ),
      ],
      child: MaterialApp(home: Scaffold(body: map)),
    ),
  );
  await tester.pump(const Duration(milliseconds: 500));
  return tiles;
}

void main() {
  group('Map widget: pins, attribution, tiles', () {
    testWidgets('shows pins, OSM attribution and loads tiles through the configured provider', (
      tester,
    ) async {
      final tiles = await _pumpMap(
        tester,
        const PodwozkaMap(
          pins: [
            MapPin(LatLng(50.06, 19.94), MapPinKind.pickup),
            MapPin(LatLng(50.08, 19.98), MapPinKind.destination),
            MapPin(LatLng(50.07, 19.95), MapPinKind.driver),
          ],
          route: [LatLng(50.06, 19.94), LatLng(50.08, 19.98)],
        ),
      );

      expect(find.byIcon(Icons.trip_origin), findsOneWidget); // pickup
      expect(find.byIcon(Icons.place), findsOneWidget); // destination
      expect(find.byIcon(Icons.local_taxi), findsOneWidget); // driver
      expect(find.text('© OpenStreetMap'), findsOneWidget);
      expect(find.byType(PolylineLayer), findsOneWidget);
      expect(tiles.requests, greaterThan(0));
    });

    testWidgets('tap on the map reports the coordinates (pin dropping)', (tester) async {
      LatLng? tapped;
      await _pumpMap(
        tester,
        PodwozkaMap(center: const LatLng(50.06, 19.94), onTap: (point) => tapped = point),
      );

      await tester.tapAt(tester.getCenter(find.byType(FlutterMap)));
      await tester.pump(const Duration(milliseconds: 500));

      expect(tapped, isNotNull);
      expect(tapped!.latitude, closeTo(50.06, 0.01));
      expect(tapped!.longitude, closeTo(19.94, 0.01));
    });
  });
}
