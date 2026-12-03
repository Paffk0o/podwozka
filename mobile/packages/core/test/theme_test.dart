import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podwozka_core/podwozka_core.dart';

void main() {
  group('podwozkaTheme', () {
    test('uses the Figma colour scheme in light and dark mode', () {
      final light = podwozkaTheme(Brightness.light);
      final dark = podwozkaTheme(Brightness.dark);
      expect(light.useMaterial3, isTrue);
      expect(light.colorScheme.primary, const Color(0xFF006B57));
      expect(light.colorScheme.surface, const Color(0xFFF5FBF7));
      expect(light.colorScheme.error, const Color(0xFFBA1A1A));
      expect(dark.colorScheme.primary, const Color(0xFF7FD6BC));
      expect(dark.colorScheme.surface, const Color(0xFF0F1512));
      expect(dark.colorScheme.brightness, Brightness.dark);
      expect(light.scaffoldBackgroundColor, light.colorScheme.surface);
    });

    test('text theme follows Figma sizes and the bundled font', () {
      final t = podwozkaTheme(Brightness.light).textTheme;
      expect(t.headlineLarge!.fontSize, 28);
      expect(t.headlineLarge!.fontWeight, FontWeight.w700);
      expect(t.bodyLarge!.fontSize, 18);
      expect(t.bodyMedium!.fontSize, 16);
      expect(t.labelSmall!.fontSize, 13);
      expect(t.titleLarge!.fontFamily, podwozkaFontFamily);
      expect(t.bodySmall!.fontFamily, podwozkaFontFamily);
    });

    test('tokens extension carries map/custom colours and display styles', () {
      final light = podwozkaTheme(Brightness.light).extension<PodwozkaTokens>()!;
      final dark = podwozkaTheme(Brightness.dark).extension<PodwozkaTokens>()!;
      expect(light.star, const Color(0xFFB86E00));
      expect(dark.star, const Color(0xFFFFC24A));
      expect(light.mapWater, const Color(0xFFBFD9E8));
      expect(dark.mapRoad, const Color(0xFF3A433E));
      expect(light.displayCountdown.fontSize, 48);
      expect(light.displayPrice.fontSize, 36);
      expect(
        PodwozkaTokens.light.lerp(PodwozkaTokens.dark, 1).success,
        PodwozkaTokens.dark.success,
      );
    });

    test('component themes use radius tokens', () {
      final theme = podwozkaTheme(Brightness.light);
      final input = theme.inputDecorationTheme.border! as OutlineInputBorder;
      expect(input.borderRadius, BorderRadius.circular(Radii.md));
      expect(
        (theme.cardTheme.shape! as RoundedRectangleBorder).borderRadius,
        BorderRadius.circular(Radii.lg),
      );
      expect(
        (theme.dialogTheme.shape! as RoundedRectangleBorder).borderRadius,
        BorderRadius.circular(Radii.xl),
      );
      expect(theme.chipTheme.shape, isA<StadiumBorder>());
      expect(theme.filledButtonTheme.style!.minimumSize!.resolve({}), const Size.fromHeight(56));
    });

    test('compact theme has desktop-sized buttons', () {
      final theme = podwozkaTheme(Brightness.light, compact: true);
      expect(theme.filledButtonTheme.style!.minimumSize!.resolve({}), const Size(64, 44));
    });

    testWidgets('tokens are reachable via context', (tester) async {
      late PodwozkaTokens tokens;
      await tester.pumpWidget(
        MaterialApp(
          theme: podwozkaTheme(Brightness.dark),
          home: Builder(
            builder: (context) {
              tokens = context.tokens;
              return const Scaffold(body: Text('Cześć'));
            },
          ),
        ),
      );
      expect(tokens.success, const Color(0xFF8BD99A));
      expect(tester.takeException(), isNull);
    });
  });
}
