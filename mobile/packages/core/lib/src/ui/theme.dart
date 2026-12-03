import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'tokens.dart';

export 'tokens.dart';

/// Material 3 colour schemes from the Figma file (`color/*`, light and dark mode).
/// Slots Figma does not define (`surfaceContainerLowest`, `surfaceDim`, `surfaceBright`,
/// `inversePrimary`, `scrim`, `shadow`) are derived in the same tonal family.
const podwozkaLightScheme = ColorScheme(
  brightness: Brightness.light,
  primary: Color(0xFF006B57),
  onPrimary: Color(0xFFFFFFFF),
  primaryContainer: Color(0xFFA0F2D8),
  onPrimaryContainer: Color(0xFF002019),
  secondary: Color(0xFF4B635A),
  onSecondary: Color(0xFFFFFFFF),
  secondaryContainer: Color(0xFFCDE8DC),
  onSecondaryContainer: Color(0xFF082018),
  tertiary: Color(0xFF3F6377),
  onTertiary: Color(0xFFFFFFFF),
  tertiaryContainer: Color(0xFFC4E7FF),
  onTertiaryContainer: Color(0xFF001E2D),
  error: Color(0xFFBA1A1A),
  onError: Color(0xFFFFFFFF),
  errorContainer: Color(0xFFFFDAD6),
  onErrorContainer: Color(0xFF410002),
  surface: Color(0xFFF5FBF7),
  onSurface: Color(0xFF171D1A),
  onSurfaceVariant: Color(0xFF3F4945),
  outline: Color(0xFF6F7975),
  outlineVariant: Color(0xFFBFC9C3),
  surfaceContainerLowest: Color(0xFFFFFFFF),
  surfaceContainerLow: Color(0xFFEFF5F1),
  surfaceContainer: Color(0xFFE9EFEB),
  surfaceContainerHigh: Color(0xFFE4EAE6),
  surfaceContainerHighest: Color(0xFFDEE4E0),
  surfaceDim: Color(0xFFD5DBD7),
  surfaceBright: Color(0xFFF5FBF7),
  inverseSurface: Color(0xFF2C322F),
  onInverseSurface: Color(0xFFECF2EE),
  inversePrimary: Color(0xFF7FD6BC),
  surfaceTint: Color(0xFF006B57),
  scrim: Color(0xFF000000),
  shadow: Color(0xFF000000),
);

const podwozkaDarkScheme = ColorScheme(
  brightness: Brightness.dark,
  primary: Color(0xFF7FD6BC),
  onPrimary: Color(0xFF00382C),
  primaryContainer: Color(0xFF005141),
  onPrimaryContainer: Color(0xFFA0F2D8),
  secondary: Color(0xFFB2CCC1),
  onSecondary: Color(0xFF1D352D),
  secondaryContainer: Color(0xFF344C43),
  onSecondaryContainer: Color(0xFFCDE8DC),
  tertiary: Color(0xFFA8CBE3),
  onTertiary: Color(0xFF0E3446),
  tertiaryContainer: Color(0xFF284B5E),
  onTertiaryContainer: Color(0xFFC4E7FF),
  error: Color(0xFFFFB4AB),
  onError: Color(0xFF690005),
  errorContainer: Color(0xFF93000A),
  onErrorContainer: Color(0xFFFFDAD6),
  surface: Color(0xFF0F1512),
  onSurface: Color(0xFFDEE4E0),
  onSurfaceVariant: Color(0xFFBFC9C3),
  outline: Color(0xFF89938E),
  outlineVariant: Color(0xFF3F4945),
  surfaceContainerLowest: Color(0xFF0A0F0D),
  surfaceContainerLow: Color(0xFF171D1A),
  surfaceContainer: Color(0xFF1B211E),
  surfaceContainerHigh: Color(0xFF252B28),
  surfaceContainerHighest: Color(0xFF303633),
  surfaceDim: Color(0xFF0F1512),
  surfaceBright: Color(0xFF353B38),
  inverseSurface: Color(0xFFDEE4E0),
  onInverseSurface: Color(0xFF2C322F),
  inversePrimary: Color(0xFF006B57),
  surfaceTint: Color(0xFF7FD6BC),
  scrim: Color(0xFF000000),
  shadow: Color(0xFF000000),
);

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
  final buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.md));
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
        side: BorderSide(color: scheme.outline),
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
      fillColor: scheme.surfaceContainerLow,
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
      labelTextStyle: WidgetStatePropertyAll(textTheme.labelMedium),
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
