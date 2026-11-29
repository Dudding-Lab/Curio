import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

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

// Stable field events are persisted before the first possible transmission.
class AppearanceEvent {
  const AppearanceEvent(this.id, {this.palette, this.mode});
  final String id;
  final BrandPalette? palette;
  final ThemeMode? mode;

  AppearancePreferences apply(AppearancePreferences base) =>
      base.copyWith(palette: palette, mode: mode);

  Map<String, dynamic> toJson() => {
    'id': id, 'color_theme': palette?.name, 'appearance_mode': mode?.name,
  };

  factory AppearanceEvent.fromJson(Map<String, dynamic> data) {
    final id = data['id'];
    final palette = data['color_theme'];
    final mode = data['appearance_mode'];
    if (id is! String ||
        !RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}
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

  Future<AppearanceRecord> _readRecord(String id) async {
    final raw = await storage.read(id);
    if (raw == null) {
      return AppearanceRecord(const AppearancePreferences(), []);
    }
    final parsed = jsonDecode(raw);
    if (parsed is! Map<String, dynamic>) {
      throw const FormatException('Invalid appearance storage');
    }
    if (parsed.containsKey('version')) return AppearanceRecord.decodeV2(parsed);
    // An existing v1 choice is an intentional local preference, not a
    // remote default. Preserve it as a single initial two-field event.
    final previous = AppearancePreferences.decode(raw);
    final migrated = AppearanceRecord(const AppearancePreferences(), [
      AppearanceEvent(const Uuid().v4(), palette: previous.palette, mode: previous.mode),
    ]);
    await storage.write(id, migrated.encode());
    return migrated;
  }

  Future<AppearanceRecord> loadRecord(String id) =>
      _queue(id, () => _readRecord(id));

  Future<AppearancePreferences> read(String id) async =>
      (await loadRecord(id)).effective;

  Future<AppearanceRecord> save(String id, AppearancePreferences preferences) =>
      _queue(id, () async {
        final record = await _readRecord(id);
        final previous = record.effective;
        final palette = preferences.palette == previous.palette ? null : preferences.palette;
        final mode = preferences.mode == previous.mode ? null : preferences.mode;
        if (palette == null && mode == null) return record;
        final next = AppearanceRecord(record.snapshot, [
          ...record.pending,
          AppearanceEvent(const Uuid().v4(), palette: palette, mode: mode),
        ]);
        await storage.write(id, next.encode());
        return next;
      });

  // One bounded RPC per pass. Same-account operations are serialized;
  // other accounts do not wait for this network request.
  Future<AppearanceRecord> synchronize(
    String id, AppearanceTransport transport, bool Function() isCurrent,
  ) => _queue(id, () async {
    void check() {
      if (!isCurrent()) throw StateError('Appearance session retired');
    }
    check();
    final record = await _readRecord(id);
    check();
    late final AppearanceRecord next;
    if (record.pending.isEmpty) {
      final response = await transport.read(id).timeout(const Duration(seconds: 8));
      check();
      next = AppearanceRecord(strictAppearance(response), []);
    } else {
      final event = record.pending.first;
      final response = await transport.apply(id, event).timeout(const Duration(seconds: 8));
      check();
      if (response is! Map || response['event_id'] != event.id ||
          response['replayed'] is! bool) {
        throw const FormatException('Invalid appearance acknowledgement');
      }
      next = AppearanceRecord(strictAppearance(response), record.pending.skip(1));
    }
    // One storage replacement commits the snapshot and remaining queue.
    // On failed write the previously persisted event is retried unchanged.
    await storage.write(id, next.encode());
    return next;
  });
}

class AppearanceState {
  const AppearanceState({
    this.preferences = const AppearancePreferences(),
    this.loading = false,
    this.saving = false,
    this.loadFailed = false,
    this.saveFailed = false,
    this.pendingCount = 0,
    this.syncing = false,
    this.syncFailed = false,
  });
  final AppearancePreferences preferences;
  final bool loading;
  final bool saving;
  final bool loadFailed;
  final bool saveFailed;
  final int pendingCount;
  final bool syncing;
  final bool syncFailed;
}

class AppearanceController extends StateNotifier<AppearanceState> {
  AppearanceController(this.repository, this.accountId,
      {this.transport, this.isCurrentAccount})
      : super(AppearanceState(loading: accountId != null)) {
    if (accountId != null) {
      unawaited(load());
      if (transport != null) {
        _timer = Timer.periodic(const Duration(seconds: 20), (_) {
          unawaited(sync());
        });
      }
    }
  }

  final AppearanceRepository repository;
  final String? accountId;
  final AppearanceTransport? transport;
  final bool Function()? isCurrentAccount;
  Timer? _timer;

  bool get _current => mounted && (isCurrentAccount?.call() ?? true);

  AppearanceState _fromRecord(AppearanceRecord record) => AppearanceState(
    preferences: record.effective, pendingCount: record.pending.length,
  );

  Future<void> load() async {
    final id = accountId;
    if (id == null || state.saving || state.syncing) return;
    state = const AppearanceState(loading: true);
    try {
      final record = await repository.loadRecord(id);
      if (_current) {
        state = _fromRecord(record);
        unawaited(sync());
      }
    } catch (_) {
      if (_current) state = const AppearanceState(loadFailed: true);
    }
  }

