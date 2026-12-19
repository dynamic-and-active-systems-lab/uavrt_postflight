// Contour lines of the signal map: ports of python/analysis.py
// contour_levels (matplotlib's MaxNLocator level choice) and
// contour_polylines (contourpy's serial algorithm with corner_mask, by
// marching squares). The lines go to the Google Earth export.
//
// Where a cell's four corners sit on a saddle, which pair of crossings
// joins up is a choice; it changes how the pieces connect, never where the
// line crosses a cell edge. The tests check the crossing points against the
// Python's.
import 'dart:math' as math;

// ---------------------------------------------------------------------------
// Levels: matplotlib.ticker.MaxNLocator(n + 1, min_n_ticks=1).tick_values
// ---------------------------------------------------------------------------

/// Python's float divmod (floor division and the matching remainder).
(double, double) _pyDivmod(double x, double y) {
  var mod = x.remainder(y); // fmod
  var div = (x - mod) / y;
  if (mod != 0) {
    if ((y < 0) != (mod < 0)) {
      mod += y;
      div -= 1.0;
    }
  } else {
    mod = y.isNegative ? -0.0 : 0.0;
  }
  double floordiv;
  if (div != 0) {
    floordiv = div.floorToDouble();
    if (div - floordiv > 0.5) floordiv += 1.0;
  } else {
    floordiv = (x / y).isNegative ? -0.0 : 0.0;
  }
  return (floordiv, mod);
}

double _log10(double x) => math.log(x) / math.ln10;

// MaxNLocator's default steps, extended (its _staircase).
const _extendedSteps = [
  0.1, 0.15, 0.2, 0.25, 0.3, 0.4, 0.5, 0.6, 0.8,
  1.0, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0, 6.0, 8.0, 10.0, 15.0,
];

List<double> _maxNLocatorTicks(double vmin, double vmax, int nbins) {
  // scale_range
  final dv = (vmax - vmin).abs();
  final meanv = (vmax + vmin) / 2;
  final double offset;
  if (meanv.abs() / dv < 100) {
    offset = 0;
  } else {
    final p = math.pow(10, _pyDivmod(_log10(meanv.abs()), 1).$1).toDouble();
    offset = meanv < 0 ? -p : p;
  }
  final scale = math.pow(10, _pyDivmod(_log10(dv / nbins), 1).$1).toDouble();
  final lo = vmin - offset, hi = vmax - offset;
  final steps = [for (final s in _extendedSteps) s * scale];
  final rawStep = (hi - lo) / nbins;
  var istep = steps.indexWhere((s) => s >= rawStep);
  if (istep < 0) istep = steps.length - 1;

  bool closeTo(double ms, double edge, double step) {
    double tol;
    if (offset.abs() > 0) {
      final digits = _log10(offset.abs() / step);
      tol = math.max(1e-10, math.pow(10, digits - 12).toDouble());
      tol = math.min(0.4999, tol);
    } else {
      tol = 1e-10;
    }
    return (ms - edge).abs() < tol;
  }

  var ticks = <double>[];
  for (var k = istep; k >= 0; k--) {
    final step = steps[k];
    final bestVmin = _pyDivmod(lo, step).$1 * step;
    final le = _pyDivmod(lo - bestVmin, step);
    final low = closeTo(le.$2 / step, 1, step) ? le.$1 + 1 : le.$1;
    final ge = _pyDivmod(hi - bestVmin, step);
    final high = closeTo(ge.$2 / step, 0, step) ? ge.$1 : ge.$1 + 1;
    // numpy.arange(low, high + 1) * step + best_vmin
    final n = math.max(0, (high + 1 - low).ceil());
    ticks = [for (var i = 0; i < n; i++) (low + i) * step + bestVmin];
    final nticks = ticks.where((t) => t <= hi && t >= lo).length;
    if (nticks >= 1) break;
  }
  return [for (final t in ticks) t + offset];
}

/// analysis.contour_levels: [n] evenly spaced 'nice' levels strictly
/// inside the range of the finite [values].
List<double> contourLevels(Iterable<double> values, int n) {
  var lo = double.infinity, hi = -double.infinity;
  for (final v in values) {
    if (v.isFinite) {
      lo = math.min(lo, v);
      hi = math.max(hi, v);
    }
  }
  if (!lo.isFinite || n <= 0 || hi <= lo) return const [];
  return [
    for (final t in _maxNLocatorTicks(lo, hi, n + 1))
      if (t > lo && t < hi) t,
  ];
}

// ---------------------------------------------------------------------------
// Lines: marching squares, corner mask
// ---------------------------------------------------------------------------

