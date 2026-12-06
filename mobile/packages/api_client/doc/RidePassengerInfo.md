# podwozka_api.model.RidePassengerInfo

## Load the model package
```dart
import 'package:podwozka_api/api.dart';
```

## Properties
Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**id** | **String** |  | 
**fullName** | **String** |  | 
**phone** | **String** | Tylko dla przypisanego kierowcy przy trwającym kursie (accepted, driver_arriving, arrived, in_progress) i dla admina; w pozostałych przypadkach null (giełda rezerwacji, oferta, historia, kurs anulowany) | 
**ratingAvg** | **num** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


