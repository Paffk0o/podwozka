import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

import '../../../routes.dart';
import '../../payment/payment_sheet_service.dart';
import '../../ride_tracking/providers/active_ride_controller.dart';
import '../providers/order_controller.dart';
import 'place_search_screen.dart';

/// Home when there is no ride in progress: map + „Skąd / Dokąd / Kiedy” + quote + order.
class OrderScreen extends ConsumerStatefulWidget {
  const OrderScreen({super.key});

  @override
  ConsumerState<OrderScreen> createState() => _OrderScreenState();
}

class _OrderScreenState extends ConsumerState<OrderScreen> {
  @override
  void initState() {
    super.initState();
    // Centre on the user and propose their position as the pickup.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (ref.read(orderControllerProvider).myLocation == null) {
        ref.read(orderControllerProvider.notifier).locateMe();
      }
    });
  }

  Future<void> _search({required bool pickup}) async {
    final controller = ref.read(orderControllerProvider.notifier);
    final place = await Navigator.of(context).push<Place>(
      MaterialPageRoute(
        builder: (_) => PlaceSearchScreen(
          title: pickup ? 'Skąd? Wpisz adres' : 'Dokąd jedziesz?',
          label: pickup ? 'Skąd?' : 'Dokąd?',
          onUseMyLocation: pickup ? controller.locateMe : null,
        ),
      ),
    );
    if (place == null) return;
    pickup ? controller.setPickup(place) : controller.setDestination(place);
  }

  Future<void> _pickSchedule() async {
    final now = DateTime.now();
    final earliest = now.add(scheduleMinAhead + const Duration(minutes: 5));
    final current = ref.read(orderControllerProvider).scheduledAt ?? earliest;
    final date = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(scheduleMaxAhead),
      helpText: 'Dzień przejazdu',
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
      helpText: 'Godzina odbioru',
    );
    if (time == null) return;
    final at = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    final error = ref.read(orderControllerProvider.notifier).setSchedule(at);
    if (error != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error)));
    }
  }

  Future<void> _order() async {
    final created = await ref.read(orderControllerProvider.notifier).submit();
    if (created == null || !mounted) return;
    final ride = created.ride;
    // Ready for the next order: propose my position as the pickup again.
    unawaited(ref.read(orderControllerProvider.notifier).locateMe());
    if (created.payment != null) {
      // Card/BLIK: the ride waits for the payment — follow it (also a reservation) and
      // open the PaymentSheet.
      ref.read(activeRideProvider.notifier).track(ride, payment: created.payment);
    } else if (ride.scheduledAt != null) {
      ref.invalidate(reservationsProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Zarezerwowano przejazd na ${formatDateTime(ride.scheduledAt!)}.')),
      );
    } else {
      ref.read(activeRideProvider.notifier).track(ride);
    }
  }

  @override
  Widget build(BuildContext context) {
    final order = ref.watch(orderControllerProvider);
    final quote = order.quote;
    final pickup = order.pickup;
    final destination = order.destination;
    final available =
        ref.watch(availablePaymentMethodsProvider).value ?? const [PaymentMethod.cash];
    final method = available.contains(order.paymentMethod)
        ? order.paymentMethod
        : PaymentMethod.cash;
    final paymentError = paymentScheduleError(method, order.scheduledAt);
    final route = decodePolyline(quote?.routePolyline);
    final scheme = Theme.of(context).colorScheme;
    final ready = pickup != null && destination != null;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Podwózka'),
        actions: [
          IconButton(
            tooltip: 'Historia przejazdów',
            icon: const Icon(Icons.history),
            onPressed: () => context.push(Routes.history),
          ),
          IconButton(
            tooltip: 'Wyloguj',
            icon: const Icon(Icons.logout),
            onPressed: () => ref.read(authControllerProvider.notifier).logout(),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                PodwozkaMap(
                  center: order.myLocation,
                  pins: [
                    if (order.myLocation != null && order.pickupSource != PickupSource.myLocation)
                      MapPin(order.myLocation!, MapPinKind.me),
                    if (pickup != null) MapPin(pickup.toLatLng(), MapPinKind.pickup),
                    if (destination != null) MapPin(destination.toLatLng(), MapPinKind.destination),
                  ],
                  route: route.isNotEmpty
                      ? route
                      : [
                          if (pickup != null && destination != null) ...[
                            pickup.toLatLng(),
                            destination.toLatLng(),
                          ],
                        ],
                  padding: const EdgeInsets.all(48),
                  attributionAlignment: Alignment.topRight,
                  onLongPress: (point) =>
                      ref.read(orderControllerProvider.notifier).setPickupFromPin(point),
                ),
                Positioned(
                  right: Space.md,
                  bottom: Space.sm,
                  child: FloatingActionButton(
                    heroTag: 'locate',
                    tooltip: 'Moja lokalizacja',
                    backgroundColor: scheme.surfaceContainerLowest,
                    foregroundColor: scheme.primary,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.lg)),
                    onPressed: order.locating
                        ? null
                        : () => ref.read(orderControllerProvider.notifier).locateMe(),
                    child: order.locating
                        ? const SizedBox.square(
                            dimension: 24,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.my_location),
                  ),
                ),
              ],
            ),
          ),
          PodwozkaSheet(
            maxHeightFactor: 0.65,
            // Pinned below the scrolling content — always visible.
            footer: ready
                ? FilledButton.icon(
                    onPressed: order.canOrder && paymentError == null ? _order : null,
                    icon: order.submitting
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(order.isReservation ? Icons.event : Icons.local_taxi),
                    label: Text(
                      order.isReservation
                          ? 'Zarezerwuj na ${formatDateTime(order.scheduledAt!)}'
                          : 'Zamów przejazd',
                    ),
                  )
                : null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AddressField(
                  kind: AddressKind.pickup,
                  label: 'Skąd',
                  value: pickup?.address,
                  placeholder: order.locating
                      ? 'Ustalamy Twoją lokalizację…'
                      : 'Wybierz miejsce odbioru',
                  onTap: () => _search(pickup: true),
                ),
                const SizedBox(height: Space.xs),
                AddressField(
                  kind: AddressKind.destination,
                  label: 'Dokąd',
                  value: destination?.address,
                  placeholder: 'Dokąd jedziesz?',
                  onTap: () => _search(pickup: false),
                ),
                if (destination == null) ...[
                  const SizedBox(height: Space.sm),
                  const InlineMessage(
                    'Wskazówka: przytrzymaj palec na mapie, aby ustawić miejsce odbioru.',
                  ),
                ],
                if (ready) ...[
                  const SizedBox(height: Space.sm),
                  _WhenSelector(
                    scheduledAt: order.scheduledAt,
                    onNow: () => ref.read(orderControllerProvider.notifier).setSchedule(null),
                    onLater: _pickSchedule,
                  ),
                  const SizedBox(height: Space.sm),
                  _QuoteSummary(quote: quote, loading: order.quoting),
                  const SizedBox(height: Space.sm),
                  const _PaymentMethods(),
                ],
                if (ready && paymentError != null) ...[
                  const SizedBox(height: Space.sm),
                  InlineMessage(paymentError, kind: InlineMessageKind.error),
                ],
                if (order.error != null && order.error != paymentError) ...[
                  const SizedBox(height: Space.sm),
                  InlineMessage(order.error!, kind: InlineMessageKind.error),
                  if (order.locationAccess case final access?
                      when access.needsSettings && order.error == locationAccessMessage(access))
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => unawaited(
                          openLocationAccessSettings(ref.read(locationServiceProvider), access),
                        ),
                        icon: const Icon(Icons.settings),
                        label: const Text('Otwórz ustawienia'),
                      ),
                    ),
                ],
                const _Reservations(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _WhenSelector extends StatelessWidget {
  const _WhenSelector({required this.scheduledAt, required this.onNow, required this.onLater});

  final DateTime? scheduledAt;
  final VoidCallback onNow;
  final VoidCallback onLater;

  @override
  Widget build(BuildContext context) => PillSegmentedControl<bool>(
    segments: [
      const PillSegment(value: false, icon: Icons.bolt, label: 'Teraz'),
      PillSegment(
        value: true,
        icon: Icons.event,
        label: scheduledAt == null ? 'Na później' : formatDateTime(scheduledAt!),
      ),
    ],
    selected: scheduledAt != null,
    onChanged: (later) => later ? onLater() : onNow(),
  );
}

class _QuoteSummary extends StatelessWidget {
  const _QuoteSummary({required this.quote, required this.loading});

  final Quote? quote;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Padding(
        padding: EdgeInsets.all(Space.xs),
        child: Row(
          children: [
            SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            SizedBox(width: Space.sm),
            Text('Liczymy cenę…'),
          ],
        ),
      );
    }
    final q = quote;
    if (q == null) return const SizedBox.shrink();
    return QuoteCard(
      price: formatMoney(q.price),
      meta: '${formatDuration(q.durationS)} · ${formatDistance(q.distanceM)} · ${q.regionName}',
    );
  }
}