/// Contour lines at each of [levels] of the grid [z] (row-major, [ys] rows
/// by [xs] columns, NaN where there is no data), as polylines of (x, y).
/// A cell with one corner missing is contoured over the triangle of the
/// other three (contourpy's corner_mask); with more missing, not at all.
List<(double, List<List<(double, double)>>)> contourPolylines(
    List<double> xs, List<double> ys, List<double> z, List<double> levels) {
  final nx = xs.length, ny = ys.length;
  final out = <(double, List<List<(double, double)>>)>[];
  final sorted = [...levels]..sort();
  for (final level in sorted) {
    // A crossing point is keyed by the grid edge it lies on, so the two
    // cells that share an edge share the point.
    final points = <String, (double, double)>{};
    final segments = <(String, String)>[];

    String key(int r0, int c0, int r1, int c1) => r0 < r1 || (r0 == r1 && c0 < c1)
        ? '$r0,$c0-$r1,$c1'
        : '$r1,$c1-$r0,$c0';

    // The crossing on the edge from corner a to corner b, or null.
    String? cross(int ra, int ca, int rb, int cb) {
      final za = z[ra * nx + ca], zb = z[rb * nx + cb];
      final aAbove = za > level, bAbove = zb > level;
      if (aAbove == bAbove) return null;
      final k = key(ra, ca, rb, cb);
      points.putIfAbsent(k, () {
        final t = (level - za) / (zb - za);
        return (
          xs[ca] + t * (xs[cb] - xs[ca]),
          ys[ra] + t * (ys[rb] - ys[ra]),
        );
      });
      return k;
    }

    for (var r = 0; r < ny - 1; r++) {
      for (var c = 0; c < nx - 1; c++) {
        // Corners counter-clockwise: (r,c) (r,c+1) (r+1,c+1) (r+1,c).
        final corners = [(r, c), (r, c + 1), (r + 1, c + 1), (r + 1, c)];
        final ok = [for (final p in corners) z[p.$1 * nx + p.$2].isFinite];
        final missing = ok.where((o) => !o).length;
        if (missing >= 2) continue;
        if (missing == 1) {
          final tri = [
            for (var i = 0; i < 4; i++)
              if (ok[i]) corners[i],
          ];
          final hits = <String>[];
          for (var i = 0; i < 3; i++) {
            final a = tri[i], b = tri[(i + 1) % 3];
            final h = cross(a.$1, a.$2, b.$1, b.$2);
            if (h != null) hits.add(h);
          }
          if (hits.length == 2) segments.add((hits[0], hits[1]));
          continue;
        }
        final hits = <String>[];
        for (var i = 0; i < 4; i++) {
          final a = corners[i], b = corners[(i + 1) % 4];
          final h = cross(a.$1, a.$2, b.$1, b.$2);
          if (h != null) hits.add(h);
        }
        if (hits.length == 2) {
          segments.add((hits[0], hits[1]));
        } else if (hits.length == 4) {
          // A saddle: join by the centre's side (the mean of the corners).
          var mean = 0.0;
          for (final p in corners) {
            mean += z[p.$1 * nx + p.$2];
          }
          mean /= 4;
          final firstAbove = z[corners[0].$1 * nx + corners[0].$2] > level;
          if ((mean > level) == firstAbove) {
            segments.add((hits[0], hits[3]));
            segments.add((hits[1], hits[2]));
          } else {
            segments.add((hits[0], hits[1]));
            segments.add((hits[2], hits[3]));
          }
        }
      }
    }
    out.add((level, _chain(segments, points)));
  }
  return out;
}

/// Joins segments that share an end into polylines.
List<List<(double, double)>> _chain(
    List<(String, String)> segments, Map<String, (double, double)> points) {
  final ends = <String, List<int>>{};
  for (var i = 0; i < segments.length; i++) {
    ends.putIfAbsent(segments[i].$1, () => []).add(i);
    ends.putIfAbsent(segments[i].$2, () => []).add(i);
  }
  final used = List<bool>.filled(segments.length, false);
  final lines = <List<(double, double)>>[];

  int? next(String at) {
    for (final j in ends[at]!) {
      if (!used[j]) return j;
    }
    return null;
  }

  // Open lines first, from an end used by one segment only.
  final starts = [
    for (final e in ends.entries)
      if (e.value.length == 1) e.key,
    for (final e in ends.entries)
      if (e.value.length != 1) e.key,
  ];
  for (final start in starts) {
    var j = next(start);
    if (j == null) continue;
    final keys = <String>[start];
    var at = start;
    while (j != null) {
      used[j] = true;
      final s = segments[j];
      at = s.$1 == at ? s.$2 : s.$1;
      keys.add(at);
      j = next(at);
    }
    if (keys.length >= 2) lines.add([for (final k in keys) points[k]!]);
  }
  return lines;
}
