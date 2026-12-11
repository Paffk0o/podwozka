import 'package:flutter/material.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'document_slots.dart';

/// Banner about expired / expiring documents; tapping opens „Moje dokumenty”.
/// Capped to [maxHeight] and scrollable, so it never pushes a small screen into overflow.
class DocumentAlertBanner extends StatelessWidget {
  const DocumentAlertBanner({
    required this.alerts,
    required this.onTap,
    required this.maxHeight,
    super.key,
  });

  final List<DocumentAlert> alerts;
  final VoidCallback onTap;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    if (alerts.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.xs, Space.xs, Space.xs, 0),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SingleChildScrollView(
          child: Semantics(
            button: true,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(Radii.md),
              child: InlineMessage(
                [...alerts.map(documentAlertText), 'Dotknij, aby wymienić dokument.'].join('\n'),
                kind: hasExpiredDocument(alerts) ? InlineMessageKind.error : InlineMessageKind.info,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
