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
import 'package:shared_preferences/shared_preferences.dart';

import '../logs/bearing_layers.dart' show InfoCard;
import '../../localization/coordinate_projection.dart' show GeoPoint;
import '../logs/flight_layers.dart';
import '../map/services/geo_math.dart' show destinationPoint;
import '../map/widgets/map_glass.dart';
import 'png.dart';
import 'surface.dart';

/// What of the signal map is shown.
class SignalMapSetting {
  const SignalMapSetting({
    this.show = false,
    this.floorDb = defaultFloorDb,
    this.cruiseBandM = 5.0,
    this.smooth = defaultSmooth,
    this.gridResM,
  });

  /// The settings menu (Michael, 2026-12-19: not a hard need, behind a
  /// settings menu): the moving mean in pulses (0 or 1 for none), and a
  /// grid spacing in metres in place of the rule (null for the rule). The
  /// Python's smooth and grid_res; defaults unchanged.
  final int smooth;
  final double? gridResM;

  static const _smoothKey = 'map_smooth', _gridKey = 'map_grid_res';

  /// The settings menu's two values, kept between runs.
  static Future<SignalMapSetting> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      return SignalMapSetting(
        smooth: p.getInt(_smoothKey) ?? defaultSmooth,
        gridResM: p.getDouble(_gridKey),
      );
    } catch (_) {
      return const SignalMapSetting();
    }
  }

  Future<void> saveMenu() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setInt(_smoothKey, smooth);
      if (gridResM == null) {
        await p.remove(_gridKey);
      } else {
        await p.setDouble(_gridKey, gridResM!);
      }
    } catch (_) {}
  }

  /// Off until somebody turns it on.
  final bool show;

  /// The signal floor: cells more than this below the peak are not drawn.
  final double floorDb;

  /// Cruise only's band around the median altitude, metres either side.
  final double cruiseBandM;

  SignalMapSetting copyWith({
    bool? show,
    double? floorDb,
    double? cruiseBandM,
    int? smooth,
    double? gridResM,
    bool ruleSpacing = false,
  }) =>
      SignalMapSetting(
        show: show ?? this.show,
        floorDb: floorDb ?? this.floorDb,
        cruiseBandM: cruiseBandM ?? this.cruiseBandM,
        smooth: smooth ?? this.smooth,
        gridResM: ruleSpacing ? null : gridResM ?? this.gridResM,
      );
}

/// The signal map for [view], computed off the UI thread.
Future<SignalMap> computeSignalMap(FlightView view,
    [SignalMapSetting setting = const SignalMapSetting()]) {
  final records = view.flight.read.pythonRecords;
  final sel = view.selection;
  final property = view.colorBy;
  final smooth = setting.smooth, gridRes = setting.gridResM;
  return Isolate.run(() => buildSignalMap(records, sel,
      property: property, smooth: smooth, gridRes: gridRes));
}

