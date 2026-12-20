// Ticked bearings: stable keys, storage, grouping and missing bearings. On the simulated sessions in test/fixtures
// (simulated near NAU, Flagstaff).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uavrt_field_review/features/bearings/ticked_bearings.dart';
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

  test('ticks survive a round trip to disk', () async {
    final store = TickedBearingsStore(baseDirectory: tmp);
    final all = await BearingCatalog.load(folders);
    final t = TickedBearings();
    t.set(all[0], true);
    t.set(all[1], true);
    t.set(all[1], false);
    await store.save(t);
    final back = await store.load();
    expect(back.keys, {all[0].key.id});
    expect(back.has(all[0]), isTrue);
    // Nothing saved yet, or a damaged file: none ticked, no crash.
    expect((await TickedBearingsStore(baseDirectory: Directory('${tmp.path}/none')).load()).keys, isEmpty);
    File('${tmp.path}/ticked_bearings.json').writeAsStringSync('{not json');
    expect((await store.load()).keys, isEmpty);
  });

  test('a ticked bearing that is gone is reported missing, not dropped', () async {
    final all = await BearingCatalog.load(folders);
    final fixed = all.where((b) => b.folder.endsWith('21-35-28-615')).toList();
    final t = TickedBearings([
      fixed[1].key.id,
      'TagTracker-Session-2026-12-17-09-00-00-000|2|1797500000000',
      fixed[0].key.id,
    ]);
    final r = t.resolve(all);
    expect([for (final b in r.found) b.bearing.bearingDeg.toStringAsFixed(2)], ['0.25', '311.75'],
        reason: 'found ones in time order');
    expect(r.missing, ['TagTracker-Session-2026-12-17-09-00-00-000|2|1797500000000']);
    expect(t.keys.length, 3);
  });
}
