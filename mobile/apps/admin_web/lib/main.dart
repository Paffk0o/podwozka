import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:podwozka_core/podwozka_core.dart';

import 'app.dart';
import 'auth/browser_environment_web.dart';
import 'bootstrap.dart';
import 'ui/pdf_preview.dart';
import 'ui/pdf_preview_web.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initPodwozkaFormatting();
  final overrides = await bootstrapAdmin(
    browser: const WebBrowserEnvironment(),
    httpClient: http.Client(),
  );
  runApp(
    ProviderScope(
      retry: noAutoRetry,
      overrides: [...overrides, pdfPreviewBuilderProvider.overrideWithValue(browserPdfPreview)],
      child: const AdminApp(),
    ),
  );
}
