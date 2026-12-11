import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../router.dart';
import '../../documents/document_alert_banner.dart';
import '../../documents/document_slots.dart';
import '../../onboarding/providers/onboarding_controller.dart';
import '../providers/ride_flow.dart';
import '../providers/work_controller.dart';

/// Map + online switch + the panel for the current situation (offer / ride / idle).
class WorkPanelScreen extends ConsumerWidget {
  const WorkPanelScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final work = ref.watch(workProvider);
    return switch (work) {
      AsyncData(:final value) => _WithDocumentBanner(child: _Work(state: value)),
      AsyncError(:final error) when !work.isLoading => StateView.error(
        message: apiErrorMessage(error),
        onRetry: () => ref.invalidate(workProvider),
      ),
      _ when work.value != null => _WithDocumentBanner(child: _Work(state: work.value!)),
      _ => const StateView.loading(),
    };
  }
}

/// Expired / expiring documents above the work panel. It takes room from the map (never from
/// the sheet with the offer or the ride) and is capped, so small screens do not overflow.
class _WithDocumentBanner extends ConsumerWidget {
  const _WithDocumentBanner({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = ref.watch(todayProvider);
    final profile = ref.watch(workProvider.select((s) => s.value?.current.profile));
    final alerts = documentAlerts(profile, today);
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        children: [
          DocumentAlertBanner(
            alerts: alerts,
            maxHeight: constraints.maxHeight * 0.25,
            onTap: () => context.push(Routes.documents),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

/// Runs a controller action and shows API errors as a Polish snackbar.
Future<void> runAction(BuildContext context, Future<void> Function() action) async {
  final messenger = ScaffoldMessenger.of(context);
  final container = ProviderScope.containerOf(context, listen: false);
  try {
    await action();
  } on GoOnlineException catch (e) {
    final access = e.access;
    messenger.showSnackBar(
      SnackBar(
        content: Text(e.message),
        action: access != null && access.needsSettings
            ? SnackBarAction(
                label: 'Otwórz ustawienia',
                onPressed: () => unawaited(
                  openLocationAccessSettings(container.read(locationServiceProvider), access),
                ),
              )
            : null,
      ),
    );
  } on Object catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(apiErrorMessage(e))));
  }
}

class _Work extends ConsumerWidget {
  const _Work({required this.state});

  final WorkState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(myFixProvider).value;
    final ride = state.ride;
    final offer = state.offer;
    final shown = offer?.ride ?? ride;
    final stage = ride == null ? null : driverStage(ride);
    final pins = <MapPin>[
      if (me != null) MapPin(me.toLatLng(), MapPinKind.driver),
      if (shown != null && stage != DriverStage.inProgress)
        MapPin(shown.pickup.toLatLng(), MapPinKind.pickup),
      if (shown != null) MapPin(shown.destination.toLatLng(), MapPinKind.destination),
    ];
    final route = shown == null ? const <LatLng>[] : decodePolyline(shown.routePolyline);
    return MapWithSheet(
      map: PodwozkaMap(
        center: me?.toLatLng(),
        pins: pins,
        route: shown == null
            ? const []
            : route.isNotEmpty
            ? route
            : [shown.pickup.toLatLng(), shown.destination.toLatLng()],
        padding: const EdgeInsets.all(56),
        attributionAlignment: Alignment.topRight,
      ),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 200),
        child: switch (state) {
          WorkState(offer: final o?) => OfferCard(offer: o, busy: state.busy),
          WorkState(ride: final r?) => RidePanel(ride: r, busy: state.busy),
          _ => _IdlePanel(state: state),
        },
      ),
    );
  }
}

class _IdlePanel extends ConsumerWidget {
  const _IdlePanel({required this.state});

  final WorkState state;

  Future<void> _toggle(BuildContext context, WidgetRef ref, bool online) async {
    final controller = ref.read(workProvider.notifier);
    if (!online) return runAction(context, controller.goOffline);
    final agreed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Przejść w tryb online?'),
        content: const Text(
          'Gdy jesteś online, Podwózka korzysta z Twojej lokalizacji — także wtedy, gdy aplikacja '
          'działa w tle — żeby przydzielać Ci najbliższe kursy i pokazywać pasażerowi, gdzie jesteś. '
          'Przez cały ten czas zobaczysz powiadomienie „Jesteś online”. Po przejściu w tryb offline '
          'lokalizacja przestaje być wysyłana.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Nie teraz'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Rozumiem, włącz'),
          ),
        ],
      ),
    );
    if (agreed == true && context.mounted) await runAction(context, controller.goOnline);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final next = state.current.nextScheduledRide;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OnlineSwitchCard(
          title: state.online ? 'Jesteś online' : 'Jesteś offline',
          subtitle: state.online
              ? 'Czekasz na zlecenia w swojej gminie…'
              : 'Włącz, aby otrzymywać zlecenia.',
          value: state.online,
          onChanged: state.busy ? null : (value) => _toggle(context, ref, value),
        ),
        if (state.online) ...[const SizedBox(height: Space.sm), const LinearProgressIndicator()],
        if (state.locationProblem case final problem?) ...[
          const SizedBox(height: Space.sm),
          InlineMessage(problem, kind: InlineMessageKind.error),
        ],
        if (next != null) ...[
          const SizedBox(height: Space.sm),
          PodwozkaListItem(
            icon: Icons.event,
            title: 'Najbliższa rezerwacja: ${formatDateTime(next.scheduledAt ?? next.requestedAt)}',
            subtitle: Text(
              '${next.pickup.address} → ${next.destination.address}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ],
    );
  }
}

