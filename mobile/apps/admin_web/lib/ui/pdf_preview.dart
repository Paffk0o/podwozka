import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Draws the PDF behind [url] inside the page (a dialog of the panel, never a new tab).
/// Behind a provider so widget tests run on the Dart VM; `main.dart` overrides it with the
/// browser implementation (`pdf_preview_web.dart`).
typedef PdfPreviewBuilder = Widget Function(BuildContext context, String url);

final pdfPreviewBuilderProvider = Provider<PdfPreviewBuilder>(
  (ref) =>
      (context, url) => const Center(child: Text('Podgląd PDF działa tylko w przeglądarce.')),
);
