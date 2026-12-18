// Copied from TriTrack (github not public)
// lib/features/map/services/scale_bar_math.dart at commit 90967b6 on
// 2026-12-17; changes: none.

import 'dart:math' as math;

import '../../../core/format/distance_units.dart';

/// The chosen scale-bar length for one render: a "nice" round distance and
/// the pixel width it occupies at the current zoom/latitude.
class ScaleBarSpec {
  const ScaleBarSpec({required this.meters, required this.pixelWidth, required this.label});
  final double meters;
  final double pixelWidth;
  final String label;
}

/// Pure math behind the Main Map scale bar (design doc "Map Furniture":
/// "Scale bar, north arrow, live coordinate readout"). Separated from the
/// widget so the "nice round number" picking logic is unit-testable without
/// a live `FlutterMap`.
abstract final class ScaleBarMath {
  /// Standard Web-Mercator ground resolution formula (meters per pixel at a
  /// given zoom/latitude, assuming 256px tiles) — the same formula underlying
  /// virtually every slippy-map scale bar. Resolution is coarsest at the
  /// equator and finer toward the poles (Mercator's east-west stretch).
  /// Web Mercator is undefined past this latitude — clamping keeps
  /// `cos(latitude)` from approaching 0 (which would send this formula's
  /// result toward infinity) if the camera ever reports a more extreme
  /// value than that (e.g. transiently, before a [CameraConstraint] settles
  /// it back within range).
  static const maxLatitudeDeg = 85.05112878;

  static double metersPerPixel(double latitudeDeg, double zoom) {
    final clampedLat = latitudeDeg.isFinite
        ? latitudeDeg.clamp(-maxLatitudeDeg, maxLatitudeDeg)
        : 0.0;
    final safeZoom = zoom.isFinite ? zoom : 0.0;
    final value =
        156543.03392 * math.cos(clampedLat * math.pi / 180.0) / math.pow(2, safeZoom);
    return value.isFinite ? value : 156543.03392;
  }

  /// Round, human-friendly distances a cartographic scale bar steps through.
  static const List<double> _niceMeters = [
    1, 2, 5, 10, 20, 50, 100, 200, 500,
    1000, 2000, 5000, 10000, 20000, 50000, 100000, 200000, 500000, 1000000, 2000000, //
  ];

  /// The same, in feet and miles (task 11.394 item 1): 5 ft up to 2000 ft,
  /// then 1 mile and on. Each is a distance in **feet** below a mile and in
  /// **miles** from there; see [_niceFeet] and [_niceMiles].
  static const List<double> _niceFeet = [5, 10, 20, 50, 100, 200, 500, 1000, 2000];
  static const List<double> _niceMiles = [
    1, 2, 5, 10, 20, 50, 100, 200, 500, 1000, 2000,
  ];

  /// Picks the largest "nice" distance whose on-screen width fits within
  /// [maxWidthPx], for the given [latitudeDeg]/[zoom], in [units].
  static ScaleBarSpec pick({
    required double latitudeDeg,
    required double zoom,
    double maxWidthPx = 100,
    DistanceUnits units = DistanceUnits.meters,
  }) {
    final mpp = metersPerPixel(latitudeDeg, zoom);
    // Every candidate as (meters, label), smallest first.
    final candidates = switch (units) {
      DistanceUnits.meters => [
          for (final m in _niceMeters)
            (m, m >= 1000 ? '${_trimZero(m / 1000)} km' : '${m.round()} m'),
        ],
      DistanceUnits.feet => [
          for (final f in _niceFeet) (f * metersPerFoot, '${f.round()} ft'),
          for (final mi in _niceMiles) (mi * metersPerMile, '${mi.round()} mi'),
        ],
    };
    var chosen = candidates.first;
    for (final c in candidates) {
      if (c.$1 / mpp > maxWidthPx) break;
      chosen = c;
    }
    return ScaleBarSpec(
      meters: chosen.$1,
      pixelWidth: chosen.$1 / mpp,
      label: chosen.$2,
    );
  }

  static String _trimZero(double km) =>
      km == km.roundToDouble() ? km.round().toString() : km.toStringAsFixed(1);
}