  Future<void> update(AppearancePreferences preferences) async {
    final id = accountId;
    if (id == null || !_current || state.loading || state.saving ||
        state.syncing || state.loadFailed) return;
    final count = state.pendingCount;
    state = AppearanceState(preferences: preferences, saving: true, pendingCount: count);
    try {
      final record = await repository.save(id, preferences);
      if (_current) {
        state = _fromRecord(record);
        unawaited(sync());
      }
    } catch (_) {
      if (_current) state = AppearanceState(preferences: preferences,
        saveFailed: true, pendingCount: count);
    }
  }

  Future<void> sync() async {
    final id = accountId;
    final remote = transport;
    if (id == null || remote == null || !_current || state.loading ||
        state.saving || state.syncing || state.loadFailed || state.saveFailed) return;
    final before = state;
    state = AppearanceState(preferences: before.preferences,
      pendingCount: before.pendingCount, syncing: true);
    try {
      final record = await repository.synchronize(id, remote, () => _current);
      if (_current) state = _fromRecord(record);
    } catch (_) {
      if (_current) state = AppearanceState(preferences: before.preferences,
        pendingCount: before.pendingCount, syncFailed: true);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

final appearanceRepositoryProvider = Provider<AppearanceRepository>(
  (ref) => AppearanceRepository(const SecureAppearanceStorage()),
);

final appearanceProvider = StateNotifierProvider.autoDispose.family<
    AppearanceController, AppearanceState, String?>(
  (ref, accountId) {
    final repository = ref.watch(appearanceRepositoryProvider);
    if (!appearanceSyncEnabled || accountId == null) {
      return AppearanceController(repository, accountId);
    }
    final client = Supabase.instance.client;
    return AppearanceController(repository, accountId,
      transport: SupabaseAppearanceTransport(client),
      isCurrentAccount: () => client.auth.currentUser?.id == accountId,
    );
  },
);
).hasMatch(id) ||
        (palette == null && mode == null) ||
        (palette != null && !BrandPalette.values.any((v) => v.name == palette)) ||
        (mode != null && !ThemeMode.values.any((v) => v.name == mode))) {
      throw const FormatException('Invalid pending appearance event');
    }
    return AppearanceEvent(id,
      palette: palette == null ? null : BrandPalette.values.byName(palette as String),
      mode: mode == null ? null : ThemeMode.values.byName(mode as String));
  }
}

class AppearanceRecord {
  AppearanceRecord(this.snapshot, Iterable<AppearanceEvent> pending)
      : pending = List.unmodifiable(pending);
  final AppearancePreferences snapshot;
  final List<AppearanceEvent> pending;

  AppearancePreferences get effective =>
      pending.fold(snapshot, (value, event) => event.apply(value));

  String encode() => jsonEncode({
    'version': 2,
    'snapshot': jsonDecode(snapshot.encode()),
    'pending': pending.map((event) => event.toJson()).toList(),
  });

  static AppearanceRecord decodeV2(Map<String, dynamic> data) {
    if (data['version'] != 2 || data['snapshot'] is! Map<String, dynamic> ||
        data['pending'] is! List) {
      throw const FormatException('Invalid appearance storage envelope');
    }
    final pending = (data['pending'] as List).map((event) =>
        AppearanceEvent.fromJson(event as Map<String, dynamic>)).toList();
    if (pending.map((event) => event.id).toSet().length != pending.length) {
      throw const FormatException('Duplicate appearance event');
    }
    return AppearanceRecord(
      strictAppearance(data['snapshot']),
      pending,
    );
  }
}

AppearancePreferences strictAppearance(dynamic data) {
  if (data is! Map ||
      !BrandPalette.values.any((v) => v.name == data['color_theme']) ||
      !ThemeMode.values.any((v) => v.name == data['appearance_mode'])) {
    throw const FormatException('Invalid authoritative appearance');
  }
  return AppearancePreferences(
    palette: BrandPalette.values.byName(data['color_theme'] as String),
    mode: ThemeMode.values.byName(data['appearance_mode'] as String),
  );
}

abstract class AppearanceTransport {
  Future<dynamic> read(String accountId);
  Future<dynamic> apply(String accountId, AppearanceEvent event);
}

class SupabaseAppearanceTransport implements AppearanceTransport {
  SupabaseAppearanceTransport(this.client);
  final SupabaseClient client;

  void _check(String id) {
    if (client.auth.currentUser?.id != id) {
      throw StateError('Appearance account changed');
    }
  }

  @override
  Future<dynamic> read(String accountId) async {
    _check(accountId);
    return client.rpc('kv_read_appearance',
      params: {'p_expected_user_id': accountId});
  }

  @override
  Future<dynamic> apply(String accountId, AppearanceEvent event) async {
    _check(accountId);
    return client.rpc('kv_apply_appearance', params: {
      'p_expected_user_id': accountId,
      'p_event_id': event.id,
      'p_color_theme': event.palette?.name,
      'p_appearance_mode': event.mode?.name,
    });
  }
}

const appearanceSyncEnabled = bool.fromEnvironment(
  'KONVUELA_APPEARANCE_SYNC_ENABLED', defaultValue: false,
);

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
