import 'package:flutter/material.dart';

enum BrandPalette { petrol, blue, violet }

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
      colorScheme: scheme,
      scaffoldBackgroundColor: role('background'),
      appBarTheme: AppBarTheme(
        centerTitle: true,
        backgroundColor: role('surface'),
        foregroundColor: role('text'),
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: role('border')),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: role('border')),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: role('focus'), width: 2),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      cardTheme: CardThemeData(
        color: role('surface'),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
      ),
    );
    // Inter is approved but not bundled by the source kit. Use the platform
    // system font until an approved licensed font file is supplied.
    return base.copyWith(
      textTheme: base.textTheme.copyWith(
        bodyLarge: base.textTheme.bodyLarge?.copyWith(fontSize: 16, height: 1.5),
        bodyMedium: base.textTheme.bodyMedium?.copyWith(fontSize: 16, height: 1.5),
        bodySmall: base.textTheme.bodySmall?.copyWith(fontSize: 12, height: 1.5),
        titleLarge: base.textTheme.titleLarge?.copyWith(fontSize: 20, height: 1.2),
        headlineMedium: base.textTheme.headlineMedium?.copyWith(fontSize: 28, height: 1.2),
        displaySmall: base.textTheme.displaySmall?.copyWith(fontSize: 36, height: 1.2),
      ),
    );
  }
}
