// The signal map on the map screen: the interpolated surface as an image
// under the pulses, the strongest-signal marker and its card, the lobes,
// and the sheet with the time and altitude bounds, Cruise only and the
// signal floor.
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../logs/bearing_layers.dart' show InfoCard;
import '../logs/flight_layers.dart';
import 'png.dart';
import 'surface.dart';

/// What of the signal map is shown.
class SignalMapSetting {
  const SignalMapSetting({
    this.show = false,
    this.floorDb = defaultFloorDb,
    this.cruiseBandM = 5.0,
  });

  /// Off until somebody turns it on.
  final bool show;

  /// The signal floor: cells more than this below the peak are not drawn.
  final double floorDb;

  /// Cruise only's band around the median altitude, metres either side.
  final double cruiseBandM;

  SignalMapSetting copyWith({bool? show, double? floorDb, double? cruiseBandM}) =>
      SignalMapSetting(
        show: show ?? this.show,
        floorDb: floorDb ?? this.floorDb,
        cruiseBandM: cruiseBandM ?? this.cruiseBandM,
      );
}

/// The signal map for [view], computed off the UI thread.
Future<SignalMap> computeSignalMap(FlightView view) {
  final records = view.flight.read.pythonRecords;
  final sel = view.selection;
  return Isolate.run(() => buildSignalMap(records, sel));
}

/// [surfacePng] off the UI thread. Top level, so the closure sent to the
/// isolate holds only its arguments.
Future<Uint8List> surfacePngOffThread(SignalMap m, double floorDb) =>
    Isolate.run(() => surfacePng(m, floorDb));

/// Viridis, as the pulses (flight_layers.dart snrColor).
Color _color(double v, (double, double) range) =>
    snrColor(v, (min: range.$1, max: range.$2));

/// The surface as a PNG, one pixel a cell, north up; cells below the floor
/// and outside the flown area clear. Colors span the whole surface, so
/// moving the floor only hides cells and never recolors them.
Uint8List surfacePng(SignalMap m, double floorDb) {
  final g = m.grid!;
  final f = signalFloor(g, floorDb);
  final range = m.valueRange;
  final rgba = Uint8List(g.nx * g.ny * 4);
  for (var r = 0; r < g.ny; r++) {
    final row = g.ny - 1 - r; // image rows run north to south
    for (var c = 0; c < g.nx; c++) {
      final k = r * g.nx + c;
      if (f.mask[k] == 0) continue;
      final col = _color(g.values[k], range);
      final o = (row * g.nx + c) * 4;
      rgba[o] = (col.r * 255).round();
      rgba[o + 1] = (col.g * 255).round();
      rgba[o + 2] = (col.b * 255).round();
      rgba[o + 3] = 255;
    }
  }
  return encodePngRgba(g.nx, g.ny, rgba);
}

/// The strongest signal's color, apart from the pulses, the bearings
/// (orange) and the bearing estimate (violet).
const strongestColor = Color(0xFFE11D48);

/// The surface under everything else of the flight.
List<Widget> surfaceLayers(SignalMap m, Uint8List png) {
  final g = m.grid!;
  final half = g.res / 2;
  return [
    OverlayImageLayer(
      key: const ValueKey('signal-surface'),
      overlayImages: [
        OverlayImage(
          bounds: LatLngBounds(
            LatLng(m.frame.lat(g.ys.first - half), m.frame.lon(g.xs.first - half)),
            LatLng(m.frame.lat(g.ys.last + half), m.frame.lon(g.xs.last + half)),
          ),
          imageProvider: MemoryImage(png),
          opacity: 0.7,
          gaplessPlayback: true,
          filterQuality: FilterQuality.low,
        ),
      ],
    ),
  ];
}

/// The strongest-signal marker and the other lobes, over the pulses.
List<Widget> peakLayers(SignalMap m, {required VoidCallback onTap}) {
  if (m.peaks.isEmpty) return const [];
  return [
    MarkerLayer(
      key: const ValueKey('signal-peaks'),
      markers: [
        for (final p in m.peaks.reversed)
          Marker(
            point: LatLng(p.lat, p.lon),
            width: p.rank == 0 ? 34 : 26,
            height: p.rank == 0 ? 34 : 26,
            child: GestureDetector(
              key: ValueKey(p.rank == 0 ? 'strongest-signal' : 'lobe-${p.rank}'),
              onTap: onTap,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: p.rank == 0 ? strongestColor : Colors.white,
                  shape: BoxShape.circle,
                  border: Border.all(
                      color: p.rank == 0 ? Colors.white : strongestColor,
                      width: 2.5),
                  boxShadow: const [
                    BoxShadow(color: Colors.black38, blurRadius: 4),
                  ],
                ),
                child: Center(
                  child: p.rank == 0
                      ? const Icon(Icons.wifi_tethering, size: 18, color: Colors.white)
                      : Text('${p.rank + 1}',
                          style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 12,
                              color: strongestColor)),
                ),
              ),
            ),
          ),
      ],
    ),
  ];
}

