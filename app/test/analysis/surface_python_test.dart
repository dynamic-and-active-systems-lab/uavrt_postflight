// The signal map against the Python reference. Each case in
// test/fixtures/surface/ is a made-up log near NAU and what the frozen
// Python (fieldreview.review) found on it, written by
// tool/export_surface_fixtures.py.
//
// Tolerances: the selection must be the same pulses exactly; the grid must
// have the same shape, origin and spacing to 1e-9 m and NaN in exactly the
// same cells; every finite cell within 1e-9 dB (the two compute the same
// planes in a different order); the peaks the same cells, values within
// 1e-9 dB, positions within 1e-9 degrees; the bearing within 1e-6 degrees
// (a sum over thousands of cells); the floors' cell counts exactly.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uavrt_field_review/features/analysis/surface.dart';
import 'package:uavrt_field_review/features/logs/pulse_log_reader.dart';

const _dir = 'test/fixtures/surface';

double _n(Object? v) => v == null ? double.nan : (v as num).toDouble();

PulseSelection selectionFrom(Map<String, Object?> e) {
  (double, double)? range(Object? v) {
    if (v == null) return null;
    final l = (v as List).cast<num>();
    return (l[0].toDouble(), l[1].toDouble());
  }

  return PulseSelection(
    tagId: _n(e['tag_id']),
    confirmedOnly: e['confirmed_only']! as bool,
    timeRange: range(e['time_range_s']),
    altRange: range(e['alt_range']),
  );
}

