import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_error.dart';
import '../api/me.dart';
import '../providers.dart';
import '../ui/components/form_components.dart';
import '../ui/components/messages.dart';
import '../ui/tokens.dart';
import 'profile_validation.dart';

/// Shows [child] once the profile has a name and phone; otherwise the completion form.
/// Wrap the app's home screen with it.
class ProfileGate extends ConsumerWidget {
  const ProfileGate({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider);
    // The name (and phone) given at registration are in the token — do not ask twice.
    final tokens = ref.watch(authControllerProvider).value;
    return switch (me) {
      AsyncData(:final value) when isProfileComplete(value) => child,
      AsyncData(:final value) => ProfileFormScreen(
        initialName: _filled(value.fullName) ?? _filled(tokens?.name),
        initialPhone: _filled(value.phone) ?? _filled(tokens?.phoneNumber),
      ),
      AsyncError(:final error) => _ProfileError(message: apiErrorMessage(error)),
      _ => const Scaffold(body: StateView.loading()),
    };
  }
}

String? _filled(String? text) => (text?.trim().isEmpty ?? true) ? null : text!.trim();

class _ProfileError extends ConsumerWidget {
  const _ProfileError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: StateView.error(message: message, onRetry: () => ref.invalidate(meProvider)),
          ),
          TextButton(
            onPressed: () => ref.read(authControllerProvider.notifier).logout(),
            child: const Text('Wyloguj'),
          ),
          const SizedBox(height: Space.md),
        ],
      ),
    ),
  );
}

/// First-login form: full name and phone (normalised to +48…).
class ProfileFormScreen extends ConsumerStatefulWidget {
  const ProfileFormScreen({this.initialName, this.initialPhone, super.key});

  final String? initialName;
  final String? initialPhone;

  @override
  ConsumerState<ProfileFormScreen> createState() => _ProfileFormScreenState();
}

class _ProfileFormScreenState extends ConsumerState<ProfileFormScreen> {
  final _formKey = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.initialName);
  // The field shows a +48 prefix, so a stored Polish number is edited without it.
  late final _phone = TextEditingController(text: widget.initialPhone?.replaceFirst('+48', ''));
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(meProvider.notifier)
          .save(fullName: _name.text.trim(), phone: normalizePhone(_phone.text)!);
    } on Object catch (e) {
      if (mounted) setState(() => _error = apiErrorMessage(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Uzupełnij profil'),
        actions: [
          IconButton(
            tooltip: 'Wyloguj',
            icon: const Icon(Icons.logout),
            onPressed: () => ref.read(authControllerProvider.notifier).logout(),
          ),
        ],
      ),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(Space.md, Space.xs, Space.md, Space.md),
                  children: [
                    Text(
                      'Kierowca i pasażer widzą swoje imię i mogą do siebie zadzwonić. '
                      'Podaj dane, których używasz na co dzień.',
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: Space.lg),
                    PodwozkaTextField(
                      controller: _name,
                      label: 'Imię i nazwisko',
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.name],
                      validator: validateFullName,
                    ),
                    const SizedBox(height: Space.lg),
                    PodwozkaTextField(
                      controller: _phone,
                      label: 'Telefon',
                      hint: '600 100 200',
                      prefixText: '+48 ',
                      helper: 'Np. 600 100 200 — kierowca zadzwoni, jeśli nie znajdzie adresu.',
                      keyboardType: TextInputType.phone,
                      autofillHints: const [AutofillHints.telephoneNumber],
                      validator: validatePhone,
                      onFieldSubmitted: (_) => _save(),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: Space.md),
                      InlineMessage(_error!, kind: InlineMessageKind.error),
                    ],
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.md, 0, Space.md, Space.lg),
                child: FilledButton(
                  onPressed: _saving ? null : _save,
                  child: _saving
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Zapisz i przejdź dalej'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
