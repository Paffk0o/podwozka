import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../auth/auth_validation.dart';
import '../auth/login_exceptions.dart';
import '../providers.dart';
import 'auth_layout.dart';
import 'auth_router.dart';
import 'components/form_components.dart';
import 'components/messages.dart';
import 'tokens.dart';

/// Login screen of the passenger and driver apps: e-mail + password typed in the app
/// (OAuth password grant at Keycloak, no browser). A link leads to the registration screen.
class CredentialsLoginScreen extends ConsumerStatefulWidget {
  const CredentialsLoginScreen({
    required this.title,
    required this.subtitle,
    this.registerLabel = 'Nie masz konta? Załóż konto',
    super.key,
  });

  final String title;
  final String subtitle;

  /// Text of the link to the registration screen (the driver app says „Załóż konto kierowcy”).
  final String registerLabel;

  @override
  ConsumerState<CredentialsLoginScreen> createState() => _CredentialsLoginScreenState();
}

class _CredentialsLoginScreenState extends ConsumerState<CredentialsLoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _obscure = true;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(authControllerProvider.notifier)
          .loginWithPassword(email: _email.text.trim(), password: _password.text);
      // Success: the router moves the user away from this screen.
    } on Object catch (e) {
      if (mounted) setState(() => _error = loginErrorMessage(e));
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
              AuthHero(title: widget.title, subtitle: widget.subtitle),
              const SizedBox(height: Space.xl),
              PodwozkaTextField(
                controller: _email,
                label: 'E-mail',
                enabled: !_busy,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.email],
                validator: validateEmail,
              ),
              const SizedBox(height: Space.md),
              PodwozkaTextField(
                controller: _password,
                label: 'Hasło',
                enabled: !_busy,
                textInputAction: TextInputAction.done,
                autofillHints: const [AutofillHints.password],
                validator: validateLoginPassword,
                onFieldSubmitted: (_) => _submit(),
                obscureText: _obscure,
                suffixIcon: PasswordVisibilityButton(
                  obscured: _obscure,
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: Space.md),
                InlineMessage(_error!, kind: InlineMessageKind.error),
              ],
              const SizedBox(height: Space.lg),
              FilledButton(
                onPressed: _busy ? null : _submit,
                child: _busy ? const ButtonSpinner() : const Text('Zaloguj się'),
              ),
              const SizedBox(height: Space.sm),
              TextButton(
                onPressed: _busy ? null : () => context.go(AuthRoutes.register),
                child: Text(widget.registerLabel),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