void main() {
  final cases = Directory(_dir)
      .listSync()
      .map((f) => f.path)
      .where((p) => p.endsWith('.expected.json'))
      .toList()
    ..sort();

  test('there are cases', () => expect(cases.length, 11));

  for (final path in cases) {
    final name = path.split('/').last.replaceAll('.expected.json', '');
    test('matches Python on $name', () {
      final e = jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
      final read = PulseLogReader.readBytes(
          File('$_dir/${e['log']}').readAsBytesSync());
      final review = e['review']! as Map<String, Object?>;
      final smooth = (review['smooth'] as num?)?.toInt() ?? defaultSmooth;
      final gridRes = (review['grid_res'] as num?)?.toDouble();
      final map = buildSignalMap(read.pythonRecords, selectionFrom(e),
          smooth: smooth, gridRes: gridRes);

      expect(map.selected, (e['selected']! as List).cast<int>());
      final home = (e['home']! as List).cast<num>();
      expect(map.frame.homeLat, home[0]);
      expect(map.frame.homeLon, home[1]);

      final eg = e['grid']! as Map<String, Object?>;
      final g = map.grid!;
      expect(g.nx, eg['nx']);
      expect(g.ny, eg['ny']);
      expect(g.res, closeTo(_n(eg['res_m']), 1e-9));
      if (gridRes == null) expect(map.rule.rule, eg['rule']);
      expect(map.rule.res, closeTo(_n(eg['rule_m']), 1e-9));
      expect(map.rule.stepM, closeTo(_n(eg['step_m']), 1e-9));
      expect(g.xs.first, closeTo(_n(eg['x0']), 1e-9));
      expect(g.ys.first, closeTo(_n(eg['y0']), 1e-9));
      final want = (eg['values']! as List);
      var worst = 0.0, nanMismatch = 0;
      for (var i = 0; i < want.length; i++) {
        final w = _n(want[i]), got = g.values[i];
        if (w.isNaN != got.isNaN) {
          nanMismatch++;
          continue;
        }
        if (!w.isNaN) {
          final d = (w - got).abs();
          if (d > worst) worst = d;
        }
      }
      expect(nanMismatch, 0, reason: 'cells NaN in one and not the other');
      expect(worst, lessThan(1e-9), reason: 'largest cell difference $worst dB');

      final eb = e['bearing']! as Map<String, Object?>;
      expect(map.bearing.deg, closeTo(_n(eb['deg']), 1e-6));
      expect(map.bearing.confidence, closeTo(_n(eb['confidence']), 1e-9));
      expect(map.anchor!.$1, closeTo(_n(eb['anchor_lat']), 1e-9));
      expect(map.anchor!.$2, closeTo(_n(eb['anchor_lon']), 1e-9));

      final ep = (e['peaks']! as List).cast<Map<String, Object?>>();
      expect(map.peaks.length, ep.length);
      for (var k = 0; k < ep.length; k++) {
        final p = map.peaks[k], w = ep[k];
        expect((p.row, p.col), (w['row'], w['col']), reason: 'peak $k cell');
        expect(p.value, closeTo(_n(w['value']), 1e-9));
        expect(p.prominence, closeTo(_n(w['prominence']), 1e-9));
        expect(p.lat, closeTo(_n(w['lat']), 1e-9));
        expect(p.lon, closeTo(_n(w['lon']), 1e-9));
        expect(p.edgeCells, w['edge_cells']);
        expect(p.onEdge, w['on_edge']);
        expect(p.belowDb, closeTo(_n(w['below_db']), 1e-9));
        expect(p.distanceM, closeTo(_n(w['distance_m']), 1e-9));
        if (k > 0) expect(p.bearingDeg, closeTo(_n(w['bearing_deg']), 1e-9));
      }
      final q = e['quality']! as Map<String, Object?>;
      expect(map.medianDb, closeTo(_n(q['median_snr_db']), 1e-9));
      expect(map.weak, q['weak']);

      // The other properties' surfaces (pulseplotter.py's Property menu).
      final props = e['properties']! as Map<String, Object?>;
      for (final (key, p) in [
        ('score', PulseProperty.score),
        ('time', PulseProperty.time),
        ('altitude', PulseProperty.altitude),
      ]) {
        final want = props[key] as Map<String, Object?>?;
        final got = buildSignalMap(read.pythonRecords, selectionFrom(e),
                property: p, smooth: smooth, gridRes: gridRes)
            .propertyGrid;
        expect(got == null, want == null, reason: '$key surface');
        if (want == null) continue;
        expect((got!.nx, got.ny), (want['nx'], want['ny']), reason: key);
        final wv = want['values']! as List;
        var worstP = 0.0;
        for (var i = 0; i < wv.length; i++) {
          final w = _n(wv[i]), gv = got.values[i];
          expect(w.isNaN, gv.isNaN, reason: '$key cell $i');
          if (!w.isNaN && (w - gv).abs() > worstP) worstP = (w - gv).abs();
        }
        expect(worstP, lessThan(1e-9 * (key == 'time' ? 1000 : 1)),
            reason: '$key: largest difference $worstP');
      }

      final floors = e['floors']! as Map<String, Object?>;
      for (final db in floors.keys) {
        final f = floors[db]! as Map<String, Object?>;
        final got = signalFloor(g, double.parse(db));
        expect(got.cellsAbove, f['cells_above'], reason: 'floor $db dB');
        expect(got.levelDb, closeTo(_n(f['level_db']), 1e-9));
      }
    });
  }

  test('the floor never moves the strongest signal, the bearing or the '
      'surface, 3 to 30 dB', () {
    // fieldreview's test_floor_does_not_move_the_answer, on the made-up
    // one-lobe flight: the floor is a mask for drawing only.
    final read = PulseLogReader.readBytes(
        File('$_dir/one_lobe.csv').readAsBytesSync());
    final sel = const PulseSelection(tagId: 42);
    final base = buildSignalMap(read.pythonRecords, sel);
    final coverages = <double>[];
    for (final db in [3.0, 6.0, 10.0, 20.0, 30.0]) {
      final m = buildSignalMap(read.pythonRecords, sel);
      final f = signalFloor(m.grid!, db);
      coverages.add(f.coverage);
      expect((m.strongest!.lat, m.strongest!.lon, m.strongest!.value),
          (base.strongest!.lat, base.strongest!.lon, base.strongest!.value));
      expect((m.bearing.deg, m.bearing.confidence),
          (base.bearing.deg, base.bearing.confidence));
      expect(m.grid!.values, base.grid!.values);
      // The strongest signal is never below the floor.
      expect(m.strongest!.value >= f.levelDb, isTrue);
    }
    for (var i = 1; i < coverages.length; i++) {
      expect(coverages[i], greaterThanOrEqualTo(coverages[i - 1]));
    }
    expect(coverages.last, greaterThan(coverages.first));
  });

  test('the signal-strength range selects as the Python plotter does', () {
    // pulseplotter.py's SNR Range, (snr >= lo) & (snr <= hi), with the
    // field review's tag and confirmed filters; the bounds land exactly on
    // pulses' values.
    final e = jsonDecode(File('$_dir/one_lobe.snr_range.json').readAsStringSync())
        as Map<String, Object?>;
    final read = PulseLogReader.readBytes(File('$_dir/one_lobe.csv').readAsBytesSync());
    for (final c in (e['cases']! as List).cast<Map<String, Object?>>()) {
      final r = (c['snr_range']! as List).cast<num>();
      final sel = PulseSelection(tagId: 42, snrRange: (r[0].toDouble(), r[1].toDouble()));
      expect(selectPulses(read.pythonRecords, sel), (c['selected']! as List).cast<int>(),
          reason: 'range $r');
    }
  });
}
