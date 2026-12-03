import 'package:flutter/material.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../payment/payment_sheet_service.dart';

/// Driver, car, rating, plate and a call button.
class DriverCard extends StatelessWidget {
  const DriverCard({required this.driver, super.key});

  final RideDriverInfo driver;

  @override
  Widget build(BuildContext context) {
    final vehicle = driver.vehicle;
    final rating = driver.ratingAvg;
    final phone = driver.phone;
    return PersonCard(
      name: driver.fullName,
      vehicle: '${vehicle.color} ${vehicle.make} ${vehicle.model}',
      plate: vehicle.plate,
      ratingText: rating == null
          ? 'Nowy kierowca'
          : '★ ${rating.toStringAsFixed(1).replaceAll('.', ',')}',
      callTooltip: 'Zadzwoń do kierowcy',
      onCall: phone == null ? null : () => launchUrl(Uri(scheme: 'tel', path: phone)),
    );
  }
}

/// „Twój przejazd”: from → to, payment, distance and price.
class RideRouteSummary extends StatelessWidget {
  const RideRouteSummary({required this.ride, this.header = 'Twój przejazd', super.key});

  final Ride ride;
  final String header;

  @override
  Widget build(BuildContext context) => RideCard(
    header: header,
    pickup: ride.pickup.address,
    destination: ride.destination.address,
    meta: '${paymentSummary(ride)} · ${formatDistance(ride.distanceM)}',
    price: formatMoney(ride.price),
  );
}

String paymentLabel(PaymentMethod method) => switch (method) {
  PaymentMethod.cash => 'gotówka',
  PaymentMethod.card => 'karta',
  PaymentMethod.blik => 'BLIK',
};

const _cancelReasons = [
  'Zmiana planów',
  'Za długi czas oczekiwania',
  'Pomyłka przy zamawianiu',
  'Inny powód',
];

/// Asks for confirmation and an optional reason. Returns null when the user keeps the ride.
Future<String?> confirmCancel(BuildContext context) => showDialog<String>(
  context: context,
  builder: (context) {
    final theme = Theme.of(context);
    return Dialog(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Space.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Anulować przejazd?', style: theme.textTheme.headlineSmall),
            const SizedBox(height: Space.md),
            Text(
              'Wybierz powód — pomoże nam to poprawić usługę.',
              style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: Space.md),
            for (final reason in _cancelReasons) ...[
              OutlinedButton(onPressed: () => Navigator.pop(context, reason), child: Text(reason)),
              const SizedBox(height: Space.xs),
            ],
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Nie anuluj')),
          ],
        ),
      ),
    );
  },
);
