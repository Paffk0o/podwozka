# podwozka_api.model.PublicConfig

## Load the model package
```dart
import 'package:podwozka_api/api.dart';
```

## Properties
Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**oidcIssuer** | **String** |  | 
**stripePublishableKey** | **String** |  | 
**minAppVersion** | **String** | Starsze wersje muszą się zaktualizować | [optional] [default to '0.1.0']
**supportPhone** | **String** |  | [optional] 
**paymentMethods** | [**List&lt;PaymentMethod&gt;**](PaymentMethod.md) | Metody dostępne teraz (bez konfiguracji Stripe tylko `cash`) | [optional] 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