/// New offer with a 20 s countdown (the server decides when it expires).
class OfferCard extends ConsumerStatefulWidget {
  const OfferCard({required this.offer, required this.busy, super.key});

  final RideOffer offer;
  final bool busy;

  @override
  ConsumerState<OfferCard> createState() => _OfferCardState();
}

class _OfferCardState extends ConsumerState<OfferCard> {
  static const _offerSeconds = 20;
  late Timer _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _ticker.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final offer = widget.offer;
    final ride = offer.ride;
    final left = offerSecondsLeft(offer.expiresAt).clamp(0, _offerSeconds);
    final controller = ref.read(workProvider.notifier);
    return OfferCardView(
      secondsLeft: left,
      progress: left / _offerSeconds,
      subtitle:
          'Odbiór za ok. ${formatDuration(offer.pickupEtaS)} · ${formatDistance(offer.pickupDistanceM)} od Ciebie',
      price: formatMoney(ride.price),
      meta:
          '${formatDistance(ride.distanceM)} · ${formatDuration(ride.durationS)} · ${paymentLabel(ride.paymentMethod)}',
      pickup: ride.pickup.address,
      destination: ride.destination.address,
      notes: [?paidInAppNote(ride), if (ride.passengerNote != null) 'Uwagi: ${ride.passengerNote}'],
      onDecline: widget.busy ? null : () => runAction(context, controller.declineOffer),
      onAccept: widget.busy ? null : () => runAction(context, controller.acceptOffer),
    );
  }
}

/// Active ride: passenger, „Nawiguj”, the next step, cancellation; then cash and rating.
class RidePanel extends ConsumerWidget {
  const RidePanel({required this.ride, required this.busy, super.key});

  final Ride ride;
  final bool busy;

  /// Passenger card with the call button (null phone = no button).
  Widget _passengerCard(RidePassengerInfo passenger) => PersonCard(
    name: passenger.fullName,
    ratingText: passenger.ratingAvg == null
        ? 'Nowy pasażer'
        : '★ ${passenger.ratingAvg!.toStringAsFixed(1).replaceAll('.', ',')}',
    callTooltip: 'Zadzwoń do pasażera',
    onCall: passenger.phone == null
        ? null
        : () => launchUrl(Uri(scheme: 'tel', path: passenger.phone)),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final stage = driverStage(ride);
    final controller = ref.read(workProvider.notifier);
    final passenger = ride.passenger;
    final step = nextAction(ride);

    if (stage == DriverStage.collectCash) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AmountCard(
            label: driverStageTitle(stage),
            caption: 'Pobierz od pasażera gotówką:',
            amount: formatMoney(ride.price),
            cash: true,
          ),
          if (passenger != null) ...[const SizedBox(height: Space.sm), _passengerCard(passenger)],
          const SizedBox(height: Space.sm),
          FilledButton.icon(
            onPressed: busy ? null : () => runAction(context, controller.confirmCash),
            icon: const Icon(Icons.payments),
            label: const Text('Potwierdzam odbiór gotówki'),
          ),
        ],
      );
    }
    if (stage == DriverStage.ratePassenger) return _RatePassenger(ride: ride, busy: busy);
    if (stage == DriverStage.cancelled) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            ride.status == RideStatus.cancelledByPassenger
                ? 'Pasażer anulował kurs'
                : driverStageTitle(stage),
            style: theme.textTheme.headlineSmall,
          ),
          const SizedBox(height: Space.sm),
          FilledButton(onPressed: controller.dismissFinished, child: const Text('Wróć do zleceń')),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(driverStageTitle(stage), style: theme.textTheme.headlineSmall)),
            Text(formatMoney(ride.price), style: theme.textTheme.titleLarge),
          ],
        ),
        const SizedBox(height: Space.xs),
        _Addresses(ride: ride, highlightDestination: stage == DriverStage.inProgress),
        if (passenger != null) ...[const SizedBox(height: Space.sm), _passengerCard(passenger)],
        if (paidInAppNote(ride) case final note?) ...[
          const SizedBox(height: Space.sm),
          InlineMessage(note),
        ],
        if (ride.passengerNote != null) ...[
          const SizedBox(height: Space.sm),
          InlineMessage('Uwagi: ${ride.passengerNote}'),
        ],
        const SizedBox(height: Space.sm),
        Row(
          children: [
            Expanded(child: NavigateButton(target: navigationTarget(ride).toLatLng())),
            if (driverCanCancel(ride)) ...[
              const SizedBox(width: Space.xs),
              IconButton(
                tooltip: 'Anuluj kurs',
                icon: const Icon(Icons.cancel_outlined),
                onPressed: busy ? null : () => _cancel(context, ref),
              ),
            ],
          ],
        ),
        if (step != null) ...[
          const SizedBox(height: Space.xs),
          FilledButton(
            onPressed: busy ? null : () => runAction(context, controller.advance),
            child: Text(step.label),
          ),
        ],
      ],
    );
  }

  Future<void> _cancel(BuildContext context, WidgetRef ref) async {
    const reasons = ['Awaria auta', 'Nie mogę dojechać', 'Pasażer nie przyszedł', 'Inny powód'];
    final reason = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Anulować kurs?'),
        children: [
          for (final r in reasons)
            SimpleDialogOption(onPressed: () => Navigator.pop(context, r), child: Text(r)),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context),
            child: Text(
              'Nie anuluj',
              style: TextStyle(color: Theme.of(context).colorScheme.primary),
            ),
          ),
        ],
      ),
    );
    if (reason != null && context.mounted) {
      await runAction(context, () => ref.read(workProvider.notifier).cancelRide(reason));
    }
  }
}