const _compass = [
  'N', 'NNE', 'NE', 'ENE', 'E', 'ESE', 'SE', 'SSE',
  'S', 'SSW', 'SW', 'WSW', 'W', 'WNW', 'NW', 'NNW',
];

String compassName(double deg) =>
    deg.isFinite ? _compass[(deg / 22.5).round() % 16] : '-';

String _ll6(double lat, double lon) =>
    '${lat.toStringAsFixed(6)}, ${lon.toStringAsFixed(6)}';

/// The card for the strongest signal: where, how strong, the flags, the
/// other lobes, and that it is not the tag position.
InfoCard strongestCard(SignalMap m, int tag, double floorDb,
    {required VoidCallback onClose}) {
  final p = m.strongest!;
  // Where the peak lies from the middle of the selection: the way to fly
  // when it is on the edge of the flown area.
  final g = m.grid!;
  var sx = 0.0, sy = 0.0, n = 0;
  for (var r = 0; r < g.ny; r++) {
    for (var c = 0; c < g.nx; c++) {
      if (g.at(r, c).isFinite) {
        sx += g.xs[c];
        sy += g.ys[r];
        n++;
      }
    }
  }
  final fromCentre = n == 0
      ? double.nan
      : (math.atan2(p.x - sx / n, p.y - sy / n) * 180 / math.pi + 360) % 360;
  final floor = signalFloor(g, floorDb);
  return InfoCard(
    key: const ValueKey('strongest-card'),
    title: 'Strongest signal · tag $tag',
    lines: [
      _ll6(p.lat, p.lon),
      '${p.value.toStringAsFixed(1)} dB, ${m.contrastDb.toStringAsFixed(1)} dB '
          'above the map\'s median · ${m.selected.length} pulses',
      if (m.weak)
        'Weak: the peak is less than ${weakContrastDb.round()} dB above the '
            'rest of the map, so it means little. The tag may only have been '
            'heard near the noise.',
      if (p.onEdge)
        'On the edge of the flown area: the signal was still rising toward '
            'the ${compassName(fromCentre)}. Fly further that way.',
      for (final q in m.peaks.skip(1))
        'Lobe ${q.rank + 1}: ${q.belowDb.toStringAsFixed(1)} dB weaker, '
            '${q.distanceM.round()} m ${compassName(q.bearingDeg)}'
            '${q.onEdge ? ', on the edge' : ''}'
            '${q.value < floor.levelDb ? ', below the floor' : ''}.',
      'Showing ${(floor.coverage * 100).round()}% of the map: within '
          '${floorDb.round()} dB of the peak.',
    ],
    note: caveat,
    copyText: _ll6(p.lat, p.lon),
    onClose: onClose,
  );
}

