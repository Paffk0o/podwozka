import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'auth/login_error.dart';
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

/// The shared (phone-sized) login screen as a card in the middle of a desktop window,
/// with the reason of a failed login redirect and a hint about using one tab.
class _DesktopLogin extends ConsumerWidget {
  const _DesktopLogin();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final error = ref.watch(loginRedirectErrorProvider);
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          child: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(
                  height: 520,
                  child: Card(
                    clipBehavior: Clip.antiAlias,
                    child: LoginScreen(
                      title: 'Podwózka — panel admina',
                      subtitle: 'Wnioski kierowców, kursy i cenniki gmin.',
                    ),
                  ),
                ),
                if (error != null) ...[
                  const SizedBox(height: Space.sm),
                  InlineMessage(error, kind: InlineMessageKind.error),
                ],
                const SizedBox(height: Space.sm),
                Text(
                  adminSingleTabHint,
                  style: Theme.of(context).textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Keycloak rotates refresh tokens and every tab keeps its own session: a second tab with the
/// panel can end the session of the first one.
const adminSingleTabHint =
    'Otwieraj panel tylko w jednej karcie — w drugiej karcie możesz zostać wylogowany.';

/// Sections switch without a page animation (desktop panel).
Page<void> _page(Widget child) => NoTransitionPage<void>(child: Material(child: child));
