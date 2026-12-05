import 'package:flutter/material.dart';

import '../tokens.dart';
import 'messages.dart';
import 'ride_components.dart';

/// Work-mode switch (Figma „Online switch”): big title + hint on a raised card.
class OnlineSwitchCard extends StatelessWidget {
  const OnlineSwitchCard({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final String title;
  final String subtitle;
  final bool value;

  /// null disables the switch (e.g. while a request is running).
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(Radii.lg),
      clipBehavior: Clip.antiAlias,
      child: SwitchListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.xxs),
        title: Text(title, style: theme.textTheme.titleLarge),
        subtitle: Text(
          subtitle,
          style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        value: value,
        onChanged: onChanged,
      ),
    );
  }
}

/// Ride offer for the driver (Figma „Offer card”): countdown ring, price, route, hints, actions.
/// The last [urgentSeconds] seconds are drawn in the error colour.
class OfferCardView extends StatelessWidget {
  const OfferCardView({
    required this.secondsLeft,
    required this.progress,
    required this.subtitle,
    required this.price,
    required this.meta,
    required this.pickup,
    required this.destination,
    required this.onDecline,
    required this.onAccept,
    this.notes = const [],
    this.title = 'Nowe zlecenie',
    this.declineLabel = 'Odrzuć',
    this.acceptLabel = 'Przyjmij',
    super.key,
  });

  static const urgentSeconds = 5;

  final int secondsLeft;

  /// 0..1, share of the countdown left.
  final double progress;
  final String title;
  final String subtitle;
  final String price;
  final String meta;
  final String pickup;
  final String destination;

  /// Hints under the route (passenger note, „opłacone w aplikacji”), one message each.
  final List<String> notes;
  final String declineLabel;
  final String acceptLabel;

  /// null disables the button.
  final VoidCallback? onDecline;
  final VoidCallback? onAccept;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ringColor = secondsLeft <= urgentSeconds ? scheme.error : scheme.primary;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        border: Border.all(color: scheme.primary, width: 2),
        borderRadius: BorderRadius.circular(Radii.xl),
      ),
      child: Padding(
        padding: const EdgeInsets.all(Space.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                SizedBox.square(
                  dimension: 56,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox.expand(
                        child: CircularProgressIndicator(
                          value: progress,
                          strokeWidth: 5,
                          color: ringColor,
                          backgroundColor: scheme.surfaceContainerHighest,
                        ),
                      ),
                      Text(
                        '$secondsLeft',
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: ringColor,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: Space.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.headlineSmall),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: Space.md),
            Text(price, style: context.tokens.displayPrice),
            Text(meta, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
            const SizedBox(height: Space.md),
            IconLine(
              icon: Icons.trip_origin,
              color: scheme.primary,
              text: pickup,
              style: theme.textTheme.bodyLarge,
              maxLines: 2,
            ),
            const SizedBox(height: Space.xs),
            IconLine(
              icon: Icons.place,
              color: scheme.error,
              text: destination,
              style: theme.textTheme.bodyLarge,
              maxLines: 2,
            ),
            for (final line in notes) ...[const SizedBox(height: Space.sm), InlineMessage(line)],
            const SizedBox(height: Space.md),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(onPressed: onDecline, child: Text(declineLabel)),
                ),
                const SizedBox(width: Space.sm),
                Expanded(
                  flex: 2,
                  child: FilledButton(onPressed: onAccept, child: Text(acceptLabel)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Reservation on the board („Przyjmij”) or in „Twoje rezerwacje” ([mine], „Oddaj”).
/// Figma „Reservation card”.
class ReservationCard extends StatelessWidget {
  const ReservationCard({
    required this.when,
    required this.price,
    required this.pickup,
    required this.destination,
    required this.meta,
    required this.actionLabel,
    required this.onAction,
    this.mine = false,
    super.key,
  });

  final String when;
  final String price;
  final String pickup;
  final String destination;
  final String meta;
  final String actionLabel;
  final VoidCallback? onAction;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: mine ? scheme.secondaryContainer : scheme.surfaceContainerLow,
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(Radii.lg),
      ),
      child: Padding(
        padding: const EdgeInsets.all(Space.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.event, color: scheme.primary),
                const SizedBox(width: Space.xs),
                Expanded(child: Text(when, style: theme.textTheme.titleLarge)),
                Text(price, style: theme.textTheme.titleLarge),
              ],
            ),
            const SizedBox(height: Space.sm),
            IconLine(
              icon: Icons.trip_origin,
              color: scheme.primary,
              text: pickup,
              style: theme.textTheme.bodyLarge,
            ),
            const SizedBox(height: Space.xs),
            IconLine(
              icon: Icons.place,
              color: scheme.error,
              text: destination,
              style: theme.textTheme.bodyLarge,
            ),
            const SizedBox(height: Space.sm),
            Text(meta, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
            const SizedBox(height: Space.sm),
            if (mine)
              OutlinedButton(onPressed: onAction, child: Text(actionLabel))
            else
              FilledButton(onPressed: onAction, child: Text(actionLabel)),
          ],
        ),
      ),
    );
  }
}

