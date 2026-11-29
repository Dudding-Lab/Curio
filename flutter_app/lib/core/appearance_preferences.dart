import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'theme.dart';

class AppearancePreferences {
  const AppearancePreferences({
    this.palette = BrandPalette.petrol,
    this.mode = ThemeMode.system,
  });

  final BrandPalette palette;
  final ThemeMode mode;

  factory AppearancePreferences.decode(String? encoded) {
    if (encoded == null) return const AppearancePreferences();
    try {
      final data = jsonDecode(encoded);
      if (data is! Map<String, dynamic>) {
        return const AppearancePreferences();
      }
      return AppearancePreferences(
        palette: BrandPalette.values.firstWhere(
          (value) => value.name == data['color_theme'],
          orElse: () => BrandPalette.petrol,
        ),
        mode: ThemeMode.values.firstWhere(
          (value) => value.name == data['appearance_mode'],
          orElse: () => ThemeMode.system,
        ),
      );
    } on FormatException {
      return const AppearancePreferences();
    }
  }

  String encode() => jsonEncode({
        'color_theme': palette.name,
        'appearance_mode': mode.name,
      });

  AppearancePreferences copyWith({
    BrandPalette? palette,
    ThemeMode? mode,
  }) => AppearancePreferences(
        palette: palette ?? this.palette,
        mode: mode ?? this.mode,
      );
}

abstract class AppearanceStorage {
  Future<String?> read(String accountId);
  Future<void> write(String accountId, String encoded);
}

class SecureAppearanceStorage implements AppearanceStorage {
  const SecureAppearanceStorage();
  static const _storage = FlutterSecureStorage();

  String _key(String accountId) => 'konvuela.appearance.v1.$accountId';

  @override
  Future<String?> read(String accountId) =>
      _storage.read(key: _key(accountId));

  @override
  Future<void> write(String accountId, String encoded) =>
      _storage.write(key: _key(accountId), value: encoded);
}

// Serializes reads and writes for the same account even across controller
// lifetimes (e.g. sign out and immediately sign in again).
class AppearanceRepository {
  AppearanceRepository(this.storage);
  final AppearanceStorage storage;
  final _tails = <String, Future<void>>{};

  Future<T> _queue<T>(String id, Future<T> Function() action) {
    final previous = _tails[id] ?? Future<void>.value();
    final result = previous.then((_) => action());
    final tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    _tails[id] = tail;
    tail.then((_) {
      if (identical(_tails[id], tail)) _tails.remove(id);
    });
    return result;
  }

  Future<AppearancePreferences> read(String id) =>
      _queue(id, () async => AppearancePreferences.decode(await storage.read(id)));

  Future<void> save(String id, AppearancePreferences preferences) =>
      _queue(id, () => storage.write(id, preferences.encode()));
}

class AppearanceState {
  const AppearanceState({
    this.preferences = const AppearancePreferences(),
    this.loading = false,
    this.saving = false,
    this.loadFailed = false,
    this.saveFailed = false,
  });
  final AppearancePreferences preferences;
  final bool loading;
  final bool saving;
  final bool loadFailed;
  final bool saveFailed;
}

class AppearanceController extends StateNotifier<AppearanceState> {
  AppearanceController(this.repository, this.accountId)
      : super(AppearanceState(loading: accountId != null)) {
    if (accountId != null) load();
  }

  final AppearanceRepository repository;
  final String? accountId;

  Future<void> load() async {
    final id = accountId;
    if (id == null || state.saving) return;
    state = const AppearanceState(loading: true);
    try {
      final preferences = await repository.read(id);
      if (mounted) state = AppearanceState(preferences: preferences);
    } catch (_) {
      if (mounted) state = const AppearanceState(loadFailed: true);
    }
  }

  Future<void> update(AppearancePreferences preferences) async {
    final id = accountId;
    if (id == null || state.loading || state.saving || state.loadFailed) return;
    // Apply immediately; do not show a failed save as persisted.
    state = AppearanceState(preferences: preferences, saving: true);
    try {
      await repository.save(id, preferences);
      if (mounted) state = AppearanceState(preferences: preferences);
    } catch (_) {
      if (mounted) {
        state = AppearanceState(preferences: preferences, saveFailed: true);
      }
    }
  }
}

final appearanceRepositoryProvider = Provider<AppearanceRepository>(
  (ref) => AppearanceRepository(const SecureAppearanceStorage()),
);

final appearanceProvider = StateNotifierProvider.autoDispose.family<
    AppearanceController, AppearanceState, String?>(
  (ref, accountId) =>
      AppearanceController(ref.watch(appearanceRepositoryProvider), accountId),
);
