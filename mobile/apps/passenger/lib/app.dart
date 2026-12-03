import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:podwozka_core/podwozka_core.dart';

import 'features/ride_tracking/providers/active_ride_controller.dart';
import 'push_navigation.dart';
import 'router.dart';

class PassengerApp extends ConsumerWidget {
  const PassengerApp({super.key});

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
        onOpen: (message) {
          // The app may have been in the background for a while: reload the ride from REST.
          ref.invalidate(activeRideProvider);
          ref.read(routerProvider).go(passengerPushTarget(message));
        },
        child: child!,
      ),
    );
  }
}
