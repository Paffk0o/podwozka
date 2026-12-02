# podwozka_api.model.RideCreated

## Load the model package
```dart
import 'package:podwozka_api/api.dart';
```

## Properties
Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**ride** | [**Ride**](Ride.md) |  | 
**payment** | [**StripePaymentInit**](StripePaymentInit.md) | Karta/BLIK: dane do PaymentSheet. Kurs czeka (`requested`, płatność `pending`) aż webhook Stripe potwierdzi płatność. Brak dla gotówki. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


