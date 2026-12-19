// The signal map: a port of python/fieldreview.py review() and the parts
// of python/analysis.py it uses (selection, smoothing, grid spacing, the
// interpolated surface, the gradient bearing, peaks and lobes, the signal
// floor). The Python is the reference and is not changed; test/analysis
// checks this port against its answers (tool/export_surface_fixtures.py).
//
// The strongest-signal position is where the received signal peaked. It is
// not the tag position: expect the tag uphill of it, typically 20-30 m
// away (Mohammadi 2026). Everything that shows it says so.
import 'dart:math' as math;
import 'dart:typed_data';

import '../logs/pulse_log_reader.dart';
import 'delaunay.dart';

// The Python's defaults (fieldreview.py, analysis.py).
const int defaultSmooth = 6;
const double defaultWithinDb = 10.0;
const double defaultMinProminenceDb = 2.0;
const int defaultMaxPeaks = 3;
const double defaultFloorDb = 10.0;
const double weakContrastDb = 10.0;
const int maxGridCells = 200000;
const int edgeCellsLimit = 2;

const caveat = 'This is where the signal peaked, not where the tag is. '
    'Expect the tag uphill of it, typically 20-30 m away.';

// ---------------------------------------------------------------------------
// Selection (analysis.select_pulses)
// ---------------------------------------------------------------------------

/// What to keep: every bound inclusive, either order; null means no bound.
/// A pulse with NaN in a bounded column fails that bound.
class PulseSelection {
  const PulseSelection({
    required this.tagId,
    this.confirmedOnly = true,
    this.timeRange,
    this.altRange,
    this.snrRange,
  });

  final double tagId;

  /// Signal strength, dB: python/pulseplotter.py's "SNR Range" slider,
  /// `(snr >= lo) & (snr <= hi)`. It removes pulses; the signal floor
  /// only hides map cells.
  final (double, double)? snrRange;
  final bool confirmedOnly;

  /// In the log's start_time_seconds.
  final (double, double)? timeRange;

  /// Metres of relative altitude.
  final (double, double)? altRange;

  PulseSelection copyWith({
    bool? confirmedOnly,
    (double, double)? timeRange,
    (double, double)? altRange,
    bool clearTime = false,
    bool clearAlt = false,
  }) =>
      PulseSelection(
        tagId: tagId,
        confirmedOnly: confirmedOnly ?? this.confirmedOnly,
        timeRange: clearTime ? null : timeRange ?? this.timeRange,
        altRange: clearAlt ? null : altRange ?? this.altRange,
      );

  bool keeps(PulseRecord r) {
    if (r.tagId != tagId) return false;
    if (confirmedOnly && r.confirmedStatus == 0) return false;
    final t = timeRange;
    if (t != null) {
      final lo = math.min(t.$1, t.$2), hi = math.max(t.$1, t.$2);
      if (!(r.startTimeSeconds >= lo && r.startTimeSeconds <= hi)) return false;
    }
    final a = altRange;
    if (a != null) {
      final lo = math.min(a.$1, a.$2), hi = math.max(a.$1, a.$2);
      if (!(r.altRel >= lo && r.altRel <= hi)) return false;
    }
    final n = snrRange;
    if (n != null) {
      final lo = math.min(n.$1, n.$2), hi = math.max(n.$1, n.$2);
      if (!(r.snr >= lo && r.snr <= hi)) return false;
    }
    return true;
  }
}

/// The indices of [records] that [sel] keeps.
List<int> selectPulses(List<PulseRecord> records, PulseSelection sel) => [
      for (var i = 0; i < records.length; i++)
        if (sel.keeps(records[i])) i,
    ];

