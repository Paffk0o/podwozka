import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

/// PDF in the browser's own viewer, embedded as an `<iframe>` pointing at the SAS link.
///
/// Why not a PDF library: nothing to download (no CDN, no wasm bundled into the app, no native
/// build step that breaks `flutter test` on machines without a C toolchain), and an iframe is a
/// plain navigation, so it needs no CORS rule on the storage account. The frame must not be
/// sandboxed — Chrome / Firefox do not start their PDF viewer inside a sandboxed frame.
/// Web-only: imported from `main.dart` only, never from code that runs in tests.
Widget browserPdfPreview(BuildContext context, String url) => HtmlElementView.fromTagName(
  tagName: 'iframe',
  onElementCreated: (element) {
    (element as web.HTMLIFrameElement)
      ..src = url
      ..title = 'Podgląd dokumentu PDF'
      ..style.border = 'none'
      ..style.width = '100%'
      ..style.height = '100%';
  },
);
