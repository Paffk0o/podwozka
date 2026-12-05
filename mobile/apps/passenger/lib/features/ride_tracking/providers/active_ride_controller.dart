import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

import '../../../data/passenger_repository.dart';
import '../../payment/payment_sheet_service.dart';
import 'ride_stage.dart';

/// Where the passenger is in the PaymentSheet while the ride waits for payment.
enum PaymentPhase {
  /// Sheet not shown (yet) — or the secret is unknown after an app restart.
  idle,
  presenting,

  /// The sheet was completed; waiting for the server (`ride.payment`).
  confirming,

  /// The user closed the sheet or Stripe reported an error ([TrackedRide.paymentMessage]).
  interrupted,
}

/// The ride shown on the home screen plus live data from the WebSocket.
class TrackedRide {
  const TrackedRide({
    required this.ride,
    this.driverLocation,
    this.etaSeconds,
    this.rated = false,
    this.clientSecret,
    this.publishableKey,
    this.paymentPhase = PaymentPhase.idle,
    this.paymentMessage,
    this.subject,
  });

  final Ride ride;

  /// PaymentSheet data from `POST /rides` — kept only in memory (a retry reuses it).
  final String? clientSecret;
  final String? publishableKey;
  final PaymentPhase paymentPhase;
  final String? paymentMessage;

  /// `sub` of the account this ride was loaded for — another account never gets it.
  final String? subject;

  bool get canRetryPayment => clientSecret != null && publishableKey != null;
  final LatLng? driverLocation;

  /// Driver's ETA to the pickup (before pickup) — from `ride.driver_location`.
  final int? etaSeconds;
  final bool rated;

  PassengerStage get stage => passengerStage(ride);

  TrackedRide copyWith({
    Ride? ride,
    LatLng? driverLocation,
    int? etaSeconds,
    bool? rated,
    PaymentPhase? paymentPhase,
    String? Function()? paymentMessage,
  }) => TrackedRide(
    ride: ride ?? this.ride,
    driverLocation: driverLocation ?? this.driverLocation,
    etaSeconds: etaSeconds ?? this.etaSeconds,
    rated: rated ?? this.rated,
    clientSecret: clientSecret,
    publishableKey: publishableKey,
    paymentPhase: paymentPhase ?? this.paymentPhase,
    paymentMessage: paymentMessage != null ? paymentMessage() : this.paymentMessage,
    subject: subject,
  );
}

/// Ride "now" in progress, or null (→ order screen).
///
/// Start: REST (`GET /rides?active=true`) — so the app returns to the ride after a restart.
/// Live: every active ride (also reservations) is subscribed on the WebSocket; a status change
/// re-reads the ride via REST (REST is the source of truth), a position event updates the map.
/// After every reconnect the state is reloaded from REST.
///
/// REST answers may arrive out of order (the API has no version field): every read gets a
/// sequence number and an answer older than one already applied is dropped. A read only
/// replaces the ride in the latest state — the PaymentSheet phase is moved by the sheet alone,
/// so a late answer can never bring it back to [PaymentPhase.presenting].
class ActiveRideController extends AsyncNotifier<TrackedRide?> {
  // Riverpod 3.5 keeps the notifier across rebuilds, so these survive a reload.
  int _requested = 0;
  int _applied = 0;
  int _sheets = 0;

