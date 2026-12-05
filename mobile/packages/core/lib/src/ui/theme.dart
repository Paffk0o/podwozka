import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'tokens.dart';

export 'tokens.dart';

/// Material 3 colour schemes from the Figma file (`color/*`, light and dark mode).
/// Slots Figma does not define (`surfaceContainerLowest`, `surfaceDim`, `surfaceBright`,
/// `inversePrimary`, `scrim`, `shadow`) are derived in the same tonal family.
ColorScheme _podwozkaScheme(Brightness brightness) {
  // Each slot: (light, dark) — side by side so the two modes stay in sync.
  Color c(int light, int dark) => Color(brightness == Brightness.light ? light : dark);
  return ColorScheme(
    brightness: brightness,
    primary: c(0xFF006B57, 0xFF7FD6BC),
    onPrimary: c(0xFFFFFFFF, 0xFF00382C),
    primaryContainer: c(0xFFA0F2D8, 0xFF005141),
    onPrimaryContainer: c(0xFF002019, 0xFFA0F2D8),
    secondary: c(0xFF4B635A, 0xFFB2CCC1),
    onSecondary: c(0xFFFFFFFF, 0xFF1D352D),
    secondaryContainer: c(0xFFCDE8DC, 0xFF344C43),
    onSecondaryContainer: c(0xFF082018, 0xFFCDE8DC),
    tertiary: c(0xFF3F6377, 0xFFA8CBE3),
    onTertiary: c(0xFFFFFFFF, 0xFF0E3446),
    tertiaryContainer: c(0xFFC4E7FF, 0xFF284B5E),
    onTertiaryContainer: c(0xFF001E2D, 0xFFC4E7FF),
    error: c(0xFFBA1A1A, 0xFFFFB4AB),
    onError: c(0xFFFFFFFF, 0xFF690005),
    errorContainer: c(0xFFFFDAD6, 0xFF93000A),
    onErrorContainer: c(0xFF410002, 0xFFFFDAD6),
    surface: c(0xFFF5FBF7, 0xFF0F1512),
    onSurface: c(0xFF171D1A, 0xFFDEE4E0),
    onSurfaceVariant: c(0xFF3F4945, 0xFFBFC9C3),
    outline: c(0xFF6F7975, 0xFF89938E),
    outlineVariant: c(0xFFBFC9C3, 0xFF3F4945),
    surfaceContainerLowest: c(0xFFFFFFFF, 0xFF0A0F0D),
    surfaceContainerLow: c(0xFFEFF5F1, 0xFF171D1A),
    surfaceContainer: c(0xFFE9EFEB, 0xFF1B211E),
    surfaceContainerHigh: c(0xFFE4EAE6, 0xFF252B28),
    surfaceContainerHighest: c(0xFFDEE4E0, 0xFF303633),
    surfaceDim: c(0xFFD5DBD7, 0xFF0F1512),
    surfaceBright: c(0xFFF5FBF7, 0xFF353B38),
    inverseSurface: c(0xFF2C322F, 0xFFDEE4E0),
    onInverseSurface: c(0xFFECF2EE, 0xFF2C322F),
    inversePrimary: c(0xFF7FD6BC, 0xFF006B57),
    surfaceTint: c(0xFF006B57, 0xFF7FD6BC),
    scrim: c(0xFF000000, 0xFF000000),
    shadow: c(0xFF000000, 0xFF000000),
  );
}

final podwozkaLightScheme = _podwozkaScheme(Brightness.light);
final podwozkaDarkScheme = _podwozkaScheme(Brightness.dark);

TextStyle _text(double size, double lineHeight, FontWeight weight) => TextStyle(
  fontFamily: podwozkaFontFamily,
  fontSize: size,
  height: lineHeight / size,
  fontWeight: weight,
  fontVariations: [FontVariation.weight(weight.value.toDouble())],
  letterSpacing: 0,
);

