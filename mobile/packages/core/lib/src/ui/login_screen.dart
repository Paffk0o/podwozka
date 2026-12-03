import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';
import 'components/messages.dart';
import 'tokens.dart';

/// Shared login screen: opens Keycloak in the system browser (PKCE).
/// Registration and password reset happen on the Keycloak page.
class LoginScreen extends ConsumerWidget {
  const LoginScreen({required this.title, required this.subtitle, super.key});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          // Narrow column also on wide screens (admin panel in a browser).
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 120,
                          height: 120,
                          decoration: BoxDecoration(
                            color: scheme.primaryContainer,
                            borderRadius: BorderRadius.circular(36),
                          ),
                          child: Icon(
                            Icons.local_taxi_rounded,
                            size: 72,
                            color: scheme.onPrimaryContainer,
                          ),
                        ),
                        const SizedBox(height: Space.md),
                        Text(
                          title,
                          style: theme.textTheme.headlineLarge,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: Space.md),
                        Text(
                          subtitle,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                  if (auth.hasError) ...[
                    const InlineMessage(
                      'Nie udało się zalogować. Sprawdź połączenie i spróbuj ponownie.',
                      kind: InlineMessageKind.error,
                    ),
                    const SizedBox(height: Space.sm),
                  ],
                  FilledButton(
                    onPressed: auth.isLoading
                        ? null
                        : () => ref.read(authControllerProvider.notifier).login(),
                    child: auth.isLoading
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Zaloguj się lub załóż konto'),
                  ),
                  const SizedBox(height: Space.sm),
                  Text(
                    'Logowanie otworzy bezpieczną stronę w przeglądarce.',
                    style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: Space.xl),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
