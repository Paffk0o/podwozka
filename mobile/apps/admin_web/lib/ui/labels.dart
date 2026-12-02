import 'package:podwozka_api/podwozka_api.dart';

/// Polish labels of API enums shown in the panel.

String driverStatusLabel(DriverStatus status) => switch (status) {
  DriverStatus.draft => 'Szkic',
  DriverStatus.pending => 'Oczekuje',
  DriverStatus.approved => 'Zatwierdzony',
  DriverStatus.rejected => 'Odrzucony',
  DriverStatus.suspended => 'Zawieszony',
};

String documentTypeLabel(DocumentType type) => switch (type) {
  DocumentType.drivingLicense => 'Prawo jazdy',
  DocumentType.vehicleRegistration => 'Dowód rejestracyjny',
  DocumentType.insuranceOc => 'Polisa OC',
  DocumentType.driverPhoto => 'Zdjęcie kierowcy',
};

String documentStatusLabel(DocumentStatus status) => switch (status) {
  DocumentStatus.awaitingUpload => 'Nie wysłano',
  DocumentStatus.uploaded => 'Wysłany',
  DocumentStatus.accepted => 'Zaakceptowany',
  DocumentStatus.rejected => 'Odrzucony',
};

String rideStatusLabel(RideStatus status) => switch (status) {
  RideStatus.requested => 'Zamówiony',
  RideStatus.scheduled => 'Zarezerwowany',
  RideStatus.dispatching => 'Szukanie kierowcy',
  RideStatus.accepted => 'Przyjęty',
  RideStatus.driverArriving => 'Kierowca w drodze',
  RideStatus.arrived => 'Kierowca na miejscu',
  RideStatus.inProgress => 'W trakcie',
  RideStatus.completed => 'Zakończony',
  RideStatus.cancelledByPassenger => 'Anulowany przez pasażera',
  RideStatus.cancelledByDriver => 'Anulowany przez kierowcę',
  RideStatus.noDriver => 'Brak kierowcy',
};

String paymentStatusLabel(PaymentStatus status) => switch (status) {
  PaymentStatus.pending => 'Oczekuje na płatność',
  PaymentStatus.authorized => 'Autoryzowana',
  PaymentStatus.paid => 'Opłacona',
  PaymentStatus.refunded => 'Zwrócona',
  PaymentStatus.failed => 'Nieudana',
  PaymentStatus.cancelled => 'Anulowana',
  PaymentStatus.cashDue => 'Gotówka do pobrania',
  PaymentStatus.cashCollected => 'Gotówka pobrana',
};

String paymentMethodLabel(PaymentMethod method) => switch (method) {
  PaymentMethod.card => 'Karta',
  PaymentMethod.blik => 'BLIK',
  PaymentMethod.cash => 'Gotówka',
};