/// The settings menu: smoothing and grid spacing. Returns the new setting,
/// or null when nothing changed.
Future<SignalMapSetting?> showMapSettings(BuildContext context, SignalMapSetting s) {
  var smooth = s.smooth;
  double? grid = s.gridResM;
  return showDialog<SignalMapSetting>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, set) {
        final small = Theme.of(context).textTheme.bodySmall;
        return AlertDialog(
          key: const ValueKey('map-settings'),
          title: const Text('Signal map settings'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Smoothing: ${smooth <= 1 ? 'none' : '$smooth pulses'}'),
              Slider(
                key: const ValueKey('map-settings-smooth'),
                min: 0,
                max: 10,
                divisions: 10,
                value: smooth.toDouble(),
                onChanged: (x) => set(() => smooth = x.round()),
              ),
              Text('A moving mean of the signal strength along the flight, as '
                  'the old plotter\'s Smoothing. Default 6.', style: small),
              const SizedBox(height: 12),
              Row(children: [
                const Expanded(child: Text('Grid spacing from the flight')),
                Switch(
                  key: const ValueKey('map-settings-rule'),
                  value: grid == null,
                  onChanged: (x) => set(() => grid = x ? null : 5),
                ),
              ]),
              if (grid != null) ...[
                Text('Grid spacing: ${grid!.round()} m'),
                Slider(
                  key: const ValueKey('map-settings-grid'),
                  min: 1,
                  max: 50,
                  divisions: 49,
                  value: grid!.clamp(1, 50),
                  onChanged: (x) => set(() => grid = x.roundToDouble()),
                ),
              ],
              Text('From the flight: half the distance between pulses, kept '
                  'between 60 and 300 cells across (the default).',
                  style: small),
            ],
          ),
          actions: [
            TextButton(
              key: const ValueKey('map-settings-defaults'),
              onPressed: () => set(() {
                smooth = defaultSmooth;
                grid = null;
              }),
              child: const Text('Defaults'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const ValueKey('map-settings-done'),
              onPressed: () => Navigator.of(context).pop(
                  s.copyWith(smooth: smooth, gridResM: grid, ruleSpacing: grid == null)),
              child: const Text('Done'),
            ),
          ],
        );
      },
    ),
  );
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
/// moving the floor only hides cells and never recolors them. Colored by
/// another property, the whole flown area is drawn: the floor is a signal
/// strength level and means nothing for time or altitude.
Uint8List surfacePng(SignalMap m, double floorDb) {
  final g = m.displayGrid!;
  final f = signalFloor(g, m.property == PulseProperty.snr ? floorDb : null);
  final range = m.displayRange;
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
  final g = m.displayGrid!;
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

/// The surface-slope bearing's colour: teal, apart from the on-board
/// bearings' orange.
const slopeColor = Color(0xFF14B8A6);

/// The surface-slope bearing's ray: from the middle of the selection along
/// the signal map's uphill direction (analysis.estimate_bearing), 2 km.
List<(double, double)>? slopeRay(SignalMap m, {double meters = 2000}) {
  final a = m.anchor;
  if (a == null || !m.bearing.deg.isFinite) return null;
  final end = destinationPoint(GeoPoint(a.$1, a.$2), m.bearing.deg, meters);
  return [a, (end.latitude, end.longitude)];
}

String slopeDescription(SignalMap m) =>
    '${m.bearing.deg.toStringAsFixed(1)}° true, confidence '
    '${m.bearing.confidence.toStringAsFixed(2)}, spread '
    '±${m.bearing.spreadDeg.round()}°. Experimental: the signal map\'s uphill '
    'direction, which steep terrain near the drone can mislead.';

/// The ray, dashed, with a tap target at its start.
List<Widget> slopeLayers(SignalMap m, {required VoidCallback onTap}) {
  final ray = slopeRay(m);
  if (ray == null) return const [];
  final pts = [for (final p in ray) LatLng(p.$1, p.$2)];
  return [
    IgnorePointer(
      child: PolylineLayer(
        key: const ValueKey('surface-slope-ray'),
        polylines: [
          Polyline(
            points: pts,
            color: slopeColor,
            strokeWidth: 3,
            pattern: StrokePattern.dashed(segments: const [14, 8]),
            borderColor: Colors.black.withValues(alpha: 0.4),
            borderStrokeWidth: 1,
          ),
        ],
      ),
    ),
    MarkerLayer(
      key: const ValueKey('surface-slope-origin'),
      markers: [
        Marker(
          point: pts.first,
          width: 22,
          height: 22,
          child: GestureDetector(
            onTap: onTap,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: slopeColor,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
              ),
            ),
          ),
        ),
      ],
    ),
  ];
}

