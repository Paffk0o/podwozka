import 'package:flutter/material.dart';
import 'package:podwozka_api/podwozka_api.dart';

import '../tokens.dart';

/// Colour family of a [StatusChip].
enum StatusTone { info, neutral, active, positive, error }

/// Status pill: colour + icon + text (never colour alone). Figma „Status chip”.
class StatusChip extends StatelessWidget {
  const StatusChip({required this.label, required this.icon, required this.tone, super.key});

  final String label;
  final IconData icon;
  final StatusTone tone;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (background, foreground) = switch (tone) {
      StatusTone.info => (scheme.tertiaryContainer, scheme.onTertiaryContainer),
      StatusTone.neutral => (scheme.surfaceContainerHighest, scheme.onSurface),
      StatusTone.active => (scheme.primaryContainer, scheme.onPrimaryContainer),
      StatusTone.positive => (scheme.secondaryContainer, scheme.onSecondaryContainer),
      StatusTone.error => (scheme.errorContainer, scheme.onErrorContainer),
    };
    return DecoratedBox(
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(Radii.full)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.sm, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: foreground),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(color: foreground),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Passenger-facing label of a ride status.
String passengerRideStatusLabel(RideStatus status) => switch (status) {
  RideStatus.requested || RideStatus.dispatching => 'Szukamy kierowcy',
  RideStatus.scheduled => 'Rezerwacja',
  RideStatus.accepted => 'Kierowca przypisany',
  RideStatus.driverArriving => 'Kierowca w drodze',
  RideStatus.arrived => 'Kierowca na miejscu',
  RideStatus.inProgress => 'W trakcie',
  RideStatus.completed => 'Zakończony',
  RideStatus.cancelledByPassenger => 'Anulowany przez Ciebie',
  RideStatus.cancelledByDriver => 'Anulowany przez kierowcę',
  RideStatus.noDriver => 'Brak kierowcy',
};

/// [StatusChip] for a [RideStatus] (label from [passengerRideStatusLabel]).
class RideStatusChip extends StatelessWidget {
  const RideStatusChip(this.status, {this.label, super.key});

  final RideStatus status;

  /// Overrides [passengerRideStatusLabel] (the driver app words some statuses differently).
  final String? label;

  @override
  Widget build(BuildContext context) {
    final (icon, tone) = switch (status) {
      RideStatus.requested || RideStatus.dispatching => (Icons.search, StatusTone.info),
      RideStatus.scheduled => (Icons.event, StatusTone.info),
      RideStatus.accepted => (Icons.check, StatusTone.positive),
      RideStatus.driverArriving => (Icons.local_taxi, StatusTone.positive),
      RideStatus.arrived => (Icons.place, StatusTone.active),
      RideStatus.inProgress => (Icons.navigation, StatusTone.active),
      RideStatus.completed => (Icons.check, StatusTone.neutral),
      RideStatus.cancelledByPassenger => (Icons.close, StatusTone.neutral),
      RideStatus.cancelledByDriver => (Icons.close, StatusTone.error),
      RideStatus.noDriver => (Icons.error_outline, StatusTone.error),
    };
    return StatusChip(label: label ?? passengerRideStatusLabel(status), icon: icon, tone: tone);
  }
}

/// One line of an address / info list: a small coloured icon and a text (Figma „Info row”, named IconLine to avoid clashes).
class IconLine extends StatelessWidget {
  const IconLine({
    required this.icon,
    required this.text,
    this.color,
    this.style,
    this.maxLines = 1,
    super.key,
  });

  final IconData icon;
  final String text;
  final Color? color;
  final TextStyle? style;
  final int maxLines;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, size: 20, color: color),
      const SizedBox(width: Space.xs),
      Expanded(
        child: Text(
          text,
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
          style: style ?? Theme.of(context).textTheme.bodyMedium,
        ),
      ),
    ],
  );
}

/// Pickup → destination lines (pickup primary, destination error + emphasised).
class RouteRows extends StatelessWidget {
  const RouteRows({required this.pickup, required this.destination, super.key});

  final String pickup;
  final String destination;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        IconLine(icon: Icons.trip_origin, color: scheme.primary, text: pickup),
        const SizedBox(height: 6),
        IconLine(
          icon: Icons.place,
          color: scheme.error,
          text: destination,
          style: Theme.of(context).textTheme.titleMedium,
        ),
      ],
    );
  }
}