/// **Cruise only**: the time span a constant-altitude flight held its
/// cruising altitude, and the altitude band, from the median altitude of
/// [altitudes] (in time order, with [times]) plus or minus [bandM]. The span
/// runs from the first moment inside the band to the last, so the climb and
/// the descent are cut. Null when there are fewer than two finite
/// altitudes. Not for terrain-following flights, whose altitude above the
/// launch point changes on purpose.
({(double, double) time, (double, double) alt, double median})? cruiseWindow(
    List<double> times, List<double> altitudes,
    {double bandM = 5.0}) {
  final finite = [
    for (var i = 0; i < times.length; i++)
      if (altitudes[i].isFinite && times[i].isFinite) i,
  ];
  if (finite.length < 2) return null;
  final median = _median([for (final i in finite) altitudes[i]]);
  final lo = median - bandM, hi = median + bandM;
  final inside = [
    for (final i in finite)
      if (altitudes[i] >= lo && altitudes[i] <= hi) i,
  ];
  if (inside.isEmpty) return null;
  var t0 = double.infinity, t1 = -double.infinity;
  for (final i in inside) {
    t0 = math.min(t0, times[i]);
    t1 = math.max(t1, times[i]);
  }
  return (time: (t0, t1), alt: (lo, hi), median: median);
}

// ---------------------------------------------------------------------------
// Geodesy (python/geodesy.py)
// ---------------------------------------------------------------------------

const _wgs84A = 6378137.0;
const _wgs84F = 1.0 / 298.257223563;
const _e2 = _wgs84F * (2.0 - _wgs84F);

// numpy's radians and degrees: one multiplication by the ratio.
double _rad(double d) => d * (math.pi / 180.0);
double _deg(double r) => r * (180.0 / math.pi);

/// Flat-earth local east/north, metres, about [homeLat], [homeLon].
class LocalFrame {
  LocalFrame(this.homeLat, this.homeLon) {
    final s = math.sin(_rad(homeLat));
    final d = 1.0 - _e2 * s * s;
    rNormal = _wgs84A / math.sqrt(d);
    rMeridional = _wgs84A * (1.0 - _e2) / math.pow(d, 1.5);
    _cosLat = math.cos(_rad(homeLat));
  }

  final double homeLat, homeLon;
  late final double rNormal, rMeridional, _cosLat;

  double east(double lon) => _rad(lon - homeLon) * rNormal * _cosLat;
  double north(double lat) => _rad(lat - homeLat) * rMeridional;
  double lon(double east) => homeLon + _deg(east / (rNormal * _cosLat));
  double lat(double north) => homeLat + _deg(north / rMeridional);
}

// ---------------------------------------------------------------------------
// Primitives (python/analysis.py)
// ---------------------------------------------------------------------------

/// Centred moving mean, MATLAB movmean(x, k, 'omitnan').
Float64List movmean(List<double> x, int k) {
  final n = x.length;
  final out = Float64List(n);
  if (k <= 1 || n == 0) {
    for (var i = 0; i < n; i++) {
      out[i] = x[i];
    }
    return out;
  }
  final before = k ~/ 2, after = k - before - 1;
  final csum = Float64List(n + 1);
  final ccount = Int32List(n + 1);
  for (var i = 0; i < n; i++) {
    final ok = x[i].isFinite;
    csum[i + 1] = csum[i] + (ok ? x[i] : 0.0);
    ccount[i + 1] = ccount[i] + (ok ? 1 : 0);
  }
  for (var i = 0; i < n; i++) {
    final lo = math.max(i - before, 0), hi = math.min(i + after, n - 1);
    final count = ccount[hi + 1] - ccount[lo];
    out[i] = count > 0 ? (csum[hi + 1] - csum[lo]) / count : double.nan;
  }
  return out;
}

double _median(List<double> v) {
  final s = [...v]..sort();
  final n = s.length;
  if (n == 0) return double.nan;
  return n.isOdd ? s[n ~/ 2] : (s[n ~/ 2 - 1] + s[n ~/ 2]) / 2;
}

double _ptp(List<double> v) {
  var lo = double.infinity, hi = -double.infinity;
  for (final x in v) {
    lo = math.min(lo, x);
    hi = math.max(hi, x);
  }
  return v.isEmpty ? double.nan : hi - lo;
}

/// Median distance between consecutive samples, leaving out zero steps.
double trackSpacing(List<double> x, List<double> y) {
  if (x.length < 2) return double.nan;
  final steps = <double>[];
  for (var i = 1; i < x.length; i++) {
    final s = _hypot(x[i] - x[i - 1], y[i] - y[i - 1]);
    if (s.isFinite && s > 0) steps.add(s);
  }
  return steps.isEmpty ? double.nan : _median(steps);
}

