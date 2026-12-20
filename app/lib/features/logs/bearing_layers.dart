import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../core/theme/new_look.dart';
import '../../localization/angles.dart';
import '../../localization/bearing_intersections.dart';
import '../../localization/coordinate_projection.dart';
import '../../localization/few_bearings_caution.dart';
import '../../localization/localization_geographic.dart';
import '../../localization/localization_types.dart';
import '../map/services/geo_math.dart';
import 'pulse_log_reader.dart';
import 'tlog_reader.dart';

/// The drone's on-board bearings on the map, drawn the way TriTrack draws a
/// bearing (its map_screen.dart at 90967b6): a ray from where the bearing
/// was taken, an uncertainty wedge around it, a dot at its origin to tap,
/// and, on request, the pairwise intersections and Lenth's position
/// estimate with its 95% ellipse (TriTrack's lib/localization, copied
/// unchanged).
///
/// Two choices of this app, not TriTrack's:
/// - **The ray and wedge reach [rayMeters], 2 km.** TriTrack draws a
///   handheld's bearing 400 m long, a walking distance; the drone hears tags
///   2 to 6 km away (Don's November 2026 range tests), so 400 m would stop
///   well short of any crossing.
/// - **The wedge is ±[wedgeHalfWidthDeg]°, TriTrack's default** (its
///   `bearingUncertainty ?? 12.0`). The drone reports r² and the number of
///   slices, not an uncertainty in degrees, so no width is derived from them.
abstract final class BearingStyle {
  static const double rayMeters = 2000;
  static const double wedgeHalfWidthDeg = 12;

  /// Electric cyan, translucent where it fills (Michael, 2026-12-20: not
  /// orange, "something more like a green or blue. Translucent electric
  /// colors"). Cyan, not green: the signal map and the pulses are drawn in
  /// viridis, whose greens a green bearing wedge disappears into. Brighter
  /// and greener than the sky-blue flight path.
  static const Color ray = Color(0xFF00E5FF);
  static const Color estimate = Color(0xFF7C3AED);
}

/// Which bearing layers are drawn.
class BearingLayersSetting {
  const BearingLayersSetting({
    this.bearings = true,
    this.wedges = true,
    this.intersections = true,
    this.roses = true,
    this.surfaceSlope = false,
  });

  final bool bearings;
  final bool wedges;
  final bool intersections;
  final bool roses;

  /// The surface-slope bearing (experimental): off until asked for.
  final bool surfaceSlope;

  BearingLayersSetting copyWith({
    bool? bearings,
    bool? wedges,
    bool? intersections,
    bool? roses,
    bool? surfaceSlope,
  }) =>
      BearingLayersSetting(
        bearings: bearings ?? this.bearings,
        wedges: wedges ?? this.wedges,
        intersections: intersections ?? this.intersections,
        roses: roses ?? this.roses,
        surfaceSlope: surfaceSlope ?? this.surfaceSlope,
      );
}

/// The on-board bearings of [tag] that can be drawn: a finite bearing and a
/// position for the drone at the time.
List<TlogBearing> drawableBearings(List<TlogBearing> all, int tag) => [
      for (final b in all)
        if (b.tagId == tag && b.hasBearing) b,
    ];

LatLng _ll(TlogPoint p) => LatLng(p.lat, p.lon);

