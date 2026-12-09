import 'package:flutter/material.dart';

import 'tokens.dart';

/// Hero of the sign-in screens: icon tile, title and subtitle (centered).
/// [compact] shrinks the tile for long forms (registration).
class AuthHero extends StatelessWidget {
  const AuthHero({required this.title, required this.subtitle, this.compact = false, super.key});

  final String title;
  final String subtitle;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tile = compact ? 72.0 : 120.0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: tile,
          height: tile,
          decoration: BoxDecoration(
            color: scheme.primaryContainer,
            borderRadius: BorderRadius.circular(compact ? 22 : 36),
          ),
          child: Icon(
            Icons.local_taxi_rounded,
            size: compact ? 44 : 72,
            color: scheme.onPrimaryContainer,
          ),
        ),
        const SizedBox(height: Space.md),
        Text(
          title,
          style: compact ? theme.textTheme.headlineMedium : theme.textTheme.headlineLarge,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: Space.md),
        Text(
          subtitle,
          style: theme.textTheme.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

/// Scrollable, centered, narrow column for a sign-in form. Scrolls when the keyboard covers
/// part of the screen (the form never overflows) and stays centered when there is room.
class AuthScrollLayout extends StatelessWidget {
  const AuthScrollLayout({required this.child, this.appBar, super.key});

  final Widget child;
  final PreferredSizeWidget? appBar;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: appBar,
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.symmetric(horizontal: Space.lg, vertical: Space.lg),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight - 2 * Space.lg),
            child: Center(
              child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 480), child: child),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Spinner for the primary button while a request runs.
class ButtonSpinner extends StatelessWidget {
  const ButtonSpinner({super.key});

  @override
  Widget build(BuildContext context) =>
      const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2));
}
