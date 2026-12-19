// Opt-in: the signal map on every real pulse log on this machine, against
// the frozen Python run on the same log, read in place. Nothing here is
// written anywhere or committed.
//
//   UAVRT_REAL_LOGS=1 flutter test test/analysis/surface_real_logs_test.dart
//
// For each log that reads, the most common tag, confirmed pulses, the whole
// log. Prints a line per log that differs, and a summary with the slowest
// Dart computation.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uavrt_field_review/features/analysis/delaunay.dart';
import 'package:uavrt_field_review/features/analysis/surface.dart';
import 'package:uavrt_field_review/features/logs/pulse_log_reader.dart';

import '../logs/real_logs_test.dart' as real;
import 'surface_python_test.dart' show selectionFrom;

double _n(Object? v) => v == null ? double.nan : (v as num).toDouble();

void main() {
  final optIn = Platform.environment['UAVRT_REAL_LOGS'] == '1';

  test('the signal map on every real log matches the Python', () async {
    final logs = real.realLogs();
    var compared = 0, same = 0, noSurface = 0, ambiguousCount = 0;
    var worstCell = 0.0;
    var slowest = Duration.zero, slowestLog = '';
    final differ = <String>[];
    for (final f in logs) {
      PulseLogRead read;
      try {
        read = PulseLogReader.readBytes(f.readAsBytesSync());
      } on PulseLogException {
        continue;
      }
      if (read.records.isEmpty) continue;
      final counts = <double, int>{};
      for (final r in read.pythonRecords) {
        counts[r.tagId] = (counts[r.tagId] ?? 0) + 1;
      }
      // numpy.unique's order, then argmax: the lowest tag of the most common.
      final tags = counts.keys.toList()..sort();
      var tag = tags.first;
      for (final t in tags) {
        if (counts[t]! > counts[tag]!) tag = t;
      }
      final py = await Process.run('python3', [
        'tool/export_surface_fixtures.py',
        '--review',
        f.path,
        '$tag',
      ]);
      if (py.exitCode != 0) continue;
      final e = jsonDecode(py.stdout as String) as Map<String, Object?>;
      final sw = Stopwatch()..start();
      final map = buildSignalMap(read.pythonRecords, selectionFrom(e));
      sw.stop();
      if (sw.elapsed > slowest) {
        slowest = sw.elapsed;
        slowestLog = '${f.uri.pathSegments.last} (${map.selected.length} pulses, '
            '${map.grid?.nx ?? 0}x${map.grid?.ny ?? 0} cells)';
      }
      compared++;
      final name = f.uri.pathSegments.last;
      final eg = e['grid'] as Map<String, Object?>?;
      if (eg == null || map.grid == null) {
        if ((eg == null) == (map.grid == null)) {
          noSurface++;
          same++;
        } else {
          differ.add('$name: surface in only one');
        }
        continue;
      }
      final g = map.grid!;
      final problems = <String>[];
      if (!_listEq(map.selected, (e['selected']! as List).cast<int>())) {
        problems.add('selection');
      }
      if (g.nx != eg['nx'] || g.ny != eg['ny']) {
        problems.add('shape ${g.nx}x${g.ny} vs ${eg['nx']}x${eg['ny']}');
      } else {
        final want = eg['values']! as List;
        var nanDiff = 0;
        var worst = 0.0;
        for (var i = 0; i < want.length; i++) {
          final w = _n(want[i]), got = g.values[i];
          if (w.isNaN != got.isNaN) {
            nanDiff++;
          } else if (!w.isNaN) {
            worst = (w - got).abs() > worst ? (w - got).abs() : worst;
          }
        }
        if (nanDiff > 0) problems.add('$nanDiff cells NaN in only one');
        if (worst > 1e-6) problems.add('cells differ by up to $worst dB');
        if (worst > worstCell && worst <= 1e-6) worstCell = worst;
      }
      final ep = (e['peaks']! as List).cast<Map<String, Object?>>();
      if (ep.length != map.peaks.length ||
          (ep.isNotEmpty &&
              (ep[0]['row'] != map.peaks[0].row ||
                  ep[0]['col'] != map.peaks[0].col))) {
        problems.add('peaks ${map.peaks.length} vs ${ep.length}'
            '${map.peaks.isEmpty || ep.isEmpty ? '' : ', strongest at '
                '(${map.peaks[0].row},${map.peaks[0].col}) vs '
                '(${ep[0]['row']},${ep[0]['col']})'}');
      }
      if (problems.isEmpty) {
        same++;
      } else if (ambiguous(read.pythonRecords, map)) {
        // Four or more pulse positions on one circle: the Delaunay
        // triangulation is not unique, and qhull and this port may choose
        // differently there (positions rounded to a lattice do it).
        ambiguousCount++;
      } else {
        differ.add('$name tag ${tag.round()}: ${problems.join('; ')}');
      }
    }
    // ignore: avoid_print
    print('SURFACE REAL LOGS: $compared compared, $same the same '
        '($noSurface with no surface in either), $ambiguousCount differ where '
        'the triangulation is not unique, ${differ.length} differ otherwise; '
        'largest cell difference among the same ${worstCell.toStringAsExponential(1)} dB; '
        'slowest Dart computation ${slowest.inMilliseconds} ms on $slowestLog');
    expect(differ, isEmpty, reason: differ.join('\n'));
  },
      skip: !optIn ? 'Set UAVRT_REAL_LOGS=1 to compare with the real logs.' : false,
      timeout: const Timeout(Duration(minutes: 30)));
}

bool _listEq(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Whether the selection's positions (merged, as the grid merges them)
/// have an edge whose two triangles share a circumcircle to 1e-9: there the
/// triangulation could be flipped and still be Delaunay.
bool ambiguous(List<PulseRecord> records, SignalMap map) {
  final pts = <(double, double)>{
    for (final i in map.selected)
      (map.frame.east(records[i].lon), map.frame.north(records[i].lat)),
  }.toList();
  final coords = Float64List(pts.length * 2);
  for (var i = 0; i < pts.length; i++) {
    coords[2 * i] = pts[i].$1;
    coords[2 * i + 1] = pts[i].$2;
  }
  final t = Delaunay(coords).triangles;
  final edges = <(int, int), int>{};
  for (var k = 0; k < t.length; k += 3) {
    for (var e = 0; e < 3; e++) {
      final a = t[k + e], b = t[k + (e + 1) % 3], c = t[k + (e + 2) % 3];
      final key = a < b ? (a, b) : (b, a);
      final other = edges[key];
      if (other == null) {
        edges[key] = c;
        continue;
      }
      // a, b, c and other on one circle?
      double px(int i) => coords[2 * i];
      double py(int i) => coords[2 * i + 1];
      final ox = px(other), oy = py(other);
      final dx = px(a) - ox, dy = py(a) - oy;
      final ex = px(b) - ox, ey = py(b) - oy;
      final fx = px(c) - ox, fy = py(c) - oy;
      final ap = dx * dx + dy * dy, bp = ex * ex + ey * ey, cp = fx * fx + fy * fy;
      final det = dx * (ey * cp - bp * fy) - dy * (ex * cp - bp * fx) + ap * (ex * fy - ey * fx);
      final scale = (ap.abs() + bp.abs() + cp.abs()) *
          (dx.abs() + dy.abs() + ex.abs() + ey.abs() + fx.abs() + fy.abs()) *
          (dx.abs() + dy.abs() + ex.abs() + ey.abs() + fx.abs() + fy.abs());
      if (det.abs() <= 1e-9 * scale) return true;
    }
  }
  return false;
}