double _hypot(double a, double b) => math.sqrt(a * a + b * b);

/// analysis.grid_spacing: clip(step / 2, L / 300, L / 60), at least 1 m.
({double res, String rule, double stepM, double extentM}) gridSpacing(
    List<double> x, List<double> y,
    {double minRes = 1.0, int cellsMin = 60, int cellsMax = 300}) {
  final fx = <double>[], fy = <double>[];
  for (var i = 0; i < x.length; i++) {
    if (x[i].isFinite && y[i].isFinite) {
      fx.add(x[i]);
      fy.add(y[i]);
    }
  }
  if (fx.length < 2) {
    return (res: minRes, rule: 'floor', stepM: double.nan, extentM: double.nan);
  }
  final step = trackSpacing(fx, fy);
  final extent = math.max(_ptp(fx), _ptp(fy));
  final lo = extent / cellsMax, hi = extent / cellsMin;
  var res = step.isFinite ? step / 2.0 : hi;
  String rule;
  if (res < lo) {
    res = lo;
    rule = 'extent/$cellsMax';
  } else if (res > hi) {
    res = hi;
    rule = 'extent/$cellsMin';
  } else {
    rule = 'step/2';
  }
  if (res < minRes) {
    res = minRes;
    rule = 'floor';
  }
  return (res: res, rule: rule, stepM: step, extentM: extent);
}

/// numpy.arange(start, stop, step) values.
Float64List _arange(double start, double stop, double step) {
  final n = math.max(0, ((stop - start) / step).ceil());
  return Float64List.fromList([for (var i = 0; i < n; i++) start + i * step]);
}

/// A surface on a regular grid: rows along north (y), columns along east.
class Grid {
  Grid(this.xs, this.ys, this.values, this.res);

  final Float64List xs, ys;

  /// Row-major, NaN outside the flown area.
  final Float64List values;
  final double res;

  int get nx => xs.length;
  int get ny => ys.length;
  double at(int row, int col) => values[row * nx + col];
}

/// analysis.build_grid: linear interpolation over a Delaunay triangulation,
/// NaN outside the convex hull. Null without a surface.
Grid? buildGrid(List<double> x, List<double> y, List<double> v, double gridRes) {
  final idx = [
    for (var i = 0; i < v.length; i++)
      if (v[i].isFinite) i,
  ];
  if (idx.length <= 3 || {for (final i in idx) v[i]}.length <= 1) return null;

  var res = math.max(gridRes, 1.0);
  var minX = double.infinity, maxX = -double.infinity;
  var minY = double.infinity, maxY = -double.infinity;
  for (var i = 0; i < x.length; i++) {
    minX = math.min(minX, x[i]);
    maxX = math.max(maxX, x[i]);
    minY = math.min(minY, y[i]);
    maxY = math.max(maxY, y[i]);
  }
  final spanE = maxX.ceilToDouble() - minX.floorToDouble();
  final spanN = maxY.ceilToDouble() - minY.floorToDouble();
  double cells(double r) =>
      ((spanE / r).floorToDouble() + 1) * ((spanN / r).floorToDouble() + 1);
  if (cells(res) > maxGridCells) {
    res = math.max(res, math.sqrt(spanE * spanN / maxGridCells));
    while (cells(res) > maxGridCells) {
      res *= 1.02;
    }
  }
  final xs = _arange(minX.floorToDouble(), maxX.ceilToDouble() + 1e-9, res);
  final ys = _arange(minY.floorToDouble(), maxY.ceilToDouble() + 1e-9, res);
  if (xs.length < 2 || ys.length < 2) return null;

  // Points at exactly the same position become one point with the mean of
  // their values, in the values' own units (dB): python/analysis.py
  // build_grid does the same, after the selection and the smoothing and
  // just before the triangulation. Decided by the PI, 2026-12-19; before,
  // the Python's triangulation kept one of them, which one depending on
  // qhull's internals.
  final sums = <(double, double), (double, int)>{};
  for (final i in idx) {
    final k = (x[i], y[i]);
    final s0 = sums[k];
    sums[k] = s0 == null ? (v[i], 1) : (s0.$1 + v[i], s0.$2 + 1);
  }
  final coords = Float64List(sums.length * 2);
  final vals = Float64List(sums.length);
  var k = 0;
  sums.forEach((pos, s) {
    coords[2 * k] = pos.$1;
    coords[2 * k + 1] = pos.$2;
    vals[k] = s.$1 / s.$2;
    k++;
  });
  final grid = interpolateLinear(coords, vals, xs, ys);
  if (grid == null || !grid.any((g) => g.isFinite)) return null;
  return Grid(xs, ys, grid, res);
}

