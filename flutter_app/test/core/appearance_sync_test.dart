import 'package:curio/core/appearance_preferences.dart';
import 'package:curio/core/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class Storage implements AppearanceStorage {
  final values = <String, String>{};
  bool failWrite = false;
  @override
  Future<String?> read(String accountId) async => values[accountId];
  @override
  Future<void> write(String accountId, String encoded) async {
    if (failWrite) throw StateError('disk error');
    values[accountId] = encoded;
  }
}

class Remote implements AppearanceTransport {
  final applied = <String>[];
  AppearancePreferences value = const AppearancePreferences();
  bool loseReply = false;
  bool badAck = false;

  @override
  Future<dynamic> read(String id) async => {
    'color_theme': value.palette.name, 'appearance_mode': value.mode.name,
  };

  @override
  Future<dynamic> apply(String id, AppearanceEvent event) async {
    final replay = applied.contains(event.id);
    if (!replay) {
      value = event.apply(value);
      applied.add(event.id);
    }
    if (loseReply) throw StateError('lost reply');
    return {
      ...await read(id) as Map<String, dynamic>,
      'event_id': badAck ? 'wrong' : event.id, 'replayed': replay,
    };
  }
}

void main() {
  test('field events persist across repository restart and lost reply', () async {
    final storage = Storage();
    var repo = AppearanceRepository(storage);
    await repo.save('a', const AppearancePreferences(palette: BrandPalette.blue));
    await repo.save('a', const AppearancePreferences(
      palette: BrandPalette.blue, mode: ThemeMode.dark,
    ));
    final first = await repo.loadRecord('a');
    expect(first.pending.length, 2);
    expect(first.pending.first.mode, isNull);
    expect(first.pending.last.palette, isNull);
    final remote = Remote()..loseReply = true;
    await expectLater(repo.synchronize('a', remote, () => true), throwsStateError);
    repo = AppearanceRepository(storage);
    expect((await repo.loadRecord('a')).pending.first.id, first.pending.first.id);
    remote.loseReply = false;
    remote.value = const AppearancePreferences(palette: BrandPalette.violet);
    final replay = await repo.synchronize('a', remote, () => true);
    expect(replay.effective.palette, BrandPalette.violet);
    expect(replay.effective.mode, ThemeMode.dark);
    final done = await repo.synchronize('a', remote, () => true);
    expect(done.pending, isEmpty);
    expect(remote.applied.length, 2);
    expect(done.effective.palette, BrandPalette.violet);
    expect((await repo.read('b')).palette, BrandPalette.petrol);
  });

  test('wrong acknowledgement and local write failure preserve event', () async {
    final storage = Storage();
    final repo = AppearanceRepository(storage);
    final record = await repo.save('a', const AppearancePreferences(mode: ThemeMode.dark));
    final remote = Remote()..badAck = true;
    await expectLater(repo.synchronize('a', remote, () => true), throwsFormatException);
    expect((await repo.loadRecord('a')).pending.first.id, record.pending.first.id);
    remote.badAck = false;
    storage.failWrite = true;
    await expectLater(repo.synchronize('a', remote, () => true), throwsStateError);
    storage.failWrite = false;
    expect((await repo.loadRecord('a')).pending.first.id, record.pending.first.id);
    final done = await repo.synchronize('a', remote, () => true);
    expect(done.pending, isEmpty);
    expect(remote.applied.length, 1);
  });

  test('retired account cannot acknowledge; legacy choices migrate once', () async {
    final storage = Storage();
    storage.values['a'] = const AppearancePreferences(
      palette: BrandPalette.violet, mode: ThemeMode.light,
    ).encode();
    final repo = AppearanceRepository(storage);
    final record = await repo.loadRecord('a');
    final id = record.pending.single.id;
    expect((await repo.loadRecord('a')).pending.single.id, id);
    final remote = Remote();
    await expectLater(repo.synchronize('a', remote, () => false), throwsStateError);
    expect(remote.applied, isEmpty);
    expect((await repo.loadRecord('a')).pending.single.id, id);
  });
}
