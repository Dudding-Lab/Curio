import 'package:flutter/material.dart';

enum BrandPalette { petrol, blue, violet }

abstract final class BrandSpacing {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
  static const xxxl = 48.0;
}

abstract final class BrandRadius {
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
}

abstract final class BrandMotion {
  static const fast = Duration(milliseconds: 120);
  static const normal = Duration(milliseconds: 200);
  static const slow = Duration(milliseconds: 300);
}

// Generated from branding/tokens/design-tokens.json v1.1.0.
// The contract test detects changes to the original token source.
const brandColors = <(BrandPalette, Brightness), Map<String, Color>>{
  (BrandPalette.petrol, Brightness.light): {
    'background': Color(0xFFF6F9F8),
    'surface': Color(0xFFFFFFFF),
    'surfaceSubtle': Color(0xFFDCEFEB),
    'text': Color(0xFF123C40),
    'textSecondary': Color(0xFF486368),
    'primary': Color(0xFF206A70),
    'onPrimary': Color(0xFFFFFFFF),
    'accent': Color(0xFF60B8AD),
    'border': Color(0xFF6B8988),
    'focus': Color(0xFF206A70),
    'danger': Color(0xFFA12632),
    'onDanger': Color(0xFFFFFFFF),
    'success': Color(0xFF1B684C),
    'warning': Color(0xFF805000),
  },
  (BrandPalette.petrol, Brightness.dark): {
    'background': Color(0xFF0D292D),
    'surface': Color(0xFF123C40),
    'surfaceSubtle': Color(0xFF194B50),
    'text': Color(0xFFF6F9F8),
    'textSecondary': Color(0xFFB8D5D2),
    'primary': Color(0xFF60B8AD),
    'onPrimary': Color(0xFF123C40),
    'accent': Color(0xFF60B8AD),
    'border': Color(0xFF739B9B),
    'focus': Color(0xFF60B8AD),
    'danger': Color(0xFFFFB4BC),
    'onDanger': Color(0xFF451018),
    'success': Color(0xFF8AD8B1),
    'warning': Color(0xFFF6C66F),
  },
  (BrandPalette.blue, Brightness.light): {
    'background': Color(0xFFF5F8FC),
    'surface': Color(0xFFFFFFFF),
    'surfaceSubtle': Color(0xFFDDE9F8),
    'text': Color(0xFF142B4D),
    'textSecondary': Color(0xFF415A78),
    'primary': Color(0xFF28558E),
    'onPrimary': Color(0xFFFFFFFF),
    'accent': Color(0xFF649DE2),
    'border': Color(0xFF647D9C),
    'focus': Color(0xFF28558E),
    'danger': Color(0xFFA12632),
    'onDanger': Color(0xFFFFFFFF),
    'success': Color(0xFF1B684C),
    'warning': Color(0xFF805000),
  },
  (BrandPalette.blue, Brightness.dark): {
    'background': Color(0xFF0C1B30),
    'surface': Color(0xFF142B4D),
    'surfaceSubtle': Color(0xFF1C385D),
    'text': Color(0xFFF5F8FC),
    'textSecondary': Color(0xFFBBD1EE),
    'primary': Color(0xFF649DE2),
    'onPrimary': Color(0xFF0C1B30),
    'accent': Color(0xFF649DE2),
    'border': Color(0xFF7899C5),
    'focus': Color(0xFF649DE2),
    'danger': Color(0xFFFFB4BC),
    'onDanger': Color(0xFF451018),
    'success': Color(0xFF8AD8B1),
    'warning': Color(0xFFF6C66F),
  },
  (BrandPalette.violet, Brightness.light): {
    'background': Color(0xFFF9F7FC),
    'surface': Color(0xFFFFFFFF),
    'surfaceSubtle': Color(0xFFE9E1F5),
    'text': Color(0xFF302344),
    'textSecondary': Color(0xFF59486E),
    'primary': Color(0xFF624693),
    'onPrimary': Color(0xFFFFFFFF),
    'accent': Color(0xFFA28AD4),
    'border': Color(0xFF817097),
    'focus': Color(0xFF624693),
    'danger': Color(0xFFA12632),
    'onDanger': Color(0xFFFFFFFF),
    'success': Color(0xFF1B684C),
    'warning': Color(0xFF805000),
  },
  (BrandPalette.violet, Brightness.dark): {
    'background': Color(0xFF20172F),
    'surface': Color(0xFF302344),
    'surfaceSubtle': Color(0xFF43315D),
    'text': Color(0xFFF9F7FC),
    'textSecondary': Color(0xFFD9CAEF),
    'primary': Color(0xFFA28AD4),
    'onPrimary': Color(0xFF20172F),
    'accent': Color(0xFFA28AD4),
    'border': Color(0xFFA18BBE),
    'focus': Color(0xFFA28AD4),
    'danger': Color(0xFFFFB4BC),
    'onDanger': Color(0xFF451018),
    'success': Color(0xFF8AD8B1),
    'warning': Color(0xFFF6C66F),
  },
};

