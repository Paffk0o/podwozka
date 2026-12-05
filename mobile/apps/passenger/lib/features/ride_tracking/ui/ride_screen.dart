import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

import '../../payment/payment_sheet_service.dart';
import '../providers/active_ride_controller.dart';
import '../providers/ride_stage.dart';
import 'ride_widgets.dart';

/// Ride in progress: waiting for a driver → tracking with ETA → summary and rating.
class RideScreen extends ConsumerWidget {
  const RideScreen({required this.tracked, super.key});

  final TrackedRide tracked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ride = tracked.ride;
    final stage = tracked.stage;
    final pickup = ride.pickup.toLatLng();
    final destination = ride.destination.toLatLng();
    final route = decodePolyline(ride.routePolyline);
    final driverLocation = stage.showsDriver ? tracked.driverLocation : null;
    final connection = ref.watch(wsConnectionStateProvider).value;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(stage.title),
        automaticallyImplyLeading: false,
        bottom: connection == WsConnectionState.waitingToReconnect
            ? PreferredSize(
                preferredSize: const Size.fromHeight(24),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(Space.md, 0, Space.md, Space.xxs),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Łączenie z serwerem…',
                      style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.error),
                    ),
                  ),
                ),
              )
            : null,
      ),
      body: Column(
        children: [
          Expanded(
            child: PodwozkaMap(
              pins: [
                if (stage != PassengerStage.inProgress) MapPin(pickup, MapPinKind.pickup),
                MapPin(destination, MapPinKind.destination),
                if (driverLocation != null) MapPin(driverLocation, MapPinKind.driver),
              ],
              route: route.isNotEmpty ? route : [pickup, destination],
              padding: const EdgeInsets.all(56),
              attributionAlignment: Alignment.topRight,
            ),
          ),
          PodwozkaSheet(
            child: stage.isFinished ? _Finished(tracked: tracked) : _InProgress(tracked: tracked),
          ),
        ],
      ),
    );
  }
}

/// Spinner used instead of an icon inside a button while a request is running.
const _buttonSpinner = SizedBox.square(
  dimension: 20,
  child: CircularProgressIndicator(strokeWidth: 2),
);

class _InProgress extends ConsumerStatefulWidget {
  const _InProgress({required this.tracked});

  final TrackedRide tracked;

  @override
  ConsumerState<_InProgress> createState() => _InProgressState();
}

class _InProgressState extends ConsumerState<_InProgress> {
  bool _cancelling = false;

  Future<void> _cancel() async {
    final reason = await confirmCancel(context);
    if (reason == null || !mounted) return;
    setState(() => _cancelling = true);
    try {
      await ref.read(activeRideProvider.notifier).cancel(reason: reason);
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorMessage(e))));
      }
    } finally {
      if (mounted) setState(() => _cancelling = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tracked = widget.tracked;
    final ride = tracked.ride;
    final stage = tracked.stage;
    final driver = ride.driver;
    final eta = tracked.etaSeconds;
    final etaText = switch (stage) {
      PassengerStage.driverAssigned || PassengerStage.driverArriving when eta != null =>
        'Kierowca będzie za ok. ${formatDuration(eta)}',
      PassengerStage.inProgress when eta != null => 'Do celu ok. ${formatDuration(eta)}',
      PassengerStage.driverArrived => 'Wyjdź do kierowcy — czeka w miejscu odbioru.',
      PassengerStage.searching => 'Wysłaliśmy zlecenie do najbliższych kierowców.',
      _ => null,
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (stage == PassengerStage.awaitingPayment)
          _PaymentPanel(tracked: tracked)
        else ...[
          Align(alignment: Alignment.centerLeft, child: RideStatusChip(ride.status)),
          if (etaText != null) ...[
            const SizedBox(height: Space.xs),
            Text(etaText, style: theme.textTheme.headlineSmall),
          ],
          if (stage == PassengerStage.searching) ...[
            const SizedBox(height: Space.sm),
            const LinearProgressIndicator(),
          ],
        ],
        if (driver != null) ...[const SizedBox(height: Space.sm), DriverCard(driver: driver)],
        const SizedBox(height: Space.sm),
        RideRouteSummary(ride: ride),
        if (ride.paymentMethod == PaymentMethod.cash && !stage.isFinished) ...[
          const SizedBox(height: Space.sm),
          const InlineMessage('Zapłać kierowcy gotówką po dojechaniu na miejsce.'),
        ],
        if (stage.canCancel) ...[
          const SizedBox(height: Space.sm),
          OutlinedButton.icon(
            onPressed: _cancelling ? null : _cancel,
            icon: const Icon(Icons.close),
            label: const Text('Anuluj przejazd'),
          ),
        ],
      ],
    );
  }
}

/// Card/BLIK ride before the server confirms the payment. Shows only what the server knows
/// (`payment_status`) plus where the user is in the PaymentSheet.
class _PaymentPanel extends ConsumerWidget {
  const _PaymentPanel({required this.tracked});