/// numpy.gradient along one axis, edge_order 1: central differences inside,
/// one-sided at the ends.
Float64List _gradient(Grid g, {required bool alongRows}) {
  final nx = g.nx, ny = g.ny, h = g.res;
  final out = Float64List(nx * ny);
  for (var r = 0; r < ny; r++) {
    for (var c = 0; c < nx; c++) {
      double d;
      if (alongRows) {
        if (ny < 2) {
          d = double.nan;
        } else if (r == 0) {
          d = (g.at(1, c) - g.at(0, c)) / h;
        } else if (r == ny - 1) {
          d = (g.at(ny - 1, c) - g.at(ny - 2, c)) / h;
        } else {
          d = (g.at(r + 1, c) - g.at(r - 1, c)) / (2 * h);
        }
      } else {
        if (nx < 2) {
          d = double.nan;
        } else if (c == 0) {
          d = (g.at(r, 1) - g.at(r, 0)) / h;
        } else if (c == nx - 1) {
          d = (g.at(r, nx - 1) - g.at(r, nx - 2)) / h;
        } else {
          d = (g.at(r, c + 1) - g.at(r, c - 1)) / (2 * h);
        }
      }
      out[r * nx + c] = d;
    }
  }
  return out;
}

/// analysis.estimate_bearing: the magnitude-weighted circular mean of the
/// surface's gradient. Experimental; it fails near strong topography.
({double deg, double confidence, double spreadDeg}) estimateBearing(Grid g) {
  final fy = _gradient(g, alongRows: true);
  final fx = _gradient(g, alongRows: false);
  var rx = 0.0, ry = 0.0, total = 0.0;
  for (var i = 0; i < fx.length; i++) {
    if (!fx[i].isFinite || !fy[i].isFinite) continue;
    final w = _hypot(fx[i], fy[i]);
    if (!(w > 0)) continue;
    rx += w * (fx[i] / w);
    ry += w * (fy[i] / w);
    total += w;
  }
  if (total == 0) {
    return (deg: double.nan, confidence: double.nan, spreadDeg: double.nan);
  }
  final mathDeg = _deg(math.atan2(ry, rx));
  final bearing = _mod(90.0 - mathDeg, 360.0);
  final conf = math.min(_hypot(rx, ry) / total, 1.0);
  final spread = _deg(math.sqrt(math.max(-2.0 * math.log(math.max(conf, 1e-16)), 0.0)));
  return (deg: bearing, confidence: conf, spreadDeg: spread);
}

double _mod(double a, double m) {
  final r = a % m;
  return r < 0 ? r + m : r;
}

/// One local maximum and its prominence (analysis.peak_prominence).
class RawPeak {
  RawPeak(this.row, this.col, this.value, this.prominence, this.saddle);
  final int row, col;
  final double value, prominence, saddle;
}

