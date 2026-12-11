import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'features/onboarding/providers/onboarding_controller.dart';
import 'features/onboarding/ui/onboarding_screen.dart';
import 'features/board/board_screen.dart';
import 'features/earnings/earnings_screen.dart';
import 'features/history/history_screen.dart';
import 'features/work/ui/work_screen.dart';
import 'push_navigation.dart';
import 'router.dart';

/// Approved driver with the `driver` role in the token → work mode; everyone else → application.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasRole = ref.watch(
      authControllerProvider.select((auth) => auth.value?.hasRole('driver') ?? false),
    );
    final status = ref.watch(onboardingProvider.select((s) => s.value?.profile?.status));
    if (hasRole && status == DriverStatus.approved) return const WorkScreen();
    return const OnboardingScreen();
  }
}

/// Work mode: Praca (online, offers, ride) · Giełda · Zarobki · Historia.
class WorkScreen extends ConsumerWidget {
  const WorkScreen({super.key});

  static const _titles = ['Podwózka Kierowca', 'Giełda rezerwacji', 'Zarobki', 'Historia kursów'];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = ref.watch(workTabProvider);
    final connection = ref.watch(wsConnectionStateProvider).value;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(_titles[tab]),
        bottom: connection == WsConnectionState.waitingToReconnect
            ? PreferredSize(
                preferredSize: const Size.fromHeight(24),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(left: Space.md, bottom: Space.xxs),
                    child: Text(
                      'Łączenie z serwerem…',
                      style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.error),
                    ),
                  ),
                ),
              )
            : null,
        actions: [
          IconButton(
            tooltip: 'Moje dokumenty',
            icon: const Icon(Icons.badge_outlined),
            onPressed: () => context.push(Routes.documents),
          ),
          IconButton(
            tooltip: 'Wyloguj',
            icon: const Icon(Icons.logout),
            onPressed: () => ref.read(authControllerProvider.notifier).logout(),
          ),
        ],
      ),
      // The work tab stays alive (map, offer countdown) while other tabs are open.
      body: IndexedStack(
        index: tab,
        children: [
          const WorkPanelScreen(),
          if (tab == WorkTabs.board) const BoardScreen() else const SizedBox.shrink(),
          if (tab == WorkTabs.earnings) const EarningsScreen() else const SizedBox.shrink(),
          if (tab == WorkTabs.history) const DriverHistoryScreen() else const SizedBox.shrink(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: ref.read(workTabProvider.notifier).select,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.local_taxi), label: 'Praca'),
          NavigationDestination(icon: Icon(Icons.event_note), label: 'Giełda'),
          NavigationDestination(icon: Icon(Icons.payments), label: 'Zarobki'),
          NavigationDestination(icon: Icon(Icons.history), label: 'Historia'),
        ],
      ),
    );
  }
}
