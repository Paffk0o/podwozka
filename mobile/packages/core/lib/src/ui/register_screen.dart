import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:podwozka_api/podwozka_api.dart';

import '../api/me.dart';
import '../auth/auth_validation.dart';
import '../auth/login_exceptions.dart';
import '../auth/registration.dart';
import '../profile/profile_validation.dart';
import '../providers.dart';
import 'auth_layout.dart';
import 'auth_router.dart';
import 'components/form_components.dart';
import 'components/messages.dart';
import 'tokens.dart';

/// Registration screen of the passenger and driver apps. Creates the account through
/// `POST /api/v1/auth/register` and signs the new user in with the same credentials.
class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({
    required this.title,
    required this.subtitle,
    required this.signupApp,
    this.submitLabel = 'Załóż konto',
    super.key,
  });

  final String title;
  final String subtitle;

  /// The app the account is created from (statistics only; grants no roles).
  final RegisterRequestSignupAppEnum signupApp;
  final String submitLabel;

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _firstName = TextEditingController();
  final _lastName = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  final _password = TextEditingController();
  final _repeat = TextEditingController();
  bool _obscure = true;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final controller in [_firstName, _lastName, _email, _phone, _password, _repeat]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_formKey.currentState!.validate()) return;
    final email = _email.text.trim();
    final password = _password.text;
    final phone = normalizePhone(_phone.text)!; // validated by the form
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await registerAccount(
        ref.read(podwozkaApiProvider).getAuthApi(),
        RegisterRequest(
          email: email,
          password: password,
          firstName: _firstName.text.trim(),
          lastName: _lastName.text.trim(),
          phone: phone,
          signupApp: widget.signupApp,
        ),
      );
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = registrationErrorMessage(e);
        });
      }
      return;
    }
    try {
      await ref
          .read(authControllerProvider.notifier)
          .loginWithPassword(email: email, password: password);
      // Success: the router moves the user to the app (profile prefilled from the token).
    } on LoginException {
      if (mounted) {
        setState(() {
          _error = 'Konto zostało założone, ale nie udało się zalogować. Zaloguj się ręcznie.';
        });
      }
    } on Object {
      if (mounted) setState(() => _error = 'Konto zostało założone. Zaloguj się ręcznie.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AuthScrollLayout(
      child: Form(
        key: _formKey,
        child: AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AuthHero(title: widget.title, subtitle: widget.subtitle, compact: true),
              const SizedBox(height: Space.lg),
              PodwozkaTextField(
                controller: _firstName,
                label: 'Imię',
                enabled: !_busy,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.givenName],
                validator: (v) => validatePersonName(v, label: 'imię'),
              ),
              const SizedBox(height: Space.md),
              PodwozkaTextField(
                controller: _lastName,
                label: 'Nazwisko',
                enabled: !_busy,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.familyName],
                validator: (v) => validatePersonName(v, label: 'nazwisko'),
              ),
              const SizedBox(height: Space.md),
              PodwozkaTextField(
                controller: _email,
                label: 'E-mail',
                enabled: !_busy,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.newUsername, AutofillHints.email],
                validator: validateEmail,
              ),
              const SizedBox(height: Space.md),
              PodwozkaTextField(
                controller: _phone,
                label: 'Telefon',
                hint: '600 100 200',
                prefixText: '+48 ',
                helper: 'Kierowca zadzwoni, jeśli nie znajdzie adresu.',
                enabled: !_busy,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.telephoneNumber],
                validator: validatePhone,
              ),
              const SizedBox(height: Space.md),
              PodwozkaTextField(
                controller: _password,
                label: 'Hasło',
                helper: 'Co najmniej 8 znaków, litera i cyfra.',
                enabled: !_busy,
                obscureText: _obscure,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.newPassword],
                validator: (v) => validateNewPassword(v, email: _email.text),
                suffixIcon: PasswordVisibilityButton(
                  obscured: _obscure,
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
              const SizedBox(height: Space.md),
              PodwozkaTextField(
                controller: _repeat,
                label: 'Powtórz hasło',
                enabled: !_busy,
                obscureText: _obscure,
                textInputAction: TextInputAction.done,
                autofillHints: const [AutofillHints.newPassword],
                validator: (v) => validatePasswordRepeat(v, _password.text),
                onFieldSubmitted: (_) => _submit(),
              ),
              if (_error != null) ...[
                const SizedBox(height: Space.md),
                InlineMessage(_error!, kind: InlineMessageKind.error),
              ],
              const SizedBox(height: Space.lg),
              FilledButton(
                onPressed: _busy ? null : _submit,
                child: _busy ? const ButtonSpinner() : Text(widget.submitLabel),
              ),
              const SizedBox(height: Space.sm),
              TextButton(
                onPressed: _busy ? null : () => context.go(AuthRoutes.login),
                child: const Text('Masz już konto? Zaloguj się'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