/// Text styles from Figma (`Headline/*`, `Title/*`, `Body/*`, `Label/*`); slots Figma does
/// not define keep the Material 3 sizes, only with the brand font.
TextTheme _textTheme(Brightness brightness) {
  final base = Typography.material2021().black.apply(fontFamily: podwozkaFontFamily);
  return base.copyWith(
    headlineLarge: _text(28, 36, FontWeight.w700),
    headlineSmall: _text(24, 32, FontWeight.w700),
    titleLarge: _text(22, 28, FontWeight.w600),
    titleMedium: _text(18, 24, FontWeight.w600),
    bodyLarge: _text(18, 26, FontWeight.w400),
    bodyMedium: _text(16, 24, FontWeight.w400),
    labelLarge: _text(18, 24, FontWeight.w700),
    labelMedium: _text(15, 20, FontWeight.w600),
    labelSmall: _text(13, 16, FontWeight.w600),
  );
}

/// The apps' theme. [compact] gives desktop-sized buttons (admin panel); the phone theme
/// uses 56 px high buttons stretched to the full width.
ThemeData podwozkaTheme(Brightness brightness, {bool compact = false}) {
  final scheme = brightness == Brightness.dark ? podwozkaDarkScheme : podwozkaLightScheme;
  final textTheme = _textTheme(brightness)
      .apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface);
  // Figma: buttons are pills (`radius/full`).
  const buttonShape = StadiumBorder();
  final buttonSize = compact ? const Size(64, 44) : const Size.fromHeight(56);
  final buttonText = textTheme.labelLarge;
  OutlineInputBorder border(Color color, [double width = 1]) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(Radii.md),
    borderSide: BorderSide(color: color, width: width),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    canvasColor: scheme.surface,
    fontFamily: podwozkaFontFamily,
    textTheme: textTheme,
    extensions: [brightness == Brightness.dark ? PodwozkaTokens.dark : PodwozkaTokens.light],
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: textTheme.titleLarge?.copyWith(color: scheme.onSurface),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: buttonSize,
        shape: buttonShape,
        textStyle: buttonText,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        minimumSize: buttonSize,
        shape: buttonShape,
        textStyle: buttonText,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: buttonSize,
        shape: buttonShape,
        textStyle: buttonText,
        side: BorderSide(color: scheme.outline, width: 1.5),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: compact ? const Size(64, 44) : const Size(64, 48),
        shape: buttonShape,
        textStyle: buttonText,
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: scheme.surfaceContainerLowest,
      contentPadding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.md),
      border: border(scheme.outline),
      enabledBorder: border(scheme.outline),
      focusedBorder: border(scheme.primary, 2),
      errorBorder: border(scheme.error),
      focusedErrorBorder: border(scheme.error, 2),
      disabledBorder: border(scheme.outlineVariant),
      labelStyle: textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
      hintStyle: textTheme.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
    ),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.lg),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    chipTheme: ChipThemeData(
      shape: const StadiumBorder(),
      side: BorderSide(color: scheme.outlineVariant),
      labelStyle: textTheme.labelMedium,
      backgroundColor: scheme.surfaceContainer,
      selectedColor: scheme.secondaryContainer,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surfaceContainer,
      indicatorColor: scheme.secondaryContainer,
      surfaceTintColor: Colors.transparent,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700, color: scheme.onSurface)
            : textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: scheme.surfaceContainer,
      indicatorColor: scheme.secondaryContainer,
      selectedLabelTextStyle: textTheme.labelMedium?.copyWith(color: scheme.onSurface),
      unselectedLabelTextStyle: textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: scheme.inverseSurface,
      contentTextStyle: textTheme.bodyMedium?.copyWith(color: scheme.onInverseSurface),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.md)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.xl)),
      titleTextStyle: textTheme.titleLarge,
      contentTextStyle: textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.xl)),
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      linearMinHeight: 6,
      borderRadius: BorderRadius.circular(3),
      linearTrackColor: scheme.surfaceContainerHighest,
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
    listTileTheme: ListTileThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.md)),
    ),
  );
}

/// Polish only (UI texts, date picker, `pl_PL` formats).
const podwozkaLocale = Locale('pl', 'PL');
const podwozkaSupportedLocales = [podwozkaLocale];
const podwozkaLocalizationsDelegates = <LocalizationsDelegate<Object?>>[
  GlobalMaterialLocalizations.delegate,
  GlobalWidgetsLocalizations.delegate,
  GlobalCupertinoLocalizations.delegate,
];
