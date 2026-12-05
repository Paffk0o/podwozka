import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:podwozka_core/podwozka_core.dart';

import '../routes.dart';

/// Realm role required for the panel (the API checks it as well).
const adminRole = 'admin';

/// Desktop layout: NavigationRail on the left, the section on the right.
/// Signed-in users without the `admin` role see [NoAccessScreen] instead.
class AdminShell extends ConsumerWidget {
  const AdminShell({required this.location, required this.child, super.key});

  final String location;
  final Widget child;

  static const _destinations = <(String, IconData, String)>[
    (Routes.drivers, Icons.badge_outlined, 'Wnioski'),
    (Routes.rides, Icons.local_taxi_outlined, 'Kursy'),
    (Routes.regions, Icons.map_outlined, 'Gminy'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = ref.watch(authControllerProvider).value;
    if (tokens == null) return const SplashScreen();
    if (!tokens.hasRole(adminRole)) return NoAccessScreen(email: tokens.email);

    final index = _destinations.indexWhere((d) => location.startsWith(d.$1));
    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            selectedIndex: index < 0 ? 0 : index,
            labelType: NavigationRailLabelType.all,
            leading: Padding(
              padding: const EdgeInsets.symmetric(vertical: Space.md),
              child: Icon(
                Icons.local_taxi_rounded,
                size: 36,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
            trailing: Expanded(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: Space.md),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (tokens.email case final email?)
                        Padding(
                          padding: const EdgeInsets.only(bottom: Space.xs),
                          child: Tooltip(
                            message: email,
                            child: const Icon(Icons.account_circle_outlined),
                          ),
                        ),
                      IconButton(
                        tooltip: 'Wyloguj',
                        icon: const Icon(Icons.logout),
                        onPressed: () => ref.read(authControllerProvider.notifier).logout(),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            destinations: [
              for (final (_, icon, label) in _destinations)
                NavigationRailDestination(icon: Icon(icon), label: Text(label)),
            ],
            onDestinationSelected: (i) => context.go(_destinations[i].$1),
          ),
          const VerticalDivider(width: 1),
          Expanded(child: child),
        ],
      ),
    );
  }
}

class NoAccessScreen extends ConsumerWidget {
  const NoAccessScreen({this.email, super.key});

  final String? email;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_outline, size: 56, color: Theme.of(context).colorScheme.error),
            const SizedBox(height: Space.md),
            Text('Brak uprawnień', style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: Space.xs),
            Text(
              'Konto ${email ?? ''} nie ma roli administratora. '
              'Zaloguj się kontem administratora gminy.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: Space.lg),
            FilledButton(
              onPressed: () => ref.read(authControllerProvider.notifier).logout(),
              child: const Text('Wyloguj'),
            ),
          ],
        ),
      ),
    ),
  );
}