/// Rays, wedges and origin dots for [bearings]. [onTap] receives a tapped
/// bearing.
List<Widget> bearingLayers(
  List<TlogBearing> bearings,
  BearingLayersSetting show, {
  required void Function(TlogBearing) onTap,
  TlogBearing? selected,
}) {
  if (bearings.isEmpty || !show.bearings) return const [];
  return [
    if (show.wedges)
      PolygonLayer(
        key: const ValueKey('bearing-wedges'),
        polygons: [
          for (final b in bearings)
            Polygon(
              points: [
                for (final g in bearingWedgePoints(
                  origin: GeoPoint(b.position!.lat, b.position!.lon),
                  bearingDeg: b.bearingDeg,
                  halfWidthDeg: BearingStyle.wedgeHalfWidthDeg,
                  rangeMeters: BearingStyle.rayMeters,
                ))
                  LatLng(g.latitude, g.longitude),
              ],
              color: BearingStyle.ray.withValues(alpha: 0.18),
              borderColor: BearingStyle.ray.withValues(alpha: 0.7),
              borderStrokeWidth: 0.5,
            ),
        ],
      ),
    PolylineLayer(
      key: const ValueKey('bearing-rays'),
      polylines: [
        for (final b in bearings)
          Polyline(
            points: [
              _ll(b.position!),
              () {
                final end = destinationPoint(
                    GeoPoint(b.position!.lat, b.position!.lon),
                    b.bearingDeg,
                    BearingStyle.rayMeters);
                return LatLng(end.latitude, end.longitude);
              }(),
            ],
            color: BearingStyle.ray,
            strokeWidth: identical(b, selected) ? 4 : 2.5,
            borderColor: Colors.black.withValues(alpha: 0.4),
            borderStrokeWidth: 1,
          ),
      ],
    ),
    MarkerLayer(
      key: const ValueKey('bearing-origins'),
      markers: [
        for (final b in bearings)
          Marker(
            point: _ll(b.position!),
            width: 28,
            height: 28,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onTap(b),
              child: Center(
                child: Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    color: BearingStyle.ray,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  ];
}

/// Lenth's estimate from on-board bearings, with the pairwise intersections.
class BearingEstimate {
  BearingEstimate._(this.tag, this.bearings, this.result, this.intersections);

  /// Solves for [bearings] (one tag's, at least two).
  factory BearingEstimate.of(int tag, List<TlogBearing> bearings) {
    final obs = [
      for (final b in bearings)
        GeographicObservation(
          latitude: b.position!.lat,
          longitude: b.position!.lon,
          trueNorthBearingDeg: b.bearingDeg,
        ),
    ];
    final result = LenthGeographic.solve(obs);
    // The intersections in the same local frame, then back to degrees.
    final proj = LocalTangentProjection(LocalTangentProjection.centroid([
      for (final o in obs) GeoPoint(o.latitude, o.longitude),
    ]));
    final planar = [
      for (final o in obs)
        () {
          final p = proj.forward(GeoPoint(o.latitude, o.longitude));
          return PlanarObservation(
            x: p.east,
            y: p.north,
            thetaRad:
                Angles.compassDegreesToMathRadians(o.trueNorthBearingDeg),
          );
        }(),
    ];
    final crossings = [
      for (final i in BearingIntersections.all(planar))
        () {
          final g = proj.inverse(PlanarPoint(i.x, i.y));
          return LatLng(g.latitude, g.longitude);
        }(),
    ];
    return BearingEstimate._(tag, bearings, result, crossings);
  }

  final int tag;
  final List<TlogBearing> bearings;
  final GeographicLocalizationResult result;
  final List<LatLng> intersections;

  LatLng? get position => result.hasEstimate
      ? LatLng(result.latitude!, result.longitude!)
      : null;

  bool get hasEllipse => result.ellipseSemiMajorMeters != null;

  List<LatLng> get ellipse => !hasEllipse || position == null
      ? const []
      : [
          for (final g in ellipsePolygonPoints(
            center: GeoPoint(result.latitude!, result.longitude!),
            semiMajorMeters: result.ellipseSemiMajorMeters!,
            semiMinorMeters: result.ellipseSemiMinorMeters!,
            rotationCompassDeg: result.ellipseRotationDegrees ?? 0,
          ))
            LatLng(g.latitude, g.longitude),
        ];

  /// TriTrack's few-bearings caution, when it applies.
  String? get caution =>
      FewBearingsCaution.applies(bearings: bearings.length, hasEllipse: hasEllipse)
          ? FewBearingsCaution.text
          : null;
}

List<Widget> estimateLayers(BearingEstimate e, BearingLayersSetting show) => [
      if (e.ellipse.isNotEmpty)
        PolygonLayer(
          key: const ValueKey('estimate-ellipse'),
          polygons: [
            Polygon(
              points: e.ellipse,
              color: BearingStyle.estimate.withValues(alpha: 0.15),
              borderColor: BearingStyle.estimate,
              borderStrokeWidth: 2,
            ),
          ],
        ),
      if (show.intersections && e.intersections.isNotEmpty)
        CircleLayer(
          key: const ValueKey('bearing-intersections'),
          circles: [
            for (final p in e.intersections)
              CircleMarker(
                point: p,
                radius: 4,
                color: Colors.white,
                borderColor: BearingStyle.ray,
                borderStrokeWidth: 2,
              ),
          ],
        ),
      if (e.position != null)
        CircleLayer(
          key: const ValueKey('estimate-point'),
          circles: [
            CircleMarker(
              point: e.position!,
              radius: 8,
              color: BearingStyle.estimate,
              borderColor: Colors.white,
              borderStrokeWidth: 2.5,
            ),
          ],
        ),
    ];

/// One rotation's pulse rose: for each heading sector, the strongest pulse
/// heard while the antenna pointed that way (yaw plus antenna offset),
/// drawn as a petal whose length is that SNR against the rotation's
/// strongest. Like TagTracker's live pulse rose; no bearing is recomputed.
class PulseRose {
  PulseRose(this.center, this.sectorMaxSnr);

  final LatLng center;

  /// Strongest SNR per sector, sector 0 centered on north; null where none.
  final List<double?> sectorMaxSnr;

  static const int sectors = 8;
  static const double radiusMeters = 120;

  /// The rose of one rotation's pulses for one tag, or null when there are
  /// none or they carry no heading.
  static PulseRose? of(List<PulseRecord> pulses) {
    final usable = [
      for (final p in pulses)
        if (p.yawDeg.isFinite) p,
    ];
    if (usable.isEmpty) return null;
    final maxima = List<double?>.filled(sectors, null);
    var lat = 0.0, lon = 0.0;
    for (final p in usable) {
      lat += p.lat;
      lon += p.lon;
      final offset = p.antennaOffsetDeg.isFinite ? p.antennaOffsetDeg : 0.0;
      final heading = Angles.normalizeDegrees(p.yawDeg + offset);
      final s = ((heading + 180 / sectors) ~/ (360 / sectors)) % sectors;
      final m = maxima[s];
      if (m == null || p.snr > m) maxima[s] = p.snr;
    }
    return PulseRose(LatLng(lat / usable.length, lon / usable.length), maxima);
  }

  /// The petals, as polygons; [hitValue] lets a tap on one be told apart.
  List<Polygon<Object>> petals({Object? hitValue}) {
    final values = sectorMaxSnr.whereType<double>();
    if (values.isEmpty) return const [];
    final hi = values.reduce(math.max);
    final lo = values.reduce(math.min);
    final out = <Polygon<Object>>[];
    for (var s = 0; s < sectors; s++) {
      final v = sectorMaxSnr[s];
      if (v == null) continue;
      final frac = hi == lo ? 1.0 : 0.25 + 0.75 * (v - lo) / (hi - lo);
      out.add(Polygon(
        points: [
          for (final g in bearingWedgePoints(
            origin: GeoPoint(center.latitude, center.longitude),
            bearingDeg: s * 360.0 / sectors,
            halfWidthDeg: 180.0 / sectors - 2,
            rangeMeters: radiusMeters * frac,
            segments: 6,
          ))
            LatLng(g.latitude, g.longitude),
        ],
        color: BearingStyle.ray.withValues(alpha: 0.2 + 0.25 * frac),
        borderColor: BearingStyle.ray,
        borderStrokeWidth: 1,
        hitValue: hitValue,
      ));
    }
    return out;
  }
}

/// A card in the look of the point card, for a bearing or an estimate:
/// a title, lines of values, and Copy.
class InfoCard extends StatelessWidget {
  const InfoCard({
    super.key,
    required this.title,
    required this.lines,
    required this.copyText,
    required this.onClose,
    this.note,
    this.actions = const [],
  });

  final String title;
  final List<String> lines;
  final String copyText;
  final VoidCallback onClose;
  final String? note;

  /// Buttons before Copy (the known tag card's Edit and Delete).
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(12),
      color: Theme.of(context).colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 8, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(title,
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 14)),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 20),
                  tooltip: 'Close',
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    minimumSize: const Size(32, 32),
                    padding: EdgeInsets.zero,
                  ),
                  onPressed: onClose,
                ),
              ],
            ),
            for (final l in lines)
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 2),
                child: Text(l, style: const TextStyle(fontSize: 13)),
              ),
            if (note != null)
              Padding(
                padding: const EdgeInsets.only(left: 4, top: 4),
                child: Text(note!,
                    style: TextStyle(
                        fontSize: NewLook.mapReadoutTextSize,
                        color: Theme.of(context).colorScheme.error)),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                alignment: WrapAlignment.end,
                children: [
                  ...actions,
                  OutlinedButton.icon(
                key: const ValueKey('info-card-copy'),
                style: OutlinedButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  minimumSize: const Size(0, 36),
                ),
                icon: const Icon(Icons.copy, size: 16),
                label: const Text('Copy'),
                onPressed: () async {
                  final m = ScaffoldMessenger.maybeOf(context);
                  await Clipboard.setData(ClipboardData(text: copyText));
                  m?.showSnackBar(SnackBar(
                      content: Text('Copied. Paste it into any app.')));
                },
              ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _two(int n) => n.toString().padLeft(2, '0');
String _utc(DateTime t) =>
    '${t.year}-${_two(t.month)}-${_two(t.day)} ${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)} UTC';
String _ll6(double lat, double lon) =>
    '${lat.toStringAsFixed(6)}, ${lon.toStringAsFixed(6)}';

/// The card for one on-board bearing.
InfoCard bearingCard(TlogBearing b, {required VoidCallback onClose}) {
  final where = _ll6(b.position!.lat, b.position!.lon);
  return InfoCard(
    key: const ValueKey('bearing-card'),
    title: 'On-board bearing · tag ${b.tagId}',
    lines: [
      '${b.bearingDeg.toStringAsFixed(1)}° true from $where',
      'r² ${b.rSquared.toStringAsFixed(2)} · ${b.validSlices} slices · '
          'best SNR ${b.bestSnr.toStringAsFixed(1)} dB',
      '${b.confirmed ? 'Confirmed' : 'Not confirmed'} · ${_utc(b.utc)}',
    ],
    copyText: 'Tag ${b.tagId} on-board bearing ${b.bearingDeg.toStringAsFixed(1)} '
        'deg true from $where (r2 ${b.rSquared.toStringAsFixed(2)}, '
        '${_utc(b.utc)})',
    onClose: onClose,
  );
}

/// What a geometry warning means, in words for the card; null for one that
/// says nothing the card does not already show. The sentences follow
/// TriTrack's (position_estimation_screen.dart, warningMessagesFor), with
/// "fly" for "take".
String? geometryWarningText(GeometryWarning w) => switch (w) {
      GeometryWarning.nearParallel =>
        'The bearings are nearly parallel, so they do not cross. '
            'Fly a rotation from a different angle.',
      GeometryWarning.coincidentObservers =>
        'All bearings were taken from nearly the same place, so they '
            'cannot fix a position. Fly a rotation somewhere else.',
      GeometryWarning.highGdop =>
        'The ellipse is very large or very long. '
            'Fly a rotation from a different place.',
      GeometryWarning.largePositionUncertainty =>
        'Some bearings have a poor GPS fix, so the true error may be '
            'larger than shown.',
      GeometryWarning.didNotConverge =>
        'The estimate did not fully settle; treat it as rough.',
      // nearSingular comes with one of the above; the counts already say
      // when there is one bearing or none.
      GeometryWarning.nearSingular ||
      GeometryWarning.singleBearing ||
      GeometryWarning.noObservations =>
        null,
    };

/// The card for a position estimate.
InfoCard estimateCard(BearingEstimate e, {required VoidCallback onClose}) {
  final p = e.position;
  final r = e.result;
  return InfoCard(
    key: const ValueKey('estimate-card'),
    title: 'Estimated position · tag ${e.tag}',
    lines: [
      p == null
          ? 'No estimate from these ${e.bearings.length} bearings.'
          : _ll6(p.latitude, p.longitude),
      '${e.bearings.length} on-board bearings · '
          '${e.intersections.length} intersections',
      // Why there is no ellipse, in TriTrack's words (warningMessagesFor).
      if (r.hasEstimateWithoutEllipse)
        r.observationCount == 2
            ? 'No ellipse: two bearings cannot measure their own spread. '
                'Fly a third rotation.'
            : 'No ellipse: these bearings cannot measure their own spread.',
      if (e.hasEllipse)
        '95% ellipse ${r.ellipseSemiMajorMeters!.round()} × '
            '${r.ellipseSemiMinorMeters!.round()} m',
      for (final w in r.warnings) ?geometryWarningText(w),
    ],
    note: e.caution,
    copyText: p == null ? '' : _ll6(p.latitude, p.longitude),
    onClose: onClose,
  );
}
