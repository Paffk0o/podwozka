import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'home_screen.dart';

abstract final class Routes {
  static const home = '/home';
}

final routerProvider = Provider<GoRouter>(
  (ref) => createAuthRouter(
    ref,
    login: const CredentialsLoginScreen(
      title: 'Podwózka Kierowca',
      subtitle: 'Woź sąsiadów i zarabiaj w swojej gminie.',
      registerLabel: 'Nie masz konta? Załóż konto kierowcy',
    ),
    register: const RegisterScreen(
      title: 'Załóż konto kierowcy',
      subtitle: 'Załóż konto, a potem uzupełnij dane pojazdu i zacznij woźić sąsiadów.',
      signupApp: RegisterRequestSignupAppEnum.driver,
      submitLabel: 'Załóż konto kierowcy',
    ),
    homePath: Routes.home,
    routes: [
      GoRoute(
        path: Routes.home,
        builder: (_, _) => const ProfileGate(child: HomeScreen()),
      ),
    ],
  ),
);
