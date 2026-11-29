import 'dart:convert';

import 'package:curio/core/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('all six Flutter palettes match approved v1.1 source tokens', () async {
    final source = jsonDecode(await rootBundle.loadString(
      'assets/brand/design-tokens.json',
    )) as Map<String, dynamic>;
    for (final palette in BrandPalette.values) {
      for (final mode in Brightness.values) {
        final expected = source['themes'][palette.name][mode.name] as Map;
        final actual = brandColors[(palette, mode)]!;
        expect(actual.keys.toSet(), expected.keys.toSet());
        for (final key in actual.keys) {
          expect(actual[key], Color(int.parse(
            'FF${(expected[key] as String).substring(1)}', radix: 16,
          )));
        }
        final theme = AppTheme.build(palette, mode);
        expect(theme.colorScheme.primary, actual['primary']);
        expect(theme.colorScheme.onPrimary, actual['onPrimary']);
        expect(theme.scaffoldBackgroundColor, actual['background']);
        expect(theme.colorScheme.surface, actual['surface']);
        expect(theme.colorScheme.onSurface, actual['text']);
        expect(theme.colorScheme.error, actual['danger']);
      }
    }
  });

  test('all six themes use Inter typography and brand layout tokens', () async {
    for (final palette in BrandPalette.values) {
      for (final mode in Brightness.values) {
        final theme = AppTheme.build(palette, mode);
        expect(theme.textTheme.bodyMedium?.fontFamily, 'Inter');
        expect(theme.textTheme.bodyMedium?.fontSize, 16);
        expect(theme.textTheme.bodyMedium?.height, 1.5);
        expect(theme.textTheme.titleLarge?.fontWeight, FontWeight.w600);
        expect(theme.textTheme.headlineMedium?.fontSize, 28);
        expect(theme.textTheme.displayLarge?.fontSize, 36);
        expect(theme.materialTapTargetSize, MaterialTapTargetSize.padded);
      }
    }
    final license = await rootBundle.loadString('fonts/inter/OFL.txt');
    expect(license, contains('SIL OPEN FONT LICENSE'));
    for (final name in ['Inter-Regular.ttf', 'Inter-Italic.ttf']) {
      expect((await rootBundle.load('fonts/inter/$name')).lengthInBytes,
          greaterThan(0));
    }
  });

  test('original logos are packaged', () async {
    for (final mode in ['light', 'dark']) {
      final bytes = await rootBundle.load(
        'assets/brand/konvuela-logo-$mode-2240.png',
      );
      expect(bytes.lengthInBytes, greaterThan(0));
    }
  });
}