/// analysis.peak_prominence: every local maximum with its topographic
/// prominence (0-dimensional persistence over 8-neighbours), highest first.
List<RawPeak> peakProminence(Grid g) {
  final nrow = g.ny, ncol = g.nx;
  final flat = g.values;
  final finite = [
    for (var i = 0; i < flat.length; i++)
      if (flat[i].isFinite) i,
  ];
  if (finite.isEmpty) return [];
  // Descending value; ties in index order (numpy's stable argsort of -z).
  finite.sort((a, b) {
    final c = flat[b].compareTo(flat[a]);
    return c != 0 ? c : a.compareTo(b);
  });
  final parent = Int32List(flat.length)..fillRange(0, flat.length, -1);
  final compPeak = <int, int>{};
  final peakCells = <int>[];
  final died = <int, double>{};

  int find(int a) {
    var root = a;
    while (parent[root] != root) {
      root = parent[root];
    }
    while (parent[a] != root) {
      final nxt = parent[a];
      parent[a] = root;
      a = nxt;
    }
    return root;
  }

  for (final cell in finite) {
    final r = cell ~/ ncol, c = cell % ncol;
    final v = flat[cell];
    final roots = <int>{};
    for (var dr = -1; dr <= 1; dr++) {
      for (var dc = -1; dc <= 1; dc++) {
        if (dr == 0 && dc == 0) continue;
        final rr = r + dr, cc = c + dc;
        if (rr < 0 || rr >= nrow || cc < 0 || cc >= ncol) continue;
        final nb = rr * ncol + cc;
        if (parent[nb] != -1) roots.add(find(nb));
      }
    }
    if (roots.isEmpty) {
      parent[cell] = cell;
      compPeak[cell] = cell;
      peakCells.add(cell);
      continue;
    }
    // The root whose peak is highest; ties to the lower cell index.
    var best = roots.first;
    for (final rt in roots) {
      final a = flat[compPeak[rt]!], b = flat[compPeak[best]!];
      if (a > b || (a == b && compPeak[rt]! < compPeak[best]!)) best = rt;
    }
    for (final rt in roots) {
      if (rt != best) {
        died[compPeak[rt]!] = v;
        parent[rt] = best;
      }
    }
    parent[cell] = best;
  }
  var zMin = double.infinity;
  for (final i in finite) {
    zMin = math.min(zMin, flat[i]);
  }
  final peaks = [
    for (final pk in peakCells)
      RawPeak(
        pk ~/ ncol,
        pk % ncol,
        flat[pk],
        died.containsKey(pk) ? flat[pk] - died[pk]! : flat[pk] - zMin,
        died[pk] ?? double.nan,
      ),
  ];
  // Discovery order is already descending height; make it explicit.
  final order = List<int>.generate(peaks.length, (i) => i)
    ..sort((a, b) {
      final c = peaks[b].value.compareTo(peaks[a].value);
      return c != 0 ? c : a.compareTo(b);
    });
  return [for (final i in order) peaks[i]];
}

/// analysis.edge_distance: cells from (row, col) to the edge of the data.
int edgeDistance(Grid g, int row, int col, {int? maxRings}) {
  if (!g.at(row, col).isFinite) return 0;
  final limit = maxRings ?? math.max(g.ny, g.nx);
  for (var ring = 1; ring <= limit; ring++) {
    final r0 = row - ring, r1 = row + ring + 1;
    final c0 = col - ring, c1 = col + ring + 1;
    if (r0 < 0 || c0 < 0 || r1 > g.ny || c1 > g.nx) return ring;
    for (var r = r0; r < r1; r++) {
      for (var c = c0; c < c1; c++) {
        if (!g.at(r, c).isFinite) return ring;
      }
    }
  }
  return limit;
}

/// A reported peak: the strongest signal (rank 0) or another lobe.
class Peak {
  Peak({
    required this.row,
    required this.col,
    required this.x,
    required this.y,
    required this.value,
    required this.prominence,
    required this.saddle,
    required this.rank,
    required this.edgeCells,
    required this.belowDb,
    required this.distanceM,
    required this.bearingDeg,
    required this.lat,
    required this.lon,
  });

  final int row, col;
  final double x, y, value, prominence, saddle;
  final int rank, edgeCells;
  final double belowDb, distanceM, bearingDeg, lat, lon;

  /// Within two cells of the edge: the surface was still rising when the
  /// survey ran out, so the tag is probably beyond it.
  bool get onEdge => edgeCells <= edgeCellsLimit;
}

