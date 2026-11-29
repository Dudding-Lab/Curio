import 'dart:async';
import 'package:curio/core/appearance_preferences.dart';
import 'package:curio/core/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class MemoryStorage implements AppearanceStorage {
  final values = <String, String>{};
  Completer<void>? writeGate;
  bool failWrite = false;

  @override
  Future<String?> read(String id) async => values[id];

  @override
  Future<void> write(String id, String encoded) async {
    await writeGate?.future;
    if (failWrite) throw StateError('write failed');
    values[id] = encoded;
  }
}

void main() {
  test('invalid fields independently normalize to default', () {
    final prefs = AppearancePreferences.decode(
      '{"color_theme":"unknown","appearance_mode":"dark"}',
    );
    expect(prefs.palette, BrandPalette.petrol);
    expect(prefs.mode, ThemeMode.dark);
    expect(AppearancePreferences.decode('bad json').mode, ThemeMode.system);
  });

  test('account-scoped storage and signed-out default', () async {
    final repository = AppearanceRepository(MemoryStorage());
    await repository.save('a', const AppearancePreferences(
      palette: BrandPalette.violet, mode: ThemeMode.dark,
    ));
    expect((await repository.read('a')).palette, BrandPalette.violet);
    expect((await repository.read('b')).palette, BrandPalette.petrol);
    final container = ProviderContainer(overrides: [
      appearanceRepositoryProvider.overrideWithValue(repository),
    ]);
    addTearDown(container.dispose);
    final subscription = container.listen(appearanceProvider(null), (_, __) {});
    addTearDown(subscription.close);
    await container.read(appearanceProvider(null).notifier).update(
      const AppearancePreferences(palette: BrandPalette.blue),
    );
    expect(container.read(appearanceProvider(null)).preferences.palette,
        BrandPalette.petrol);
  });

  test('pending old account write cannot change another account', () async {
    final storage = MemoryStorage();
    final repository = AppearanceRepository(storage);
    storage.writeGate = Completer<void>();
    final pending = repository.save('a', const AppearancePreferences(
      palette: BrandPalette.blue,
    ));
    expect((await repository.read('b')).palette, BrandPalette.petrol);
    final readAgain = repository.read('a');
    storage.writeGate!.complete();
    await pending;
    expect((await readAgain).palette, BrandPalette.blue);
  });

  test('optimistic change, save error and explicit retry', () async {
    final storage = MemoryStorage();
    final repository = AppearanceRepository(storage);
    final container = ProviderContainer(overrides: [
      appearanceRepositoryProvider.overrideWithValue(repository),
    ]);
    addTearDown(container.dispose);
    final subscription = container.listen(appearanceProvider('a'), (_, __) {});
    addTearDown(subscription.close);
    final controller = container.read(appearanceProvider('a').notifier);
    await Future<void>.delayed(Duration.zero);
    storage.failWrite = true;
    final saving = controller.update(const AppearancePreferences(
      palette: BrandPalette.violet, mode: ThemeMode.dark,
    ));
    expect(container.read(appearanceProvider('a')).preferences.palette, BrandPalette.violet);
    expect(container.read(appearanceProvider('a')).saving, true);
    await saving;
    expect(container.read(appearanceProvider('a')).saveFailed, true);
    storage.failWrite = false;
    await controller.update(container.read(appearanceProvider('a')).preferences);
    expect(container.read(appearanceProvider('a')).saveFailed, false);
    expect((await repository.read('a')).mode, ThemeMode.dark);
    await controller.update(const AppearancePreferences());
    expect((await repository.read('a')).mode, ThemeMode.system);
  });
}