class AppTheme {
  static ThemeData get light => build(BrandPalette.petrol, Brightness.light);
  static ThemeData get dark => build(BrandPalette.petrol, Brightness.dark);

  static ThemeData build(BrandPalette palette, Brightness brightness) {
    final roles = brandColors[(palette, brightness)]!;
    Color role(String name) => roles[name]!;
    final scheme = ColorScheme.fromSeed(
      seedColor: role('primary'),
      brightness: brightness,
    ).copyWith(
      primary: role('primary'),
      onPrimary: role('onPrimary'),
      primaryContainer: role('surfaceSubtle'),
      onPrimaryContainer: role('text'),
      secondary: role('primary'),
      onSecondary: role('onPrimary'),
      secondaryContainer: role('surfaceSubtle'),
      onSecondaryContainer: role('text'),
      tertiary: role('primary'),
      onTertiary: role('onPrimary'),
      tertiaryContainer: role('surfaceSubtle'),
      onTertiaryContainer: role('text'),
      surface: role('surface'),
      onSurface: role('text'),
      onSurfaceVariant: role('textSecondary'),
      surfaceContainer: role('surfaceSubtle'),
      surfaceContainerLow: role('surface'),
      surfaceContainerHigh: role('surfaceSubtle'),
      outline: role('border'),
      error: role('danger'),
      onError: role('onDanger'),
    );
    final base = ThemeData(
      useMaterial3: true,
      fontFamily: 'Inter',
      colorScheme: scheme,
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      scaffoldBackgroundColor: role('background'),
      appBarTheme: AppBarTheme(
        centerTitle: true,
        backgroundColor: role('surface'),
        foregroundColor: role('text'),
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(BrandRadius.md),
          borderSide: BorderSide(color: role('border')),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(BrandRadius.md),
          borderSide: BorderSide(color: role('border')),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(BrandRadius.md),
          borderSide: BorderSide(color: role('focus'), width: 2),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(BrandRadius.md),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: role('primary'),
          minimumSize: const Size(48, 48),
          side: BorderSide(color: role('border')),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(BrandRadius.md),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: role('primary'),
          minimumSize: const Size(48, 48),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: role('surface'),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BrandRadius.xl),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: role('surface'),
        indicatorColor: role('surfaceSubtle'),
        labelTextStyle: WidgetStatePropertyAll(
          TextStyle(color: role('text'), fontSize: 12, fontWeight: FontWeight.w500),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: role('primary'),
        foregroundColor: role('onPrimary'),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BrandRadius.lg),
        ),
      ),
      cardTheme: CardThemeData(
        color: role('surface'),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BrandRadius.lg),
        ),
      ),
    );
    final text = base.textTheme;
    TextStyle? style(TextStyle? original, double size, FontWeight weight,
        {bool heading = false}) => original?.copyWith(
          fontSize: size, fontWeight: weight, height: heading ? 1.2 : 1.5,
        );
    return base.copyWith(
      textTheme: text.copyWith(
        displayLarge: style(text.displayLarge, 36, FontWeight.w700, heading: true),
        displayMedium: style(text.displayMedium, 36, FontWeight.w700, heading: true),
        displaySmall: style(text.displaySmall, 36, FontWeight.w700, heading: true),
        headlineLarge: style(text.headlineLarge, 28, FontWeight.w600, heading: true),
        headlineMedium: style(text.headlineMedium, 28, FontWeight.w600, heading: true),
        headlineSmall: style(text.headlineSmall, 28, FontWeight.w600, heading: true),
        titleLarge: style(text.titleLarge, 20, FontWeight.w600, heading: true),
        titleMedium: style(text.titleMedium, 16, FontWeight.w600),
        titleSmall: style(text.titleSmall, 14, FontWeight.w500),
        bodyLarge: style(text.bodyLarge, 16, FontWeight.w400),
        bodyMedium: style(text.bodyMedium, 16, FontWeight.w400),
        bodySmall: style(text.bodySmall, 14, FontWeight.w400),
        labelLarge: style(text.labelLarge, 14, FontWeight.w600),
        labelMedium: style(text.labelMedium, 12, FontWeight.w500),
        labelSmall: style(text.labelSmall, 12, FontWeight.w500),
      ),
    );
  }
}