  @override
  Future<TrackedRide?> build() async {
    final repo = ref.watch(passengerRepositoryProvider);
    final socket = ref.watch(podwozkaSocketProvider);
    final subject = ref.watch(sessionSubjectProvider);

    final events = socket.events.listen(_onEvent);
    var wasConnected = socket.isConnected;
    final states = socket.states.listen((s) {
      final connected = s == WsConnectionState.connected;
      if (connected && !wasConnected) unawaited(_reload());
      wasConnected = connected;
    });
    ref.onDispose(() {
      unawaited(events.cancel());
      unawaited(states.cancel());
    });

    final seq = ++_requested;
    final rides = await repo.activeRides();
    for (final ride in rides) {
      socket.subscribeRide(ride.id);
    }
    final latest = state.value;
    // Another account signed in: nothing of the previous one survives.
    final previous = latest != null && latest.subject == subject ? latest : null;
    // A newer read (or a newly ordered ride) was applied while this one was in flight.
    if (previous != null && _applied > seq) return previous;
    if (seq > _applied) _applied = seq; // reads started before this one are older
    final ongoing = rides.where((r) => isOngoing(r)).firstOrNull;
    if (ongoing == null) {
      // A finished ride waiting for the summary/rating survives reloads.
      return previous != null && previous.stage.isFinished ? previous : null;
    }
    final fresh = TrackedRide(
      ride: ongoing,
      driverLocation: ongoing.driver?.location?.toLatLng(),
      subject: subject,
    );
    // A reload (e.g. after a reconnect) must not lose the PaymentSheet data of this ride.
    if (previous != null && previous.ride.id == ongoing.id) {
      return TrackedRide(
        ride: ongoing,
        driverLocation: fresh.driverLocation,
        clientSecret: previous.clientSecret,
        publishableKey: previous.publishableKey,
        paymentPhase: previous.paymentPhase,
        paymentMessage: previous.paymentMessage,
        subject: subject,
      );
    }
    return fresh;
  }

  /// After ordering: show the ride immediately and follow it. With [payment] (card/BLIK)
  /// the PaymentSheet opens right away.
  void track(Ride ride, {StripePaymentInit? payment}) {
    ref.read(podwozkaSocketProvider).subscribeRide(ride.id);
    _applied = ++_requested; // reads still in flight are about what was shown before
    _sheets++; // a sheet still open belongs to what was shown before
    state = AsyncData(
      TrackedRide(
        ride: ride,
        clientSecret: payment?.clientSecret,
        publishableKey: payment?.publishableKey,
        subject: ref.read(sessionSubjectProvider),
      ),
    );
    if (payment != null) unawaited(payNow());
  }

  /// Opens the PaymentSheet for the tracked ride (also a retry with the same `client_secret`).
  /// The outcome only moves the UI; the payment itself is confirmed by `ride.payment`.
  /// Whatever happens in the sheet (also an unexpected error), the phase leaves
  /// [PaymentPhase.presenting], so the passenger can always try again.
  Future<void> payNow({Brightness? brightness}) async {
    final current = state.value;
    final secret = current?.clientSecret;
    final key = current?.publishableKey;
    if (current == null || secret == null || key == null) return;
    if (current.paymentPhase == PaymentPhase.presenting) return;
    final rideId = current.ride.id;
    final sheet = ++_sheets;
    state = AsyncData(
      current.copyWith(paymentPhase: PaymentPhase.presenting, paymentMessage: () => null),
    );
    final result = await _presentSheet(
      clientSecret: secret,
      publishableKey: key,
      brightness: brightness,
    );
    if (!ref.mounted || sheet != _sheets) return;
    final latest = state.value;
    if (latest == null || latest.ride.id != rideId) return;
    state = AsyncData(switch (result) {
      PaymentSheetSubmitted() => latest.copyWith(
        paymentPhase: PaymentPhase.confirming,
        paymentMessage: () => null,
      ),
      PaymentSheetDismissed() => latest.copyWith(
        paymentPhase: PaymentPhase.interrupted,
        paymentMessage: () => 'Płatność nie została dokończona.',
      ),
      PaymentSheetFailed(:final message) => latest.copyWith(
        paymentPhase: PaymentPhase.interrupted,
        paymentMessage: () => message,
      ),
    });
    // The webhook may have been faster than the sheet closing.
    if (result is PaymentSheetSubmitted) {
      await refresh().then((_) {}, onError: (Object _) {});
    }
  }

  /// Never throws: any error (not only Stripe's) ends as [PaymentSheetFailed].
  Future<PaymentSheetResult> _presentSheet({
    required String clientSecret,
    required String publishableKey,
    Brightness? brightness,
  }) async {
    try {
      return await ref
          .read(paymentSheetServiceProvider)
          .pay(
            clientSecret: clientSecret,
            publishableKey: publishableKey,
            brightness: brightness ?? WidgetsBinding.instance.platformDispatcher.platformBrightness,
          );
    } on Object {
      return const PaymentSheetFailed(paymentSheetGenericError);
    }
  }

