import 'package:flutter/material.dart';
import '../branding/app_branding.dart';

enum UiDensity {
  compact('Compact', VisualDensity.compact),
  standard('Standard', VisualDensity.standard),
  comfortable('Comfortable', VisualDensity.comfortable);

  const UiDensity(this.label, this.visualDensity);
  final String label;
  final VisualDensity visualDensity;

  static UiDensity fromName(String? name) => UiDensity.values.firstWhere(
        (e) => e.name == name,
        orElse: () => UiDensity.standard,
      );
}

class AppTheme {
  AppTheme._();

  static ThemeData light(BrandAccent accent, UiDensity density) {
    final scheme = ColorScheme.fromSeed(
      seedColor: accent.color,
      brightness: Brightness.light,
      surface: const Color(0xFFF6F6F9),
    ).copyWith(
      primary: accent.color,
      surfaceContainerLowest: Colors.white,
      surfaceContainerLow: const Color(0xFFFBFBFE),
      surfaceContainer: const Color(0xFFF1F2F7),
      surfaceContainerHigh: const Color(0xFFE9EBF2),
    );
    return _baseTheme(scheme, density, Brightness.light);
  }

  static ThemeData dark(BrandAccent accent, UiDensity density) {
    final scheme = ColorScheme.fromSeed(
      seedColor: accent.color,
      brightness: Brightness.dark,
      surface: const Color(0xFF10131F),
    ).copyWith(
      surfaceContainerLowest: const Color(0xFF0C0F1A),
      surfaceContainerLow: const Color(0xFF151929),
      surfaceContainer: const Color(0xFF1B2033),
      surfaceContainerHigh: const Color(0xFF232940),
    );
    return _baseTheme(scheme, density, Brightness.dark);
  }

  static ThemeData _baseTheme(
    ColorScheme scheme,
    UiDensity density,
    Brightness brightness,
  ) {
    final isDark = brightness == Brightness.dark;
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      visualDensity: density.visualDensity,
      scaffoldBackgroundColor: scheme.surface,
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.06),
          ),
        ),
      ),
      appBarTheme: AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0.5,
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
          color: scheme.onSurface,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainer,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
        ),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        side: BorderSide.none,
      ),
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        backgroundColor: scheme.surfaceContainerLowest,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        backgroundColor: scheme.surfaceContainerLowest,
      ),
      dividerTheme: DividerThemeData(
        color: isDark
            ? Colors.white.withValues(alpha: 0.08)
            : Colors.black.withValues(alpha: 0.07),
        thickness: 1,
      ),
    );
  }
}
