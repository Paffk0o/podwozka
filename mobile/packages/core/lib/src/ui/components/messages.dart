import 'package:flutter/material.dart';

import '../tokens.dart';

enum InlineMessageKind { info, error, success }

/// Message inside the content (Figma „Inline message”): a hint, an API/validation error or a
/// confirmation. Always with an icon, never colour alone.
class InlineMessage extends StatelessWidget {
  const InlineMessage(this.text, {this.kind = InlineMessageKind.info, super.key});

  final String text;
  final InlineMessageKind kind;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (background, foreground, icon) = switch (kind) {
      InlineMessageKind.info => (
        scheme.tertiaryContainer,
        scheme.onTertiaryContainer,
        Icons.info_outline,
      ),
      InlineMessageKind.error => (scheme.errorContainer, scheme.onErrorContainer, Icons.error),
      InlineMessageKind.success => (
        scheme.secondaryContainer,
        scheme.onSecondaryContainer,
        Icons.check_circle_outline,
      ),
    };
    return DecoratedBox(
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(Radii.md)),
      child: Padding(
        padding: const EdgeInsets.all(Space.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: foreground),
            const SizedBox(width: Space.xs),
            Expanded(
              child: Text(
                text,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: foreground),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _StateKind { loading, error, empty }

/// Loading, error and empty state of a screen with data (Figma „State view”).
class StateView extends StatelessWidget {
  const StateView.loading({this.message, super.key})
    : _kind = _StateKind.loading,
      icon = null,
      actionLabel = null,
      actionIcon = null,
      onAction = null;

  /// [message] comes from `apiErrorMessage`; the retry button is shown with [onRetry].
  const StateView.error({required String this.message, VoidCallback? onRetry, super.key})
    : _kind = _StateKind.error,
      icon = Icons.error,
      actionLabel = 'Spróbuj ponownie',
      actionIcon = Icons.refresh,
      onAction = onRetry;

  const StateView.empty({
    required String this.message,
    this.icon = Icons.history,
    this.actionLabel,
    this.actionIcon,
    this.onAction,
    super.key,
  }) : _kind = _StateKind.empty;

  final _StateKind _kind;
  final String? message;
  final IconData? icon;
  final String? actionLabel;
  final IconData? actionIcon;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isError = _kind == _StateKind.error;
    final action = onAction;
    final label = actionLabel;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: Space.lg, vertical: Space.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_kind == _StateKind.loading)
              const CircularProgressIndicator()
            else
              Container(
                width: 88,
                height: 88,
                decoration: BoxDecoration(
                  color: isError ? scheme.errorContainer : scheme.secondaryContainer,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  icon,
                  size: 44,
                  color: isError ? scheme.onErrorContainer : scheme.onSecondaryContainer,
                ),
              ),
            if (message != null) ...[
              const SizedBox(height: Space.md),
              Text(message!, textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
            ],
            if (action != null && label != null) ...[
              const SizedBox(height: Space.md),
              SizedBox(
                width: 240,
                child: isError
                    ? FilledButton.icon(
                        onPressed: action,
                        icon: Icon(actionIcon),
                        label: Text(label),
                      )
                    : FilledButton.tonalIcon(
                        onPressed: action,
                        icon: actionIcon == null ? null : Icon(actionIcon),
                        label: Text(label),
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