String _clock(double unixSeconds) {
  final t = DateTime.fromMillisecondsSinceEpoch((unixSeconds * 1000).round());
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

/// What a time bound reads as: the clock time, and minutes into the log.
String timeLabel(double t, double first) =>
    '${_clock(t)} (${((t - first) / 60).toStringAsFixed(1)} min)';

/// **The Signal map sheet**: the surface switch and floor, and the time
/// and altitude bounds with Cruise only. Changes apply as they are made,
/// through [onView] and [onSetting].
Future<void> showSignalMapSheet(
  BuildContext context, {
  required FlightView view,
  required SignalMapSetting setting,
  required ValueChanged<FlightView> onView,
  required ValueChanged<SignalMapSetting> onSetting,
  required Future<String?> Function() onExport,
}) {
  var v = view;
  var s = setting;
  final all = view.tagPulses;
  final logAll = view.flight.read.records;
  double lo(Iterable<double> xs) => xs.where((x) => x.isFinite).fold(double.infinity, math.min);
  double hi(Iterable<double> xs) => xs.where((x) => x.isFinite).fold(-double.infinity, math.max);
  final tMin = lo(all.map((r) => r.startTimeSeconds));
  final tMax = hi(all.map((r) => r.startTimeSeconds));
  final aMin = lo(all.map((r) => r.altRel)).floorToDouble();
  final aMax = hi(all.map((r) => r.altRel)).ceilToDouble();
  final first = lo(logAll.map((r) => r.startTimeSeconds));
  String? cruiseNote;
  String? exportNote;

  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => StatefulBuilder(builder: (context, setSheet) {
      final theme = Theme.of(context);
      final small = theme.textTheme.bodySmall;
      final kept = v.pulses.length;
      final canBound = all.length >= 2 && tMax > tMin;
      final tr = v.timeRange ?? (tMin, tMax);
      final ar = v.altRange ?? (aMin, aMax);
      void setView(FlightView nv) {
        setSheet(() => v = nv);
        onView(nv);
      }

      void setSetting(SignalMapSetting ns) {
        setSheet(() => s = ns);
        onSetting(ns);
      }

      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            key: const ValueKey('signal-map-sheet'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Signal map · tag ${v.tag}', style: theme.textTheme.titleMedium),
              Text('$kept of ${all.length} pulses kept', key: const ValueKey('kept-count'),
                  style: small),
              SwitchListTile(
                key: const ValueKey('signal-map-show'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('Show the signal map'),
                subtitle: const Text('Signal strength between the pulses, '
                    'and where it was strongest'),
                value: s.show,
                onChanged: (x) => setSetting(s.copyWith(show: x)),
              ),
              Text('Hide more than ${s.floorDb.round()} dB below the peak',
                  style: theme.textTheme.bodyMedium),
              Slider(
                key: const ValueKey('signal-floor'),
                min: 3,
                max: 30,
                divisions: 27,
                value: s.floorDb.clamp(3, 30),
                label: '${s.floorDb.round()} dB',
                onChanged: s.show ? (x) => setSheet(() => s = s.copyWith(floorDb: x)) : null,
                onChangeEnd: (x) => setSetting(s.copyWith(floorDb: x)),
              ),
              const Divider(),
              Text('Time', style: theme.textTheme.bodyMedium),
              if (canBound) ...[
                RangeSlider(
                  key: const ValueKey('time-range'),
                  min: tMin,
                  max: tMax,
                  values: RangeValues(tr.$1.clamp(tMin, tMax), tr.$2.clamp(tMin, tMax)),
                  onChanged: (x) => setSheet(() => v = v.copyWith(timeRange: (x.start, x.end))),
                  onChangeEnd: (x) => setView(v.copyWith(timeRange: (x.start, x.end))),
                ),
                Text('${timeLabel(tr.$1, first)}  to  ${timeLabel(tr.$2, first)}',
                    key: const ValueKey('time-range-label'), style: small),
              ],
              const SizedBox(height: 8),
              Text('Altitude above launch', style: theme.textTheme.bodyMedium),
              if (aMax > aMin) ...[
                RangeSlider(
                  key: const ValueKey('alt-range'),
                  min: aMin,
                  max: aMax,
                  values: RangeValues(ar.$1.clamp(aMin, aMax), ar.$2.clamp(aMin, aMax)),
                  onChanged: (x) => setSheet(() => v = v.copyWith(altRange: (x.start, x.end))),
                  onChangeEnd: (x) => setView(v.copyWith(altRange: (x.start, x.end))),
                ),
                Text('${ar.$1.toStringAsFixed(1)} m  to  ${ar.$2.toStringAsFixed(1)} m',
                    key: const ValueKey('alt-range-label'), style: small),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: const ValueKey('cruise-only'),
                      onPressed: () {
                        final w = cruiseWindow(
                          [for (final r in logAll) r.startTimeSeconds],
                          [for (final r in logAll) r.altRel],
                          bandM: s.cruiseBandM,
                        );
                        if (w == null) {
                          setSheet(() => cruiseNote =
                              'No altitudes in this log to find a cruise from.');
                          return;
                        }
                        cruiseNote = 'Cruise ${w.median.toStringAsFixed(1)} m '
                            '(the median), ± ${s.cruiseBandM.round()} m.';
                        setView(v.copyWith(timeRange: w.time, altRange: w.alt));
                      },
                      child: const Text('Cruise only'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextButton(
                      key: const ValueKey('bounds-reset'),
                      onPressed: v.bounded
                          ? () {
                              cruiseNote = null;
                              setView(v.copyWith(clearBounds: true));
                            }
                          : null,
                      child: const Text('Whole log'),
                    ),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  cruiseNote ??
                      'Cruise only keeps the time the drone held its cruising '
                          'altitude (the median, ± the band), cutting the takeoff '
                          'and landing. For constant-altitude flights; not for '
                          'terrain following.',
                  style: small,
                ),
              ),
              Row(
                children: [
                  Expanded(
                      child: Text('Cruise band ± ${s.cruiseBandM.round()} m',
                          style: theme.textTheme.bodyMedium)),
                  IconButton(
                    key: const ValueKey('cruise-band-less'),
                    tooltip: 'Narrower band',
                    icon: const Icon(Icons.remove),
                    onPressed: s.cruiseBandM > 1
                        ? () => setSetting(s.copyWith(cruiseBandM: s.cruiseBandM - 1))
                        : null,
                  ),
                  IconButton(
                    key: const ValueKey('cruise-band-more'),
                    tooltip: 'Wider band',
                    icon: const Icon(Icons.add),
                    onPressed: s.cruiseBandM < 30
                        ? () => setSetting(s.copyWith(cruiseBandM: s.cruiseBandM + 1))
                        : null,
                  ),
                ],
              ),
              const Divider(),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: FilledButton.icon(
                  key: const ValueKey('export-kmz'),
                  icon: const Icon(Icons.public),
                  label: const Text('Export for Google Earth'),
                  onPressed: () async {
                    final where = await onExport();
                    if (where != null) {
                      setSheet(() => exportNote = 'Saved to $where.');
                    }
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  exportNote ??
                      'A KMZ of what the map shows: the signal map and its '
                          'contour lines, the pulses kept, the strongest signal '
                          'and lobes, and the flight path, bearings and estimate '
                          'when they are on.',
                  key: const ValueKey('export-note'),
                  style: small,
                ),
              ),
            ],
          ),
        ),
      );
    }),
  );
}