  Future<void> refresh() async {
    final current = state.value;
    if (current == null) return;
    final seq = ++_requested;
    final ride = await ref.read(passengerRepositoryProvider).ride(current.ride.id);
    _applySnapshot(seq, ride, withDriverLocation: true);
  }

  Future<void> cancel({String? reason}) async {
    final current = state.value;
    if (current == null) return;
    final seq = ++_requested;
    final ride = await ref
        .read(passengerRepositoryProvider)
        .cancel(current.ride.id, reason: reason);
    _applySnapshot(seq, ride);
  }

  Future<void> rateDriver({required int stars, String? comment}) async {
    final current = state.value;
    if (current == null) return;
    await ref
        .read(passengerRepositoryProvider)
        .rateDriver(current.ride.id, stars: stars, comment: comment);
    if (!ref.mounted) return;
    final latest = state.value;
    if (latest == null || latest.ride.id != current.ride.id) return;
    state = AsyncData(latest.copyWith(rated: true));
  }

  /// Leaves the summary screen → back to ordering.
  void dismiss() {
    final current = state.value;
    if (current != null) ref.read(podwozkaSocketProvider).unsubscribeRide(current.ride.id);
    _applied = ++_requested; // reads still in flight must not bring the ride back
    _sheets++;
    state = const AsyncData(null);
  }

  /// Puts a REST answer into the latest state — unless a newer answer was applied already
  /// or the ride is no longer the one shown.
  void _applySnapshot(int seq, Ride ride, {bool withDriverLocation = false}) {
    if (!ref.mounted || seq < _applied) return;
    final latest = state.value;
    if (latest == null || latest.ride.id != ride.id) return;
    _applied = seq;
    _apply(
      latest.copyWith(
        ride: ride,
        driverLocation: withDriverLocation ? ride.driver?.location?.toLatLng() : null,
      ),
    );
  }

  void _apply(TrackedRide next) {
    if (next.stage == PassengerStage.scheduled) {
      // A paid reservation waits for its time — back to the order screen (it lists it).
      state = const AsyncData(null);
      ref.invalidate(reservationsProvider);
      return;
    }
    // After the ride ends the payment may still change (card capture → `paid`, cancelled
    // BLIK → `refunded`) — stay subscribed until it settles.
    if (next.stage.isFinished && paymentSettled(next.ride)) {
      ref.read(podwozkaSocketProvider).unsubscribeRide(next.ride.id);
    }
    state = AsyncData(next);
  }

  Future<void> _reload() async {
    if (!ref.mounted) return;
    if (state.value?.stage.isFinished ?? false) return;
    ref.invalidateSelf();
  }

  void _onEvent(WsEvent event) {
    if (!ref.mounted) return;
    final current = state.value;
    switch (event) {
      case DriverLocationChanged(:final rideId, :final lat, :final lng, :final etaSeconds)
          when current != null && current.ride.id == rideId:
        state = AsyncData(
          current.copyWith(driverLocation: LatLng(lat, lng), etaSeconds: etaSeconds),
        );
      case RideStatusChanged(:final rideId) || DriverAssigned(:final rideId)
          when current != null && current.ride.id == rideId:
        unawaited(refresh().catchError((Object _) {}));
      case RidePaymentChanged(:final rideId) when current != null && current.ride.id == rideId:
        unawaited(refresh().catchError((Object _) {}));
      case RideStatusChanged() || DriverAssigned():
        // Another active ride (e.g. a reservation that is now being served).
        unawaited(_reload());
      case NotificationReceived(:final data) when data['ride_id'] != null:
        unawaited(_reload());
      default:
        break;
    }
  }
}

final activeRideProvider = AsyncNotifierProvider<ActiveRideController, TrackedRide?>(
  ActiveRideController.new,
);

/// Reservations (scheduled, also already claimed by a driver) for the order screen.
final reservationsProvider = FutureProvider<List<Ride>>((ref) async {
  // Reload whenever the ongoing ride changes (e.g. after ordering or finishing).
  ref.watch(activeRideProvider.select((s) => s.value?.ride.id));
  final rides = await ref.watch(passengerRepositoryProvider).activeRides();
  return rides.where((r) => passengerStage(r) == PassengerStage.scheduled).toList();
});