class _PaymentMethods extends ConsumerWidget {
  const _PaymentMethods();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final available =
        ref.watch(availablePaymentMethodsProvider).value ?? const [PaymentMethod.cash];
    final selected = ref.watch(orderControllerProvider.select((o) => o.paymentMethod));
    final effective = available.contains(selected) ? selected : PaymentMethod.cash;
    Widget option(PaymentMethod method, IconData icon, String title, String subtitle) {
      final enabled = available.contains(method);
      return Padding(
        padding: const EdgeInsets.only(bottom: Space.xs),
        child: PaymentOption(
          icon: icon,
          title: title,
          subtitle: enabled ? subtitle : 'Wkrótce',
          selected: effective == method,
          enabled: enabled,
          onTap: () => ref.read(orderControllerProvider.notifier).setPaymentMethod(method),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: Space.xs),
          child: Text('Jak chcesz zapłacić?', style: Theme.of(context).textTheme.titleLarge),
        ),
        option(
          PaymentMethod.cash,
          Icons.payments_outlined,
          'Gotówka',
          'Zapłać kierowcy po dojechaniu',
        ),
        option(PaymentMethod.card, Icons.credit_card, 'Karta', 'Płatność kartą w aplikacji'),
        option(
          PaymentMethod.blik,
          Icons.phone_iphone,
          'BLIK',
          'Wpiszesz 6-cyfrowy kod z aplikacji banku',
        ),
      ],
    );
  }
}

class _Reservations extends ConsumerWidget {
  const _Reservations();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reservations = ref.watch(reservationsProvider).value ?? const <Ride>[];
    if (reservations.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: Space.md),
        Text('Twoje rezerwacje', style: Theme.of(context).textTheme.titleLarge),
        for (final ride in reservations)
          PodwozkaListItem(
            icon: ride.driver == null ? Icons.schedule : Icons.event_available,
            title: formatDateTime(ride.scheduledAt ?? ride.requestedAt),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(ride.destination.address, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(
                  ride.driver == null
                      ? 'Czekamy na kierowcę'
                      : 'Kierowca: ${ride.driver!.fullName}',
                ),
              ],
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(Routes.rideDetails(ride.id)),
          ),
      ],
    );
  }
}