InfoCard slopeCard(SignalMap m, int tag, {required VoidCallback onClose}) => InfoCard(
      key: const ValueKey('slope-card'),
      title: 'Surface-slope bearing (experimental) · tag $tag',
      lines: [
        '${m.bearing.deg.toStringAsFixed(1)}° true from the middle of the selection',
        'Confidence ${m.bearing.confidence.toStringAsFixed(2)} · '
            'spread ±${m.bearing.spreadDeg.round()}°',
      ],
      note: 'From the slope of the signal map. Experimental: wrong where steep '
          'terrain near the drone shapes the signal. Not an on-board bearing.',
      copyText: '${m.bearing.deg.toStringAsFixed(1)} deg true',
      onClose: onClose,
    );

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

/// **The Signal map panel**, docked at the bottom of the map so the pulses
/// stay in view while the handles move (Michael, 2026-12-19: the sheet
/// covered them). In TriTrack's glass, collapsible to one line. The pulses
/// follow the time and altitude handles as they move ([onView] with
/// `live: true`); the signal map is recomputed when a handle is let go.
class SignalPanel extends StatefulWidget {
  const SignalPanel({
    super.key,
    required this.view,
    required this.setting,
    required this.onView,
    required this.onSetting,
    required this.onExport,
    required this.onClose,
  });

  final FlightView view;
  final SignalMapSetting setting;
  final void Function(FlightView view, {required bool live}) onView;
  final ValueChanged<SignalMapSetting> onSetting;
  final Future<String?> Function() onExport;
  final VoidCallback onClose;

  @override
  State<SignalPanel> createState() => _SignalPanelState();
}

class _SignalPanelState extends State<SignalPanel> {
  bool _collapsed = false;
  double? _floorDragging;
  String? _cruiseNote;
  String? _exportNote;

