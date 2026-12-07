import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'features/work/providers/work_controller.dart';
import 'push_navigation.dart';
import 'router.dart';

class DriverApp extends ConsumerWidget {
  const DriverApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp.router(
      title: ref.watch(appConfigProvider).appName,
      theme: podwozkaTheme(Brightness.light),
      darkTheme: podwozkaTheme(Brightness.dark),
      routerConfig: ref.watch(routerProvider),
      locale: podwozkaLocale,
      supportedLocales: podwozkaSupportedLocales,
      localizationsDelegates: podwozkaLocalizationsDelegates,
      debugShowCheckedModeBanner: false,
      builder: (context, child) => PushNotificationListener(
        deniedMessage:
            'Powiadomienia są wyłączone — bez nich nie dostaniesz ofert zleceń, gdy aplikacja jest w tle. '
            'Włącz je w ustawieniach telefonu.',
        onOpen: (message) => openDriverPush(ref, message),
        child: child!,
      ),
    );
  }
}

/// A tapped push: home, the right tab, and fresh state (the offer may have come while the app
/// was in the background).
void openDriverPush(WidgetRef ref, PushMessage message) {
  ref.read(workTabProvider.notifier).select(driverPushTab(message));
  if (ref.read(workProvider.exists)) unawaited(ref.read(workProvider.notifier).refresh());
  ref.read(routerProvider).go(Routes.home);
}
