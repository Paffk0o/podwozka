// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'register_request.dart';

// **************************************************************************
// CopyWithGenerator
// **************************************************************************

abstract class _$RegisterRequestCWProxy {
  RegisterRequest email(String email);

  RegisterRequest password(String password);

  RegisterRequest firstName(String firstName);

  RegisterRequest lastName(String lastName);

  RegisterRequest phone(String phone);

  RegisterRequest signupApp(RegisterRequestSignupAppEnum? signupApp);

  /// Creates a new instance with the provided field values.
  /// Omitted fields keep their values; explicit `null` clears nullable fields.
  /// The public API rejects `null` for non-nullable fields. To update a single field use `RegisterRequest(...).copyWith.fieldName(value)`.
  ///
  /// Example:
  /// ```dart
  /// RegisterRequest(...).copyWith(id: 12, name: "My name")
  /// ```
  RegisterRequest call({
    String email,
    String password,
    String firstName,
    String lastName,
    String phone,
    RegisterRequestSignupAppEnum? signupApp,
  });
}

/// Callable proxy for `copyWith` functionality.
/// Use as `instanceOfRegisterRequest.copyWith(...)` or call `instanceOfRegisterRequest.copyWith.fieldName(value)` for a single field.
class _$RegisterRequestCWProxyImpl implements _$RegisterRequestCWProxy {
  const _$RegisterRequestCWProxyImpl(this._value);

  final RegisterRequest _value;

  @override
  RegisterRequest email(String email) => call(email: email);

  @override
  RegisterRequest password(String password) => call(password: password);

  @override
  RegisterRequest firstName(String firstName) => call(firstName: firstName);

  @override
  RegisterRequest lastName(String lastName) => call(lastName: lastName);

  @override
  RegisterRequest phone(String phone) => call(phone: phone);

  @override
  RegisterRequest signupApp(RegisterRequestSignupAppEnum? signupApp) =>
      call(signupApp: signupApp);

  /// Creates a new instance with the provided field values.
  /// Omitted fields keep their values; explicit `null` clears nullable fields.
  /// The public API rejects `null` for non-nullable fields. To update a single field use `RegisterRequest(...).copyWith.fieldName(value)`.
  ///
  /// Example:
  /// ```dart
  /// RegisterRequest(...).copyWith(id: 12, name: "My name")
  /// ```
  @override
  RegisterRequest call({
    Object? email = const $CopyWithPlaceholder(),
    Object? password = const $CopyWithPlaceholder(),
    Object? firstName = const $CopyWithPlaceholder(),
    Object? lastName = const $CopyWithPlaceholder(),
    Object? phone = const $CopyWithPlaceholder(),
    Object? signupApp = const $CopyWithPlaceholder(),
  }) {
    return RegisterRequest(
      email: email == const $CopyWithPlaceholder() || email == null
          ? _value.email
          // ignore: cast_nullable_to_non_nullable
          : email as String,
      password: password == const $CopyWithPlaceholder() || password == null
          ? _value.password
          // ignore: cast_nullable_to_non_nullable
          : password as String,
      firstName: firstName == const $CopyWithPlaceholder() || firstName == null
          ? _value.firstName
          // ignore: cast_nullable_to_non_nullable
          : firstName as String,
      lastName: lastName == const $CopyWithPlaceholder() || lastName == null
          ? _value.lastName
          // ignore: cast_nullable_to_non_nullable
          : lastName as String,
      phone: phone == const $CopyWithPlaceholder() || phone == null
          ? _value.phone
          // ignore: cast_nullable_to_non_nullable
          : phone as String,
      signupApp: signupApp == const $CopyWithPlaceholder()
          ? _value.signupApp
          // ignore: cast_nullable_to_non_nullable
          : signupApp as RegisterRequestSignupAppEnum?,
    );
  }
}

extension $RegisterRequestCopyWith on RegisterRequest {
  /// Returns a callable class used to build a new instance with modified fields.
  /// Example: `instanceOfRegisterRequest.copyWith(...)` or `instanceOfRegisterRequest.copyWith.fieldName(...)`.
  // ignore: library_private_types_in_public_api
  _$RegisterRequestCWProxy get copyWith => _$RegisterRequestCWProxyImpl(this);
}

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

RegisterRequest _$RegisterRequestFromJson(Map<String, dynamic> json) =>
    $checkedCreate(
      'RegisterRequest',
      json,
      ($checkedConvert) {
        $checkKeys(
          json,
          requiredKeys: const [
            'email',
            'password',
            'first_name',
            'last_name',
            'phone',
          ],
        );
        final val = RegisterRequest(
          email: $checkedConvert('email', (v) => v as String),
          password: $checkedConvert('password', (v) => v as String),
          firstName: $checkedConvert('first_name', (v) => v as String),
          lastName: $checkedConvert('last_name', (v) => v as String),
          phone: $checkedConvert('phone', (v) => v as String),
          signupApp: $checkedConvert(
            'signup_app',
            (v) =>
                $enumDecodeNullable(_$RegisterRequestSignupAppEnumEnumMap, v),
          ),
        );
        return val;
      },
      fieldKeyMap: const {
        'firstName': 'first_name',
        'lastName': 'last_name',
        'signupApp': 'signup_app',
      },
    );

Map<String, dynamic> _$RegisterRequestToJson(RegisterRequest instance) =>
    <String, dynamic>{
      'email': instance.email,
      'password': instance.password,
      'first_name': instance.firstName,
      'last_name': instance.lastName,
      'phone': instance.phone,
      'signup_app': ?_$RegisterRequestSignupAppEnumEnumMap[instance.signupApp],
    };

const _$RegisterRequestSignupAppEnumEnumMap = {
  RegisterRequestSignupAppEnum.passenger: 'passenger',
  RegisterRequestSignupAppEnum.driver: 'driver',
};
