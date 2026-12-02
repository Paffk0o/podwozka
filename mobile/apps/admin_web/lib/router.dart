import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'features/drivers/drivers_screen.dart';
import 'features/regions/regions_screen.dart';
import 'features/rides/rides_screen.dart';
import 'routes.dart';
import 'ui/admin_shell.dart';

final routerProvider = Provider<GoRouter>(
  (ref) => createAuthRouter(
    ref,
    login: const _DesktopLogin(),
    homePath: Routes.drivers,
    routes: [
      ShellRoute(
        builder: (_, state, child) => AdminShell(location: state.matchedLocation, child: child),
        routes: [
          GoRoute(path: Routes.drivers, pageBuilder: (_, _) => _page(const DriversScreen())),
          GoRoute(path: Routes.rides, pageBuilder: (_, _) => _page(const RidesScreen())),
          GoRoute(path: Routes.regions, pageBuilder: (_, _) => _page(const RegionsScreen())),
        ],
      ),
    ],
  ),
);

/// The shared (phone-sized) login screen as a card in the middle of a desktop window.
class _DesktopLogin extends StatelessWidget {
  const _DesktopLogin();

  @override
  Widget build(BuildContext context) => const Scaffold(
    body: Center(
      child: SizedBox(
        width: 440,
        height: 520,
        child: Card(
          clipBehavior: Clip.antiAlias,
          child: LoginScreen(
            title: 'Podwózka — panel admina',
            subtitle: 'Wnioski kierowców, kursy i cenniki gmin.',
          ),
        ),
      ),
    ),
  );
}

/// Sections switch without a page animation (desktop panel).
Page<void> _page(Widget child) => NoTransitionPage<void>(child: Material(child: child));
