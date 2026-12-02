import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'router.dart';

/// The apps' theme with desktop-sized buttons (the phone theme stretches FilledButton to
/// the full width).
ThemeData adminTheme(Brightness brightness) => podwozkaTheme(brightness).copyWith(
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
  ),
);

/// Riverpod 3 retries failed providers automatically; the panel shows the error with
/// „Spróbuj ponownie” instead (no silent retries of 403/409 etc.).
Duration? noAutoRetry(int retryCount, Object error) => null;

class AdminApp extends ConsumerWidget {
  const AdminApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp.router(
    title: ref.watch(appConfigProvider).appName,
    theme: adminTheme(Brightness.light),
    darkTheme: adminTheme(Brightness.dark),
    routerConfig: ref.watch(routerProvider),
    locale: podwozkaLocale,
    supportedLocales: podwozkaSupportedLocales,
    localizationsDelegates: podwozkaLocalizationsDelegates,
    debugShowCheckedModeBanner: false,
  );
}