/// analysis.find_peaks: the strongest-signal position first, then the
/// lobes within [withinDb] of it with at least [minProminence] dB of
/// prominence, at most [maxPeaks].
List<Peak> findPeaks(Grid g, LocalFrame frame,
    {double withinDb = defaultWithinDb,
    double minProminence = defaultMinProminenceDb,
    int maxPeaks = defaultMaxPeaks}) {
  final all = peakProminence(g);
  if (all.isEmpty) return [];
  final top = all.first;
  final kept = <Peak>[];
  for (final p in all) {
    if (kept.isNotEmpty && p.value < top.value - withinDb) break;
    if (kept.isNotEmpty && p.prominence < minProminence) continue;
    final px = g.xs[p.col], py = g.ys[p.row];
    final edge = edgeDistance(g, p.row, p.col, maxRings: edgeCellsLimit + 1);
    double below = 0, dist = 0, bear = double.nan;
    if (kept.isNotEmpty) {
      final dx = px - kept.first.x, dy = py - kept.first.y;
      below = top.value - p.value;
      dist = _hypot(dx, dy);
      bear = _mod(_deg(math.atan2(dx, dy)), 360.0);
    }
    kept.add(Peak(
      row: p.row,
      col: p.col,
      x: px,
      y: py,
      value: p.value,
      prominence: p.prominence,
      saddle: p.saddle,
      rank: kept.length,
      edgeCells: edge,
      belowDb: below,
      distanceM: dist,
      bearingDeg: bear,
      lat: frame.lat(py),
      lon: frame.lon(px),
    ));
    if (kept.length >= maxPeaks) break;
  }
  return kept;
}

/// analysis.signal_floor: the cells at or above [floorDb] below the peak
/// (all flown cells when null). A mask for drawing only: the surface, the
/// peaks and the bearing never see it.
({Uint8List mask, double levelDb, int cells, int cellsAbove, double coverage})
    signalFloor(Grid g, double? floorDb) {
  var peak = -double.infinity;
  var cells = 0;
  for (final v in g.values) {
    if (v.isFinite) {
      cells++;
      peak = math.max(peak, v);
    }
  }
  final level = floorDb == null ? -double.infinity : peak - floorDb;
  final mask = Uint8List(g.values.length);
  var above = 0;
  for (var i = 0; i < g.values.length; i++) {
    final v = g.values[i];
    if (v.isFinite && v >= level) {
      mask[i] = 1;
      above++;
    }
  }
  return (
    mask: mask,
    levelDb: cells == 0 ? double.nan : level,
    cells: cells,
    cellsAbove: above,
    coverage: cells == 0 ? double.nan : above / cells,
  );
}

// ---------------------------------------------------------------------------
// The pipeline (fieldreview.review)
// ---------------------------------------------------------------------------

/// What the pulses and the map can be colored by: the Python plotter's
/// Property menu (python/pulseplotter.py PROPERTIES).
enum PulseProperty {
  snr('Signal strength', 'dB'),
  score('Detection score', ''),
  time('Time', 'min'),
  altitude('Altitude', 'm');

  const PulseProperty(this.label, this.unit);
  final String label, unit;

  /// [r]'s value: SNR in dB; the detection score (stft_score of a type-7
  /// row, score_ratio of a type-20 row); seconds since [t0], the log's
  /// first row, as the Python's time_sec; metres above launch.
  double of(PulseRecord r, double t0) => switch (this) {
        snr => r.snr,
        score => r.score,
        time => r.startTimeSeconds - t0,
        altitude => r.altRel,
      };

  /// A value as the legend shows it (time in minutes).
  String format(double v) => switch (this) {
        snr => '${v.toStringAsFixed(1)} dB',
        score => v.toStringAsFixed(2),
        time => '${(v / 60).toStringAsFixed(1)} min',
        altitude => '${v.toStringAsFixed(0)} m',
      };
}

class SignalMap {
  SignalMap({
    required this.selected,
    required this.frame,
    required this.rule,
    required this.grid,
    required this.bearing,
    required this.peaks,
    required this.medianDb,
    this.property = PulseProperty.snr,
    this.propertyGrid,
    this.anchor,
  });

  /// Where the surface-slope bearing is drawn from: the middle of the
  /// selection (the mean of its positions), as fieldreview.py anchors it.
  final (double lat, double lon)? anchor;

  /// What the map is colored by. The strongest signal, the lobes, the
  /// floor and the bearing always come from the signal strength [grid].
  final PulseProperty property;

  /// The surface of [property] when it is not the signal strength: the
  /// same smoothing and grid as the signal map, as python/pulseplotter.py
  /// maps its Property.
  final Grid? propertyGrid;

  /// The surface drawn.
  Grid? get displayGrid => property == PulseProperty.snr ? grid : propertyGrid;