  static double _lo(Iterable<double> xs) =>
      xs.where((x) => x.isFinite).fold(double.infinity, math.min);
  static double _hi(Iterable<double> xs) =>
      xs.where((x) => x.isFinite).fold(-double.infinity, math.max);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
      builder: (context, box) => _build(context, box.maxWidth < 500));

  Widget _build(BuildContext context, bool compact) {
    final v = widget.view;
    final s = widget.setting;
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final all = v.tagPulses;
    final logAll = v.flight.read.records;
    final tMin = _lo(all.map((r) => r.startTimeSeconds));
    final tMax = _hi(all.map((r) => r.startTimeSeconds));
    final aMin = _lo(all.map((r) => r.altRel)).floorToDouble();
    final aMax = _hi(all.map((r) => r.altRel)).ceilToDouble();
    final first = _lo(logAll.map((r) => r.startTimeSeconds));
    final sMin = _lo(all.map((r) => r.snr)).floorToDouble();
    final sMax = _hi(all.map((r) => r.snr)).ceilToDouble();
    final sr = v.snrBounds ?? (sMin, sMax);
    final canBound = all.length >= 2 && tMax > tMin;
    final tr = v.timeRange ?? (tMin, tMax);
    final ar = v.altRange ?? (aMin, aMax);
    final floor = _floorDragging ?? s.floorDb;
    // A phone held upright ([compact]): shorter readouts, so the sliders
    // keep their room.
    final valueWidth = compact ? 100.0 : 150.0;
    String hm(double t) => _clock(t).substring(0, 5);

    Widget label(String text) => Text(text, style: theme.textTheme.labelMedium);
    const dense = SliderThemeData(
      trackHeight: 3,
      overlayShape: RoundSliderOverlayShape(overlayRadius: 14),
      rangeThumbShape: RoundRangeSliderThumbShape(enabledThumbRadius: 8),
      thumbShape: RoundSliderThumbShape(enabledThumbRadius: 8),
    );

    final header = Row(
      children: [
        Expanded(
          child: Text.rich(
            TextSpan(children: [
              TextSpan(
                  text: 'Signal map · tag ${v.tag}   ',
                  style: const TextStyle(fontWeight: FontWeight.w800)),
              TextSpan(text: '${v.pulses.length} of ${all.length} pulses kept'),
            ]),
            key: const ValueKey('kept-count'),
            style: theme.textTheme.bodyMedium,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        IconButton(
          key: const ValueKey('signal-panel-settings'),
          tooltip: 'Smoothing and grid spacing',
          icon: const Icon(Icons.settings_outlined),
          onPressed: () async {
            final n = await showMapSettings(context, s);
            if (n != null) {
              await n.saveMenu();
              widget.onSetting(n);
            }
          },
        ),
        Switch(
          key: const ValueKey('signal-map-show'),
          value: s.show,
          onChanged: (x) => widget.onSetting(s.copyWith(show: x)),
        ),
        IconButton(
          key: const ValueKey('signal-panel-collapse'),
          tooltip: _collapsed ? 'Show the controls' : 'Hide the controls',
          icon: Icon(_collapsed ? Icons.expand_less : Icons.expand_more),
          onPressed: () => setState(() => _collapsed = !_collapsed),
        ),
        IconButton(
          key: const ValueKey('signal-panel-close'),
          tooltip: 'Close',
          icon: const Icon(Icons.close),
          onPressed: widget.onClose,
        ),
      ],
    );

    final body = <Widget>[
      Row(children: [
        SizedBox(width: 60, child: label('Floor')),
        Expanded(
          child: SliderTheme(
            data: dense,
            child: Slider(
              key: const ValueKey('signal-floor'),
              min: 3,
              max: 30,
              divisions: 27,
              value: floor.clamp(3, 30),
              label: '${floor.round()} dB',
              onChanged: s.show ? (x) => setState(() => _floorDragging = x) : null,
              onChangeEnd: (x) {
                setState(() => _floorDragging = null);
                widget.onSetting(s.copyWith(floorDb: x));
              },
            ),
          ),
        ),
        SizedBox(
            width: valueWidth,
            child: Text(compact ? '${floor.round()} dB' : '${floor.round()} dB below the peak',
                style: small)),
      ]),
      if (canBound)
        Row(children: [
          SizedBox(width: 60, child: label('Time')),
          Expanded(
            child: SliderTheme(
              data: dense,
              child: RangeSlider(
                key: const ValueKey('time-range'),
                min: tMin,
                max: tMax,
                values: RangeValues(tr.$1.clamp(tMin, tMax), tr.$2.clamp(tMin, tMax)),
                onChanged: (x) =>
                    widget.onView(v.copyWith(timeRange: (x.start, x.end)), live: true),
                onChangeEnd: (x) =>
                    widget.onView(v.copyWith(timeRange: (x.start, x.end)), live: false),
              ),
            ),
          ),
          SizedBox(
            width: valueWidth,
            child: Text(
                compact
                    ? '${hm(tr.$1)}–${hm(tr.$2)}\n'
                        '${((tr.$1 - first) / 60).toStringAsFixed(1)}–'
                        '${((tr.$2 - first) / 60).toStringAsFixed(1)} min'
                    : '${_clock(tr.$1)} – ${_clock(tr.$2)}\n'
                        '${((tr.$1 - first) / 60).toStringAsFixed(1)} – '
                        '${((tr.$2 - first) / 60).toStringAsFixed(1)} min',
                key: const ValueKey('time-range-label'),
                style: small),
          ),
        ]),
      if (aMax > aMin)
        Row(children: [
          SizedBox(width: 60, child: label('Altitude')),
          Expanded(
            child: SliderTheme(
              data: dense,
              child: RangeSlider(
                key: const ValueKey('alt-range'),
                min: aMin,
                max: aMax,
                values: RangeValues(ar.$1.clamp(aMin, aMax), ar.$2.clamp(aMin, aMax)),
                onChanged: (x) =>
                    widget.onView(v.copyWith(altRange: (x.start, x.end)), live: true),
                onChangeEnd: (x) =>
                    widget.onView(v.copyWith(altRange: (x.start, x.end)), live: false),
              ),
            ),
          ),
          SizedBox(
            width: valueWidth,
            child: Text(
                compact
                    ? '${ar.$1.round()} – ${ar.$2.round()} m'
                    : '${ar.$1.toStringAsFixed(1)} – ${ar.$2.toStringAsFixed(1)} m\nabove launch',
                key: const ValueKey('alt-range-label'),
                style: small),
          ),
        ]),
      if (sMax > sMin)
        Row(children: [
          SizedBox(width: 60, child: label('Signal')),
          Expanded(
            child: SliderTheme(
              data: dense,
              child: RangeSlider(
                key: const ValueKey('snr-range'),
                min: sMin,
                max: sMax,
                values: RangeValues(sr.$1.clamp(sMin, sMax), sr.$2.clamp(sMin, sMax)),
                onChanged: (x) =>
                    widget.onView(v.copyWith(snrBounds: (x.start, x.end)), live: true),
                onChangeEnd: (x) =>
                    widget.onView(v.copyWith(snrBounds: (x.start, x.end)), live: false),
              ),
            ),
          ),
          SizedBox(
            width: valueWidth,
            child: Text(
                compact
                    ? '${sr.$1.round()}–${sr.$2.round()} dB'
                    : '${sr.$1.toStringAsFixed(1)} – ${sr.$2.toStringAsFixed(1)} dB\n'
                        'removes pulses',
                key: const ValueKey('snr-range-label'),
                style: small),
          ),
        ]),
      Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        runSpacing: 4,
        children: [
          OutlinedButton(
            key: const ValueKey('cruise-only'),
            onPressed: () {
              final w = cruiseWindow(
                [for (final r in logAll) r.startTimeSeconds],
                [for (final r in logAll) r.altRel],
                bandM: s.cruiseBandM,
              );
              if (w == null) {
                setState(() => _cruiseNote = 'No altitudes in this log to find a cruise from.');
                return;
              }
              setState(() => _cruiseNote = 'Cruise ${w.median.toStringAsFixed(1)} m '
                  '(the median), ± ${s.cruiseBandM.round()} m.');
              widget.onView(v.copyWith(timeRange: w.time, altRange: w.alt), live: false);
            },
            child: const Text('Cruise only'),
          ),
          IconButton(
            key: const ValueKey('cruise-band-less'),
            tooltip: 'Narrower band',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.remove),
            onPressed: s.cruiseBandM > 1
                ? () => widget.onSetting(s.copyWith(cruiseBandM: s.cruiseBandM - 1))
                : null,
          ),
          Text('± ${s.cruiseBandM.round()} m', style: small),
          IconButton(
            key: const ValueKey('cruise-band-more'),
            tooltip: 'Wider band',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.add),
            onPressed: s.cruiseBandM < 30
                ? () => widget.onSetting(s.copyWith(cruiseBandM: s.cruiseBandM + 1))
                : null,
          ),
          TextButton(
            key: const ValueKey('bounds-reset'),
            onPressed: v.bounded
                ? () {
                    setState(() => _cruiseNote = null);
                    widget.onView(v.copyWith(clearBounds: true), live: false);
                  }
                : null,
            child: const Text('Whole log'),
          ),
          FilledButton.icon(
            key: const ValueKey('export-kmz'),
            icon: const Icon(Icons.public, size: 18),
            label: const Text('Google Earth'),
            onPressed: () async {
              final where = await widget.onExport();
              if (where != null && mounted) {
                setState(() => _exportNote = 'Saved to $where.');
              }
            },
          ),
        ],
      ),
      Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(
          _exportNote ??
              _cruiseNote ??
              'Signal removes pulses outside its range; Floor only hides map '
                  'cells. Cruise only keeps the time the drone held its median '
                  'altitude, ± the band, cutting takeoff and landing: for '
                  'constant-altitude flights, not terrain following.',
          key: const ValueKey('export-note'),
          style: small,
        ),
      ),
    ];

    return MapGlassPill(
      key: const ValueKey('signal-panel'),
      radius: 14,
      padding: const EdgeInsets.fromLTRB(12, 2, 2, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          if (!_collapsed)
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: body,
              ),
            ),
        ],
      ),
    );
  }
}