/// State of a [DocumentRow].
enum DocumentRowStatus { missing, uploading, added, accepted, problem }

/// Onboarding document line (Figma „Document row”): title, hint, status pill (icon + text)
/// and a [trailing] action (add photo). [DocumentRowStatus.problem] draws a red 2 px border.
class DocumentRow extends StatelessWidget {
  const DocumentRow({
    required this.title,
    required this.hint,
    required this.status,
    required this.statusLabel,
    this.trailing,
    this.progress,
    super.key,
  });

  final String title;
  final String hint;
  final DocumentRowStatus status;
  final String statusLabel;
  final Widget? trailing;

  /// Upload progress 0..1 (null = indeterminate) shown while uploading.
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final problem = status == DocumentRowStatus.problem;
    final (background, foreground, icon) = switch (status) {
      DocumentRowStatus.missing => (
        scheme.surfaceContainerHighest,
        scheme.onSurfaceVariant,
        Icons.schedule,
      ),
      DocumentRowStatus.uploading => (
        scheme.tertiaryContainer,
        scheme.onTertiaryContainer,
        Icons.cloud_upload,
      ),
      DocumentRowStatus.added => (
        scheme.secondaryContainer,
        scheme.onSecondaryContainer,
        Icons.check,
      ),
      DocumentRowStatus.accepted => (
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
        Icons.check,
      ),
      DocumentRowStatus.problem => (scheme.errorContainer, scheme.onErrorContainer, Icons.error),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border.all(
          color: problem ? scheme.error : scheme.outlineVariant,
          width: problem ? 2 : 1,
        ),
        borderRadius: BorderRadius.circular(Radii.lg),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.md, Space.sm, Space.xs, Space.sm),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleMedium),
                  Text(
                    hint,
                    style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: Space.xxs),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: background,
                      borderRadius: BorderRadius.circular(Radii.full),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 4, 10, 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(icon, size: 16, color: foreground),
                          const SizedBox(width: Space.xxs),
                          Flexible(
                            child: Text(
                              statusLabel,
                              style: theme.textTheme.labelSmall?.copyWith(color: foreground),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (status == DocumentRowStatus.uploading) ...[
                    const SizedBox(height: Space.xs),
                    LinearProgressIndicator(value: progress),
                  ],
                ],
              ),
            ),
            if (trailing != null) trailing!,
          ],
        ),
      ),
    );
  }
}

/// „label … value” line with a divider underneath (earnings, summaries). Figma „Info row”.
class LabelValueRow extends StatelessWidget {
  const LabelValueRow({required this.label, required this.value, super.key});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.sm),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: theme.textTheme.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
            const SizedBox(width: Space.sm),
            Text(value, style: theme.textTheme.titleMedium),
          ],
        ),
      ),
    );
  }
}

/// Highlighted amount on a coloured card: [label], big [amount], optional [caption].
/// [cash] = the „Pobierz zapłatę” variant (tertiary colours, centred); otherwise the
/// „Na rękę” earnings card (primary container). Figma „Net card” / „Cash due”.
class AmountCard extends StatelessWidget {
  const AmountCard({
    required this.label,
    required this.amount,
    this.caption,
    this.cash = false,
    super.key,
  });

  final String label;
  final String amount;
  final String? caption;
  final bool cash;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final foreground = cash ? scheme.onTertiaryContainer : scheme.onPrimaryContainer;
    final amountStyle = cash ? context.tokens.displayCountdown : context.tokens.displayPrice;
    final labelStyle = cash ? theme.textTheme.headlineSmall : theme.textTheme.labelMedium;
    final captionText = caption;
    final captionWidget = captionText == null
        ? null
        : Text(
            captionText,
            style: (cash ? theme.textTheme.bodyLarge : theme.textTheme.bodyMedium)?.copyWith(
              color: foreground,
            ),
          );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cash ? scheme.tertiaryContainer : scheme.primaryContainer,
        borderRadius: BorderRadius.circular(Radii.lg),
      ),
      child: Padding(
        padding: EdgeInsets.all(cash ? Space.lg : Space.md),
        child: Column(
          crossAxisAlignment: cash ? CrossAxisAlignment.center : CrossAxisAlignment.start,
          children: [
            Text(label, style: labelStyle?.copyWith(color: foreground)),
            // Cash card: caption sits between the label and the amount; earnings: below.
            if (cash) ?captionWidget,
            Text(amount, style: amountStyle.copyWith(color: foreground)),
            if (!cash) ?captionWidget,
          ],
        ),
      ),
    );
  }
}