  /// [displayGrid]'s range, which the colors are pinned to.
  (double, double) get displayRange {
    var lo = double.infinity, hi = -double.infinity;
    for (final v in displayGrid?.values ?? Float64List(0)) {
      if (v.isFinite) {
        lo = math.min(lo, v);
        hi = math.max(hi, v);
      }
    }
    return (lo, hi);
  }

  /// Indices into the records the map was built from.
  final List<int> selected;
  final LocalFrame frame;
  final ({double res, String rule, double stepM, double extentM}) rule;

  /// Null when the selection gives no surface.
  final Grid? grid;
  final ({double deg, double confidence, double spreadDeg}) bearing;
  final List<Peak> peaks;
  final double medianDb;

  Peak? get strongest => peaks.isEmpty ? null : peaks.first;

  double get contrastDb =>
      peaks.isEmpty ? double.nan : peaks.first.value - medianDb;

  /// The peak is less than 10 dB above the surface's median: the tag was
  /// only heard near the noise, and the maximum means little.
  bool get weak => !(contrastDb >= weakContrastDb);

  /// Where the grid sits on the map: the centres of its corner cells.
  ({double south, double north, double west, double east}) get bounds {
    final g = grid!;
    return (
      south: frame.lat(g.ys.first),
      north: frame.lat(g.ys.last),
      west: frame.lon(g.xs.first),
      east: frame.lon(g.xs.last),
    );
  }

  /// The surface's range, which the colours are pinned to.
  (double, double) get valueRange {
    var lo = double.infinity, hi = -double.infinity;
    for (final v in grid?.values ?? Float64List(0)) {
      if (v.isFinite) {
        lo = math.min(lo, v);
        hi = math.max(hi, v);
      }
    }
    return (lo, hi);
  }
}

/// fieldreview.review for [records] (the Python reader's rows, in its
/// order) and [sel]. The frame is anchored on the log's first row, as the
/// Python's is.
SignalMap buildSignalMap(List<PulseRecord> records, PulseSelection sel,
    {int smooth = defaultSmooth,
    double? gridRes,
    PulseProperty property = PulseProperty.snr}) {
  final selected = selectPulses(records, sel);
  final frame = LocalFrame(
      records.isEmpty ? 0 : records.first.lat, records.isEmpty ? 0 : records.first.lon);
  final xe = [for (final i in selected) frame.east(records[i].lon)];
  final yn = [for (final i in selected) frame.north(records[i].lat)];
  final snr = [for (final i in selected) records[i].snr];
  final prop = smooth > 1 ? movmean(snr, smooth) : Float64List.fromList(snr);
  final rule = gridSpacing(xe, yn);
  final res = gridRes ?? rule.res;
  final grid = selected.isEmpty ? null : buildGrid(xe, yn, prop, res);
  (double, double)? anchor;
  if (selected.isNotEmpty) {
    var sx = 0.0, sy = 0.0;
    for (var k = 0; k < xe.length; k++) {
      sx += xe[k];
      sy += yn[k];
    }
    anchor = (frame.lat(sy / yn.length), frame.lon(sx / xe.length));
  }
  Grid? propertyGrid;
  if (property != PulseProperty.snr && selected.isNotEmpty) {
    final t0 = records.first.startTimeSeconds;
    final v = [for (final i in selected) property.of(records[i], t0)];
    propertyGrid = buildGrid(xe, yn, smooth > 1 ? movmean(v, smooth) : v, res);
  }
  if (grid == null) {
    return SignalMap(
      selected: selected,
      frame: frame,
      rule: rule,
      grid: null,
      bearing: (deg: double.nan, confidence: double.nan, spreadDeg: double.nan),
      peaks: const [],
      medianDb: double.nan,
      property: property,
      propertyGrid: propertyGrid,
      anchor: anchor,
    );
  }
  return SignalMap(
    selected: selected,
    frame: frame,
    rule: rule,
    grid: grid,
    bearing: estimateBearing(grid),
    peaks: findPeaks(grid, frame),
    medianDb: _median([
      for (final v in grid.values)
        if (v.isFinite) v,
    ]),
    property: property,
    propertyGrid: propertyGrid,
    anchor: anchor,
  );
}
