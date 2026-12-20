// Bearing sets: stable keys, storage, grouping, missing bearings and which
// new bearings to ask about. On the simulated sessions in test/fixtures
// (simulated near NAU, Flagstaff).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uavrt_field_review/features/bearings/bearing_sets.dart';
import 'package:uavrt_field_review/features/logs/flight_folder.dart';

void main() {
  late Directory tmp;
  late List<FlightFolder> folders;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('uavrt_sets_');
    // Two copied sessions: the parallel one and the fixed-transmitter one.
    folders = [];
    for (final (src, name) in [
      ('sim_session', 'TagTracker-Session-2026-12-18-20-49-31-251'),
      ('sim_session_fixed_tx', 'TagTracker-Session-2026-12-18-21-35-28-615'),
    ]) {
      final d = Directory('${tmp.path}/$name')..createSync();
      for (final f in Directory('test/fixtures/$src').listSync().whereType<File>()) {
        if (f.path.endsWith('.expected.json')) continue;
        f.copySync('${d.path}/${f.uri.pathSegments.last}');
      }
      folders.add(FlightFolder(d));
    }
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('keys are stable and read back', () {
    const k = BearingKey('TagTracker-Session-2026-12-18-21-35-28-615', 2, 1797655613159);
    expect(k.id, 'TagTracker-Session-2026-12-18-21-35-28-615|2|1797655613159');
    expect(BearingKey.parse(k.id), k);
    expect(BearingKey.parse('a|b|c'), isNull);
    // A folder name with a bar in it still parses (the last two fields).
    expect(BearingKey.parse('odd|name|7|5'), const BearingKey('odd|name', 7, 5));
  });

  test('the catalog finds every bearing, by session, with its rotation file', () async {
    final all = await BearingCatalog.load(folders);
    expect(all.length, 4);
    final groups = BearingCatalog.byFolder(all);
    expect(groups.keys, [
      'TagTracker-Session-2026-12-18-21-35-28-615',
      'TagTracker-Session-2026-12-18-20-49-31-251',
    ]);
    final fixed = groups['TagTracker-Session-2026-12-18-21-35-28-615']!;
    expect([for (final b in fixed) b.bearing.bearingDeg.toStringAsFixed(2)], ['0.25', '311.75']);
    expect([for (final b in fixed) b.rotationFile], ['Rotation-1.csv', 'Rotation-2.csv']);
    // Read twice: the same keys (stable across refreshes).
    final again = await BearingCatalog.load(folders);
    expect([for (final b in again) b.key.id], [for (final b in all) b.key.id]);
  });

  test('sets survive a round trip to disk', () async {
    final store = BearingSetStore(baseDirectory: tmp);
    final s = BearingSetState();
    s.sets.add(BearingSet(id: s.newId(), name: 'Tag 2, Dec 18', tag: 2, keys: ['a|2|1', 'b|2|2']));
    s.activeId = s.sets.single.id;
    s.seen.add('c|2|3');
    await store.save(s);
    final back = await store.load();
    expect(back.active!.name, 'Tag 2, Dec 18');
    expect(back.active!.keys, ['a|2|1', 'b|2|2']);
    expect(back.active!.sessions, 2);
    expect(back.seen, {'c|2|3'});
    expect(back.newId(), 'set-2');
    // Nothing saved yet, or a damaged file: an empty state, no crash.
    expect((await BearingSetStore(baseDirectory: Directory('${tmp.path}/none')).load()).sets, isEmpty);
    File('${tmp.path}/bearing_sets.json').writeAsStringSync('{not json');
    expect((await store.load()).sets, isEmpty);
  });

  test('a bearing the set names that is gone is reported missing, not dropped', () async {
    final all = await BearingCatalog.load(folders);
    final fixed = all.where((b) => b.folder.endsWith('21-35-28-615')).toList();
    final set = BearingSet(id: 'set-1', name: 'Fixed', tag: 2, keys: [
      fixed[0].key.id,
      'TagTracker-Session-2026-12-17-09-00-00-000|2|1797500000000',
      fixed[1].key.id,
    ]);
    final r = set.resolve(all);
    expect(r.found.length, 2);
    expect(r.missing, ['TagTracker-Session-2026-12-17-09-00-00-000|2|1797500000000']);
    expect(set.keys.length, 3);
  });

  test('asks about each new bearing of the active set\'s tag once', () async {
    final all = await BearingCatalog.load(folders);
    final s = BearingSetState();
    expect(s.unasked(all), isEmpty, reason: 'no active set, no prompt');
    final first = all.firstWhere((b) => b.folder.endsWith('21-35-28-615'));
    s.sets.add(BearingSet(id: 'set-1', name: 'Fixed', tag: 2, keys: [first.key.id]));
    s.activeId = 'set-1';
    expect(s.unasked(all).length, 3);
    s.seen.addAll([for (final b in s.unasked(all)) b.key.id]);
    expect(s.unasked(all), isEmpty);
    // Another tag's set asks about nothing here.
    s.sets.add(BearingSet(id: 'set-2', name: 'Tag 9', tag: 9, keys: []));
    s.activeId = 'set-2';
    expect(s.unasked(all), isEmpty);
  });
}
