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

  // Palette inspired by siwakotiutsav.com.np
  static const Color lightBackground = Color(0xFFFFFFFF);
  static const Color lightSurface = Color(0xFFF8FAFC);
  static const Color lightSurfaceAlt = Color(0xFFF1F5F9);
  static const Color lightBorder = Color(0xFFE2E8F0);
  static const Color lightTextPrimary = Color(0xFF0F172A);
  static const Color lightTextSecondary = Color(0xFF475569);
  static const Color lightAccentDefault = Color(0xFF1D4ED8);

  static const Color darkBackground = Color(0xFF0B1120);
  static const Color darkSurface = Color(0xFF111827);
  static const Color darkSurfaceAlt = Color(0xFF1E293B);
  static const Color darkBorder = Color(0xFF1E293B);
  static const Color darkTextPrimary = Color(0xFFF8FAFC);
  static const Color darkTextSecondary = Color(0xFF94A3B8);
  static const Color darkAccentDefault = Color(0xFF60A5FA);

  static ThemeData light(BrandAccent accent, UiDensity density) {
    final primary = accent == BrandAccent.indigoSlate
        ? lightAccentDefault
        : accent.color;
    final scheme = ColorScheme.fromSeed(
      seedColor: primary,
      brightness: Brightness.light,
      surface: lightBackground,
    ).copyWith(
      primary: primary,
      secondary: const Color(0xFF2563EB),
      surface: lightBackground,
      onSurface: lightTextPrimary,
      onSurfaceVariant: lightTextSecondary,
      outline: lightBorder,
      outlineVariant: lightBorder,
      surfaceContainerLowest: lightBackground,
      surfaceContainerLow: lightSurface,
      surfaceContainer: lightSurface,
      surfaceContainerHigh: lightSurfaceAlt,
      surfaceContainerHighest: lightBorder,
    );
    return _baseTheme(scheme, density, Brightness.light);
  }

  static ThemeData dark(BrandAccent accent, UiDensity density) {
    final primary = accent == BrandAccent.indigoSlate
        ? darkAccentDefault
        : accent.color;
    final scheme = ColorScheme.fromSeed(
      seedColor: primary,
      brightness: Brightness.dark,
      surface: darkBackground,
    ).copyWith(
      primary: primary,
      secondary: const Color(0xFF3B82F6),
      surface: darkBackground,
      onSurface: darkTextPrimary,
      onSurfaceVariant: darkTextSecondary,
      outline: darkBorder,
      outlineVariant: darkBorder,
      surfaceContainerLowest: darkSurface,
      surfaceContainerLow: darkSurface,
      surfaceContainer: darkSurfaceAlt,
      surfaceContainerHigh: darkSurfaceAlt,
      surfaceContainerHighest: const Color(0xFF334155),
    );
    return _baseTheme(scheme, density, Brightness.dark);
  }

  static ThemeData _baseTheme(
    ColorScheme scheme,
    UiDensity density,
    Brightness brightness,
  ) {
    final isDark = brightness == Brightness.dark;
    final borderColor = isDark ? darkBorder : lightBorder;
    return ThemeData(
      useMaterial3: true,
      fontFamily: 'Inter',
      colorScheme: scheme,
      visualDensity: density.visualDensity,
      scaffoldBackgroundColor: scheme.surface,
      cardTheme: CardThemeData(
        elevation: 0,
        color: isDark ? darkSurface : lightSurface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: borderColor, width: 1),
        ),
      ),
      appBarTheme: AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0.5,
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontFamily: 'Inter',
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
          color: scheme.onSurface,
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: isDark ? darkSurface : lightBackground,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: borderColor, width: 1),
        ),
        textStyle: TextStyle(
          fontFamily: 'Inter',
          color: scheme.onSurface,
          fontSize: 14,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark ? darkSurfaceAlt : lightSurface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: borderColor),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: borderColor),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.primary, width: 1.6),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          textStyle: const TextStyle(
            fontFamily: 'Inter',
            fontWeight: FontWeight.w600,
            fontSize: 14.5,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          side: BorderSide(color: borderColor),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          textStyle: const TextStyle(
            fontFamily: 'Inter',
            fontWeight: FontWeight.w600,
            fontSize: 14.5,
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: isDark ? darkSurfaceAlt : lightSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: borderColor),
        ),
      ),
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: borderColor),
        ),
        backgroundColor: isDark ? darkSurface : lightBackground,
        surfaceTintColor: Colors.transparent,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          side: BorderSide(color: borderColor),
        ),
        backgroundColor: isDark ? darkSurface : lightBackground,
        surfaceTintColor: Colors.transparent,
      ),
      dividerTheme: DividerThemeData(
        color: borderColor,
        thickness: 1,
      ),
    );
  }
}
