import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../auth/auth_tokens.dart';
import '../providers.dart';

/// Paths handled by [createAuthRouter]. Apps add their own routes under [homePath].
abstract final class AuthRoutes {
  static const splash = '/';
  static const login = '/login';
  static const register = '/register';
}

/// GoRouter that keeps signed-out users on the login screen (or [register], when given) and
/// signed-in users away from them.
///
/// ```dart
/// final routerProvider = Provider<GoRouter>((ref) => createAuthRouter(
///   ref,
///   login: const LoginScreen(title: ..., subtitle: ...),
///   homePath: '/home',
///   routes: [GoRoute(path: '/home', builder: (_, _) => const HomeScreen())],
/// ));
/// ```
GoRouter createAuthRouter(
  Ref ref, {
  required Widget login,
  Widget? register,
  required String homePath,
  required List<RouteBase> routes,
}) {
  // Bridge Riverpod -> Listenable so GoRouter re-runs `redirect` when the session changes.
  final authState = ValueNotifier<AsyncValue<AuthTokens?>>(ref.read(authControllerProvider));
  ref.listen(authControllerProvider, (_, next) => authState.value = next);
  ref.onDispose(authState.dispose);

  final router = GoRouter(
    initialLocation: AuthRoutes.splash,
    refreshListenable: authState,
    redirect: (context, state) => authRedirect(
      auth: authState.value,
      location: state.matchedLocation,
      homePath: homePath,
      publicPaths: {AuthRoutes.login, if (register != null) AuthRoutes.register},
    ),
    routes: [
      GoRoute(path: AuthRoutes.splash, builder: (_, _) => const SplashScreen()),
      GoRoute(path: AuthRoutes.login, builder: (_, _) => login),
      if (register != null) GoRoute(path: AuthRoutes.register, builder: (_, _) => register),
      ...routes,
    ],
  );
  ref.onDispose(router.dispose);
  return router;
}

/// Pure redirect logic (unit-tested). [publicPaths] = screens open to signed-out users
/// (login, and register in the mobile apps); signed-in users are moved off them.
String? authRedirect({
  required AsyncValue<AuthTokens?> auth,
  required String location,
  required String homePath,
  Set<String> publicPaths = const {AuthRoutes.login},
}) {
  final isPublic = publicPaths.contains(location);
  if (!auth.hasValue) {
    // Still restoring the session from secure storage (or it failed) — wait on the splash.
    if (auth.hasError) return isPublic ? null : AuthRoutes.login;
    return AuthRoutes.splash;
  }
  final signedIn = auth.value != null;
  if (!signedIn) return isPublic ? null : AuthRoutes.login;
  if (isPublic || location == AuthRoutes.splash) return homePath;
  return null;
}

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: CircularProgressIndicator()));
}