  final TrackedRide tracked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final failed = tracked.ride.paymentStatus == PaymentStatus.failed;
    final presenting = tracked.paymentPhase == PaymentPhase.presenting;
    final interrupted = tracked.paymentPhase == PaymentPhase.interrupted;
    final message = tracked.paymentMessage ?? 'Płatność nie powiodła się.';
    // `client_secret` lives only in memory: after a restart the payment cannot be resumed.
    if (!presenting && !tracked.canRetryPayment && !interrupted) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const InlineMessage(paymentResumeLostMessage, kind: InlineMessageKind.error),
          const SizedBox(height: Space.xs),
          Text(
            'Jeśli płatność nie zostanie potwierdzona w ciągu 15 minut, przejazd zostanie anulowany.',
            style: theme.textTheme.bodyMedium,
          ),
        ],
      );
    }
    if (!presenting && (failed || interrupted)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InlineMessage(
            failed && !interrupted ? 'Płatność nie powiodła się.' : message,
            kind: InlineMessageKind.error,
          ),
          const SizedBox(height: Space.xs),
          Text(
            tracked.canRetryPayment
                ? 'Możesz spróbować ponownie albo anulować przejazd.'
                : paymentResumeLostMessage,
            style: theme.textTheme.bodyMedium,
          ),
          if (tracked.canRetryPayment) ...[
            const SizedBox(height: Space.sm),
            FilledButton.icon(
              onPressed: () => ref
                  .read(activeRideProvider.notifier)
                  .payNow(brightness: Theme.of(context).brightness),
              icon: const Icon(Icons.credit_card),
              label: const Text('Spróbuj ponownie'),
            ),
          ],
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const LinearProgressIndicator(),
        const SizedBox(height: Space.sm),
        Text(
          presenting ? 'Otwieramy płatność…' : 'Potwierdzamy płatność…',
          style: theme.textTheme.headlineSmall,
        ),
        Text(
          presenting
              ? 'Dokończ płatność w oknie Stripe.'
              : 'Czekamy na potwierdzenie z banku. To zajmie chwilę.',
          style: theme.textTheme.bodyMedium,
        ),
      ],
    );
  }
}

class _Finished extends ConsumerStatefulWidget {
  const _Finished({required this.tracked});

  final TrackedRide tracked;

  @override
  ConsumerState<_Finished> createState() => _FinishedState();
}

class _FinishedState extends ConsumerState<_Finished> {
  int _stars = 0;
  final _comment = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _rate() async {
    setState(() => _sending = true);
    try {
      await ref
          .read(activeRideProvider.notifier)
          .rateDriver(
            stars: _stars,
            comment: _comment.text.trim().isEmpty ? null : _comment.text.trim(),
          );
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorMessage(e))));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tracked = widget.tracked;
    final ride = tracked.ride;
    final stage = tracked.stage;
    final dismiss = ref.read(activeRideProvider.notifier).dismiss;

    if (stage != PassengerStage.completed) {
      final message = switch (stage) {
        PassengerStage.noDriver => 'Nikt z kierowców nie mógł teraz przyjąć kursu. Spróbuj za chwilę albo zarezerwuj przejazd na później.',
        PassengerStage.cancelledByDriver =>
          'Przepraszamy — kierowca musiał anulować przejazd. Zamów ponownie, znajdziemy innego.',
        _ when paymentNotConfirmed(ride) =>
          'Płatność nie została potwierdzona w ciągu 15 minut, więc przejazd został anulowany. '
              'Nic nie pobraliśmy. Zamów ponownie.',
        _ => 'Przejazd został anulowany.',
      };
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(alignment: Alignment.centerLeft, child: RideStatusChip(ride.status)),
          const SizedBox(height: Space.xs),
          Text(message, style: theme.textTheme.titleLarge),
          if (ride.paymentMethod != PaymentMethod.cash) ...[
            const SizedBox(height: Space.xs),
            Text('Płatność: ${paymentSummary(ride)}', style: theme.textTheme.bodyMedium),
          ],
          const SizedBox(height: Space.md),
          FilledButton.icon(
            onPressed: dismiss,
            icon: const Icon(Icons.refresh),
            label: const Text('Zamów ponownie'),
          ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(alignment: Alignment.centerLeft, child: RideStatusChip(ride.status)),
        const SizedBox(height: Space.xxs),
        Text(
          '${ride.paymentMethod == PaymentMethod.cash ? 'Do zapłaty' : 'Cena'}: '
          '${formatMoney(ride.price)}',
          style: theme.textTheme.headlineLarge,
        ),
        Text(
          '${formatDistance(ride.distanceM)} · ${formatDuration(ride.durationS)} · '
          '${paymentSummary(ride)}',
          style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: Space.md),
        if (tracked.rated)
          Text(
            'Dziękujemy za ocenę!',
            textAlign: TextAlign.center,
            style: theme.textTheme.titleLarge,
          )
        else ...[
          Text(
            ride.driver == null
                ? 'Jak oceniasz przejazd?'
                : 'Jak oceniasz kierowcę ${ride.driver!.fullName}?',
            style: theme.textTheme.titleLarge,
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: RatingStars(value: _stars, onChanged: (v) => setState(() => _stars = v)),
          ),
          if (_stars > 0) ...[
            PodwozkaTextField(
              controller: _comment,
              label: 'Komentarz (opcjonalnie)',
              hint: 'Napisz kilka słów…',
              maxLength: 500,
              maxLines: 2,
            ),
            const SizedBox(height: Space.xs),
            FilledButton.tonalIcon(
              onPressed: _sending ? null : _rate,
              icon: _sending ? _buttonSpinner : null,
              label: const Text('Wyślij ocenę'),
            ),
          ],
        ],
        const SizedBox(height: Space.xs),
        TextButton(onPressed: dismiss, child: const Text('Gotowe')),
      ],
    );
  }
}
