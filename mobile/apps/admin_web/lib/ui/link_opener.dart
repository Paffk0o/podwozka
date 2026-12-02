import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

typedef LinkOpener = void Function(Uri url);

/// Opens a link in a new browser tab (overridden in tests).
final linkOpenerProvider = Provider<LinkOpener>(
  (ref) =>
      (url) => launchUrl(url, webOnlyWindowName: '_blank'),
);