/// Ride summary card (history list, „Twój przejazd”): header (+ optional status chip),
/// route, then meta text and the price. Tappable with [onTap].
class RideCard extends StatelessWidget {
  const RideCard({
    required this.header,
    required this.pickup,
    required this.destination,
    required this.meta,
    required this.price,
    this.status,
    this.onTap,
    super.key,
  });

  final String header;
  final Widget? status;
  final String pickup;
  final String destination;
  final String meta;
  final String price;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.lg),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(Space.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      header,
                      style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
                  if (status != null) ...[
                    const SizedBox(width: Space.xs),
                    Flexible(child: status!),
                  ],
                ],
              ),
              const SizedBox(height: Space.sm),
              RouteRows(pickup: pickup, destination: destination),
              const SizedBox(height: Space.sm),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      meta,
                      style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
                  Text(price, style: theme.textTheme.titleLarge),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Driver (passenger app) or passenger (driver app) with a call button. Figma „Person card”.
class PersonCard extends StatelessWidget {
  const PersonCard({
    required this.name,
    required this.ratingText,
    this.vehicle,
    this.plate,
    this.onCall,
    this.callTooltip = 'Zadzwoń',
    super.key,
  });

  final String name;

  /// „★ 4,8” or „Nowy kierowca”.
  final String ratingText;
  final String? vehicle;
  final String? plate;
  final VoidCallback? onCall;
  final String callTooltip;

  static String initialsOf(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    final first = parts.first.characters.first;
    final last = parts.length > 1 ? parts.last.characters.first : '';
    return (first + last).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(Radii.lg),
      ),
      child: Padding(
        padding: const EdgeInsets.all(Space.sm),
        child: Row(
          children: [
            CircleAvatar(
              radius: 28,
              backgroundColor: scheme.primaryContainer,
              foregroundColor: scheme.onPrimaryContainer,
              child: Text(initialsOf(name), style: theme.textTheme.titleLarge),
            ),
            const SizedBox(width: Space.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, style: theme.textTheme.titleMedium),
                  if (vehicle != null)
                    Text(
                      vehicle!,
                      style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  const SizedBox(height: 2),
                  Wrap(
                    spacing: Space.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(ratingText, style: theme.textTheme.labelMedium),
                      if (plate != null)
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerLowest,
                            border: Border.all(color: scheme.onSurface, width: 1.5),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            child: Text(
                              plate!,
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            if (onCall != null) ...[
              const SizedBox(width: Space.xs),
              IconButton.filled(
                tooltip: callTooltip,
                onPressed: onCall,
                icon: const Icon(Icons.phone),
                style: IconButton.styleFrom(
                  fixedSize: const Size.square(56),
                  backgroundColor: scheme.secondaryContainer,
                  foregroundColor: scheme.onSecondaryContainer,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Up-front price („Cena stała”) with trip meta. Figma „Quote card”.
class QuoteCard extends StatelessWidget {
  const QuoteCard({required this.price, required this.meta, super.key});

  final String price;
  final String meta;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final onContainer = scheme.onPrimaryContainer;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(Radii.lg),
      ),
      child: Padding(
        padding: const EdgeInsets.all(Space.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Cena przejazdu',
                    style: theme.textTheme.labelMedium?.copyWith(color: onContainer),
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(Radii.full),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 4, 10, 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.check, size: 16, color: scheme.primary),
                        const SizedBox(width: Space.xxs),
                        Text(
                          'Cena stała',
                          style: theme.textTheme.labelSmall?.copyWith(color: scheme.primary),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Space.xxs),
            Text(price, style: context.tokens.displayPrice.copyWith(color: onContainer)),
            const SizedBox(height: Space.xxs),
            Text(meta, style: theme.textTheme.bodyMedium?.copyWith(color: onContainer)),
          ],
        ),
      ),
    );
  }
}

/// 1–5 stars, each a 48 px touch target; empty stars in the outline colour. Figma „Rating stars”.
class RatingStars extends StatelessWidget {
  const RatingStars({required this.value, required this.onChanged, super.key});

  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var star = 1; star <= 5; star++)
          IconButton(
            tooltip: '$star/5',
            iconSize: 40,
            icon: const Icon(Icons.star_rounded),
            color: star <= value ? context.tokens.star : scheme.outline,
            onPressed: () => onChanged(star),
          ),
      ],
    );
  }
}