/// Opens Google Maps or Waze with the route to [target].
class NavigateButton extends StatelessWidget {
  const NavigateButton({required this.target, super.key});

  final LatLng target;

  Future<void> _open(BuildContext context, NavigationApp app) async {
    for (final uri in navigationUris(target, app)) {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Nie udało się otworzyć nawigacji.')));
    }
  }

  @override
  Widget build(BuildContext context) => MenuAnchor(
    menuChildren: [
      MenuItemButton(
        onPressed: () => _open(context, NavigationApp.googleMaps),
        child: const Text('Google Maps'),
      ),
      MenuItemButton(
        onPressed: () => _open(context, NavigationApp.waze),
        child: const Text('Waze'),
      ),
    ],
    builder: (context, controller, _) => FilledButton.tonalIcon(
      onPressed: () => controller.isOpen ? controller.close() : controller.open(),
      icon: const Icon(Icons.navigation),
      label: const Text('Nawiguj'),
    ),
  );
}

class _RatePassenger extends ConsumerStatefulWidget {
  const _RatePassenger({required this.ride, required this.busy});

  final Ride ride;
  final bool busy;

  @override
  ConsumerState<_RatePassenger> createState() => _RatePassengerState();
}

class _RatePassengerState extends ConsumerState<_RatePassenger> {
  int _stars = 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final controller = ref.read(workProvider.notifier);
    final name = widget.ride.passenger?.fullName;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Kurs zakończony · ${formatMoney(widget.ride.price)}',
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: Space.xs),
        Text(
          name == null ? 'Oceń pasażera' : 'Oceń pasażera: $name',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyLarge,
        ),
        Center(
          child: RatingStars(value: _stars, onChanged: (star) => setState(() => _stars = star)),
        ),
        Row(
          children: [
            Expanded(
              child: TextButton(onPressed: controller.dismissFinished, child: const Text('Pomiń')),
            ),
            Expanded(
              flex: 2,
              child: FilledButton(
                onPressed: _stars == 0 || widget.busy
                    ? null
                    : () => runAction(context, () => controller.ratePassenger(stars: _stars)),
                child: const Text('Wyślij ocenę'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Addresses extends StatelessWidget {
  const _Addresses({required this.ride, this.highlightDestination = false});

  final Ride ride;
  final bool highlightDestination;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final base = Theme.of(context).textTheme.bodyLarge!;
    final bold = base.copyWith(fontWeight: FontWeight.w700);
    return Column(
      children: [
        IconLine(
          icon: Icons.trip_origin,
          color: scheme.primary,
          text: ride.pickup.address,
          style: highlightDestination ? base : bold,
          maxLines: 2,
        ),
        const SizedBox(height: Space.xxs),
        IconLine(
          icon: Icons.place,
          color: scheme.error,
          text: ride.destination.address,
          style: highlightDestination ? bold : base,
          maxLines: 2,
        ),
      ],
    );
  }
}

/// Card/BLIK rides are paid in the passenger's app — the driver never takes money.
/// null for cash (the driver collects it after the ride).
String? paidInAppNote(Ride ride) => switch (ride.paymentMethod) {
  PaymentMethod.cash => null,
  PaymentMethod.card => 'Płatność kartą — opłacone w aplikacji',
  PaymentMethod.blik => 'Płatność BLIK — opłacone w aplikacji',
};

String paymentLabel(PaymentMethod method) => switch (method) {
  PaymentMethod.cash => 'gotówka',
  PaymentMethod.card => 'karta',
  PaymentMethod.blik => 'BLIK',
};
