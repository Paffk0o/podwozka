@Tags(['unit'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the panel CSP lets PDF documents from Blob Storage open in a frame', () {
    final script = File('docker/40-admin-config.sh').readAsStringSync();
    final frameSrc = RegExp(r'; frame-src ([^;"]+)').firstMatch(script)?.group(1)?.split(' ');

    // Without frame-src the <iframe> falls back to default-src 'self' and the browser blocks it.
    expect(frameSrc, contains('https://*.blob.core.windows.net'));
    // Any other site stays blocked, and nobody may frame the panel itself.
    expect(frameSrc, isNot(contains('*')));
    expect(frameSrc, isNot(contains('https:')));
    expect(script, contains("frame-ancestors 'none'"));
  });
}
