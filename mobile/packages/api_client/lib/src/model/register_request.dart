//
// AUTO-GENERATED FILE, DO NOT MODIFY!
//

// ignore_for_file: unused_element
import 'package:copy_with_extension/copy_with_extension.dart';
import 'package:json_annotation/json_annotation.dart';

part 'register_request.g.dart';

@CopyWith()
@JsonSerializable(
  checked: true,
  createToJson: true,
  disallowUnrecognizedKeys: false,
  explicitToJson: true,
)
class RegisterRequest {
  /// Returns a new [RegisterRequest] instance.
  RegisterRequest({
    required this.email,

    required this.password,

    required this.firstName,

    required this.lastName,

    required this.phone,

    this.signupApp,
  });

  /// Adres e-mail (login); zapisywany małymi literami
  @JsonKey(name: r'email', required: true, includeIfNull: false)
  final String email;

  @JsonKey(name: r'password', required: true, includeIfNull: false)
  final String password;

  @JsonKey(name: r'first_name', required: true, includeIfNull: false)
  final String firstName;

  @JsonKey(name: r'last_name', required: true, includeIfNull: false)
  final String lastName;

  /// Numer telefonu (wymagany), np. +48 600 100 200; zapisywany jako E.164
  @JsonKey(name: r'phone', required: true, includeIfNull: false)
  final String phone;

  /// Aplikacja, z której założono konto (informacja statystyczna). Nie nadaje żadnych ról ani uprawnień.
  @JsonKey(name: r'signup_app', required: false, includeIfNull: false)
  final RegisterRequestSignupAppEnum? signupApp;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RegisterRequest &&
          other.email == email &&
          other.password == password &&
          other.firstName == firstName &&
          other.lastName == lastName &&
          other.phone == phone &&
          other.signupApp == signupApp;

  @override
  int get hashCode =>
      email.hashCode +
      password.hashCode +
      firstName.hashCode +
      lastName.hashCode +
      phone.hashCode +
      (signupApp == null ? 0 : signupApp.hashCode);

  factory RegisterRequest.fromJson(Map<String, dynamic> json) =>
      _$RegisterRequestFromJson(json);

  Map<String, dynamic> toJson() => _$RegisterRequestToJson(this);

  @override
  String toString() {
    return toJson().toString();
  }
}

/// Aplikacja, z której założono konto (informacja statystyczna). Nie nadaje żadnych ról ani uprawnień.
enum RegisterRequestSignupAppEnum {
  @JsonValue(r'passenger')
  passenger(r'passenger'),
  @JsonValue(r'driver')
  driver(r'driver');

  const RegisterRequestSignupAppEnum(this.value);

  final String value;

  @override
  String toString() => value;
}
