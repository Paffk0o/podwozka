import 'package:flutter/material.dart';

// Design tokens from the Figma file â€žPodwozka - UIâ€ť (page â€žStylesâ€ť, frame â€žFoundationsâ€ť).
// Update them together with docs in mobile/README.md (â€žMotyw / design system z Figmyâ€ť).

/// Spacing scale (`space/*`).
abstract final class Space {
  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
  static const double xxl = 48;
}

/// Corner radii (`radius/*`).
abstract final class Radii {
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 28;
  static const double full = 999;
}

/// Font family bundled in `podwozka_core` (Atkinson Hyperlegible Next, SIL OFL 1.1).
const podwozkaFontFamily = 'packages/podwozka_core/AtkinsonHyperlegibleNext';

/// Colours and text styles that Material 3 `ColorScheme` / `TextTheme` have no slot for.
/// Read with `Theme.of(context).extension<PodwozkaTokens>()!` or `context.tokens`.
@immutable
class PodwozkaTokens extends ThemeExtension<PodwozkaTokens> {
  const PodwozkaTokens({
    required this.mapLand,
    required this.mapPark,
    required this.mapWater,
    required this.mapRoad,
    required this.star,
    required this.success,
    required this.displayCountdown,
    required this.displayPrice,
  });

  final Color mapLand;
  final Color mapPark;
  final Color mapWater;
  final Color mapRoad;

  /// Rating star (`color/custom/star`).
  final Color star;

  /// Positive state (`color/custom/success`).
  final Color success;

  /// `Display/Countdown` â€” 48/56, ExtraBold.
  final TextStyle displayCountdown;

  /// `Display/Price` â€” 36/44, ExtraBold.
  final TextStyle displayPrice;

  static const light = PodwozkaTokens(
    mapLand: Color(0xFFE8EFE6),
    mapPark: Color(0xFFCFE5C8),
    mapWater: Color(0xFFBFD9E8),
    mapRoad: Color(0xFFFFFFFF),
    star: Color(0xFFB86E00),
    success: Color(0xFF1E7D32),
    displayCountdown: _displayCountdown,
    displayPrice: _displayPrice,
  );

  static const dark = PodwozkaTokens(
    mapLand: Color(0xFF1E2622),
    mapPark: Color(0xFF243527),
    mapWater: Color(0xFF1C3440),
    mapRoad: Color(0xFF3A433E),
    star: Color(0xFFFFC24A),
    success: Color(0xFF8BD99A),
    displayCountdown: _displayCountdown,
    displayPrice: _displayPrice,
  );

  @override
  PodwozkaTokens copyWith({
    Color? mapLand,
    Color? mapPark,
    Color? mapWater,
    Color? mapRoad,
    Color? star,
    Color? success,
    TextStyle? displayCountdown,
    TextStyle? displayPrice,
  }) => PodwozkaTokens(
    mapLand: mapLand ?? this.mapLand,
    mapPark: mapPark ?? this.mapPark,
    mapWater: mapWater ?? this.mapWater,
    mapRoad: mapRoad ?? this.mapRoad,
    star: star ?? this.star,
    success: success ?? this.success,
    displayCountdown: displayCountdown ?? this.displayCountdown,
    displayPrice: displayPrice ?? this.displayPrice,
  );

  @override
  PodwozkaTokens lerp(ThemeExtension<PodwozkaTokens>? other, double t) {
    if (other is! PodwozkaTokens) return this;
    return PodwozkaTokens(
      mapLand: Color.lerp(mapLand, other.mapLand, t)!,
      mapPark: Color.lerp(mapPark, other.mapPark, t)!,
      mapWater: Color.lerp(mapWater, other.mapWater, t)!,
      mapRoad: Color.lerp(mapRoad, other.mapRoad, t)!,
      star: Color.lerp(star, other.star, t)!,
      success: Color.lerp(success, other.success, t)!,
      displayCountdown: TextStyle.lerp(displayCountdown, other.displayCountdown, t)!,
      displayPrice: TextStyle.lerp(displayPrice, other.displayPrice, t)!,
    );
  }
}

const _displayCountdown = TextStyle(
  fontFamily: podwozkaFontFamily,
  fontSize: 48,
  height: 56 / 48,
  fontWeight: FontWeight.w800,
  fontVariations: [FontVariation.weight(800)],
);

const _displayPrice = TextStyle(
  fontFamily: podwozkaFontFamily,
  fontSize: 36,
  height: 44 / 36,
  fontWeight: FontWeight.w800,
  fontVariations: [FontVariation.weight(800)],
);

extension PodwozkaThemeContext on BuildContext {
  PodwozkaTokens get tokens => Theme.of(this).extension<PodwozkaTokens>()!;
}
