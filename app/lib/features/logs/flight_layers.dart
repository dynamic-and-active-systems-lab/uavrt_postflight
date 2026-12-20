import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme/new_look.dart';
import '../analysis/surface.dart' show PulseProperty, PulseSelection;
import '../map/widgets/map_glass.dart';
import 'flight_folder.dart';
import 'flights_screen.dart';
import 'pulse_log_reader.dart';
import 'tlog_reader.dart';

/// The drone's flight path for one pulse log, from the telemetry log
/// TagTracker paired with it, or why there is none.
///
/// TagTracker (since commit 6cdec8e58, 2026-11-28) copies each connection's
/// `.tlog` into the session folder and names it in every pulse log's sidecar
/// (`Pulse-<timestamp>.json`, `telemetry_file`), with the run's `start_utc`
/// and `stop_utc`. The path drawn is the telemetry from that start to that
/// stop. Both times and the telemetry's own are the controller's clock; the
/// Pi's clock is not involved. Display only: the pulses keep their own
/// positions.
class TelemetryPath {
  const TelemetryPath({
    required this.points,
    required this.file,
    this.why,
    this.bearings = const [],
    this.relAlts = const [],
  });

  /// Height above launch at each of [points], metres (PX4's relative
  /// altitude), for the Google Earth export.
  final List<double> relAlts;

  /// The drone's on-board bearings in the whole telemetry log (the session,
  /// which may hold several flights), from its BEARING_RESULT messages.
  final List<TlogBearing> bearings;

  /// The path, thinned for drawing; empty when there is none.
  final List<LatLng> points;

  /// The telemetry log's name, when one was used.
  final String? file;

  /// Why there is no path, when there is none.
  final String? why;

  bool get hasPath => points.length >= 2;

  /// Finds and reads the telemetry log for [log] in [folder].
  static Future<TelemetryPath> forLog(FlightFolder folder, File log) async {
    final sidecar = FlightFolder.sidecarOf(log);
    if (sidecar == null) {
      return const TelemetryPath(
          points: [], file: null, why: 'no sidecar names a telemetry log');
    }
    final name = sidecar['telemetry_file'];
    if (name is! String || name.isEmpty) {
      return const TelemetryPath(
          points: [], file: null, why: 'TagTracker had not paired a telemetry log');
    }
    final tlog = File('${folder.directory.path}/$name');
    if (!tlog.existsSync()) {
      return TelemetryPath(
          points: const [], file: name, why: '$name is not in the folder');
    }
    DateTime? time(Object? v) => v is String ? DateTime.tryParse(v) : null;
    final vehicle = sidecar['vehicle_id'];
    try {
      final track = await TlogReader.readFile(tlog,
          vehicleId: vehicle is int ? vehicle : null);
      final pts = track.window(
        start: time(sidecar['start_utc']),
        stop: time(sidecar['stop_utc']),
      );
      if (pts.length < 2) {
        return TelemetryPath(
            points: const [],
            file: name,
            why: '$name has no positions while this log ran',
            bearings: track.bearings);
      }
      return TelemetryPath(
          points: [for (final p in pts) LatLng(p.lat, p.lon)],
          relAlts: [for (final p in pts) p.relAltM],
          file: name,
          bearings: track.bearings);
    } on FileSystemException catch (e) {
      return TelemetryPath(
          points: const [], file: name, why: 'could not read $name: ${e.message}');
    }
  }
}

/// Whether the flight path is drawn: the person's choice, kept between runs.
abstract final class FlightPathSetting {
  static const _key = 'show_flight_path';

  static Future<bool> load() async {
    try {
      return (await SharedPreferences.getInstance()).getBool(_key) ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<void> save(bool show) async {
    try {
      await (await SharedPreferences.getInstance()).setBool(_key, show);
    } catch (_) {
      // Not kept this time; the switch still works.
    }
  }
}

/// What of an opened flight the map shows: one tag, and confirmed pulses
/// only unless the person asks for all.
class FlightView {
  const FlightView({
    required this.flight,
    required this.tag,
    this.confirmedOnly = true,
    this.showPath = true,
    this.telemetry,
    this.rotations = const [],
    this.timeRange,
    this.altRange,
    this.snrBounds,
    this.colorBy = PulseProperty.snr,
  });

  /// The signal strength bounds, dB (inclusive; null for none).
  final (double, double)? snrBounds;

  /// What the pulses (and the signal map) are colored by.
  final PulseProperty colorBy;

  /// The log's first row's time, which Time is counted from.
  double get t0 => flight.read.pythonRecords.isEmpty
      ? 0
      : flight.read.pythonRecords.first.startTimeSeconds;

  /// [r]'s value of [colorBy].
  double colorValue(PulseRecord r) => colorBy.of(r, t0);

  /// The range of [colorBy] over the drawn pulses, for colors and legend.
  ({double min, double max})? get colorRange {
    var lo = double.infinity, hi = double.negativeInfinity;
    for (final r in pulses) {
      final v = colorValue(r);
      if (!v.isFinite) continue;
      lo = math.min(lo, v);
      hi = math.max(hi, v);
    }
    return lo.isFinite ? (min: lo, max: hi) : null;
  }

  /// The time and altitude bounds the person set (inclusive; null for
  /// none), in the log's start_time_seconds and metres above launch.
  /// Pulses outside them are not drawn and not in the signal map.
  final (double, double)? timeRange;
  final (double, double)? altRange;

  /// The pulses kept, as the signal map selects them.
  PulseSelection get selection => PulseSelection(
        tagId: tag.toDouble(),
        confirmedOnly: confirmedOnly,
        timeRange: timeRange,
        altRange: altRange,
        snrRange: snrBounds,
      );

  bool get bounded => timeRange != null || altRange != null || snrBounds != null;

  /// The folder's rotation logs, read: one list of pulses per rotation.
  final List<List<PulseRecord>> rotations;

  /// The drone's on-board bearings for the session, all tags.
  List<TlogBearing> get bearings => telemetry?.bearings ?? const [];

  final OpenedFlight flight;
  final int tag;
  final bool confirmedOnly;

  /// Whether the flight path is drawn. The pulses are drawn either way.
  final bool showPath;

  /// The drone's path from its telemetry log, once read; null before.
  final TelemetryPath? telemetry;

  FlightView copyWith({
    int? tag,
    bool? confirmedOnly,
    bool? showPath,
    TelemetryPath? telemetry,
    List<List<PulseRecord>>? rotations,
    (double, double)? timeRange,
    (double, double)? altRange,
    (double, double)? snrBounds,
    bool clearBounds = false,
    PulseProperty? colorBy,
  }) =>
      FlightView(
        flight: flight,
        tag: tag ?? this.tag,
        confirmedOnly: confirmedOnly ?? this.confirmedOnly,
        showPath: showPath ?? this.showPath,
        telemetry: telemetry ?? this.telemetry,
        rotations: rotations ?? this.rotations,
        timeRange: clearBounds ? null : timeRange ?? this.timeRange,
        altRange: clearBounds ? null : altRange ?? this.altRange,
        snrBounds: clearBounds ? null : snrBounds ?? this.snrBounds,
        colorBy: colorBy ?? this.colorBy,
      );

  /// Where the aircraft was by the pulse log: every pulse of every tag in
  /// time order. Pulse rows carry their own position (handoff section 5).
  List<LatLng> get pulseTrack => [
        for (final r in flight.read.records) LatLng(r.lat, r.lon),
      ];

  /// Whether the path drawn is the telemetry's.
  bool get pathIsTelemetry => telemetry?.hasPath ?? false;

  /// The flight path drawn: the telemetry's when there is one, otherwise
  /// the pulse positions joined up.
  List<LatLng> get track =>
      pathIsTelemetry ? telemetry!.points : pulseTrack;

  /// Height above launch along [track], metres.
  List<double> get trackAlts => pathIsTelemetry
      ? telemetry!.relAlts
      : [for (final r in flight.read.records) r.altRel];

  /// What the map's legend says about the path: short (Michael,
  /// 2026-12-20: the long reason took up the screen).
  String get pathLabel {
    if (pathIsTelemetry) return 'Flight path from ${telemetry!.file}';
    final t = telemetry;
    if (t == null || t.why == null) return 'Flight path from pulses';
    if (t.file == null) return 'Flight path from pulses (no log file)';
    return 'Flight path from pulses (log file not usable)';
  }

  /// The longer reason, for the flight sheet.
  String get pathDetail {
    final why = telemetry?.why;
    return why == null || pathIsTelemetry ? pathLabel : '$pathLabel: $why';
  }

  /// [tag]'s pulses, confirmed only when [confirmedOnly], before the time
  /// and altitude bounds: what the bounds' sliders range over.
  List<PulseRecord> get tagPulses => [
        for (final r in flight.read.records)
          if (r.tagId.round() == tag && (!confirmedOnly || r.confirmed)) r,
      ];

  /// The pulses drawn: [tagPulses] inside the time and altitude bounds.
  List<PulseRecord> get pulses {
    final sel = selection;
    return [
      for (final r in tagPulses)
        if (sel.keeps(r)) r,
    ];
  }

  /// The signal strength range of [pulses], for the colors and the legend.
  ({double min, double max})? get snrRange {
    final p = pulses;
    if (p.isEmpty) return null;
    var lo = double.infinity, hi = double.negativeInfinity;
    for (final r in p) {
      lo = math.min(lo, r.snr);
      hi = math.max(hi, r.snr);
    }
    return (min: lo, max: hi);
  }

  /// The first tag of a newly opened flight: the one with the most pulses.
  static int defaultTag(PulseLogRead read) {
    final counts = <int, int>{};
    for (final r in read.records) {
      counts[r.tagId.round()] = (counts[r.tagId.round()] ?? 0) + 1;
    }
    final tags = counts.keys.toList()..sort();
    return tags.reduce((a, b) => counts[b]! > counts[a]! ? b : a);
  }
}

/// Viridis, five stops: dark blue for the weakest pulse, yellow for the
/// strongest. Readable over satellite imagery and by most color-blind
/// readers.
const _ramp = [
  Color(0xFF440154),
  Color(0xFF3B528B),
  Color(0xFF21918C),
  Color(0xFF5EC962),
  Color(0xFFFDE725),
];

/// The color of [snr] within [range].
Color snrColor(double snr, ({double min, double max}) range) {
  final span = range.max - range.min;
  final t = span <= 0 ? 1.0 : ((snr - range.min) / span).clamp(0.0, 1.0);
  final x = t * (_ramp.length - 1);
  final i = x.floor().clamp(0, _ramp.length - 2);
  return Color.lerp(_ramp[i], _ramp[i + 1], x - i)!;
}

/// The flight's layers, for a `FlutterMap`'s children: the track, then the
/// pulses on it, strongest drawn last so it is never hidden.
/// The telemetry path's color: TriTrack's navigation-line blue
/// (`DesignTokens.navigationLineDark`), apart from every pulse color.
const telemetryPathColor = Color(0xFF38BDF8);

/// [colorRange] overrides the pulses' own range, so they share the signal
/// map's colors when it is drawn.
List<Widget> flightLayers(FlightView view,
    {({double min, double max})? colorRange}) {
  final range = colorRange ?? view.colorRange;
  // Highest value drawn last, so it is never hidden; no value, first.
  double key(PulseRecord r) {
    final v = view.colorValue(r);
    return v.isFinite ? v : double.negativeInfinity;
  }

  final pulses = [...view.pulses]..sort((a, b) => key(a).compareTo(key(b)));
  return [
    if (view.showPath)
      PolylineLayer(
        key: ValueKey(
            view.pathIsTelemetry ? 'flight-path-telemetry' : 'flight-track'),
        polylines: [
          Polyline(
            points: view.track,
            color: view.pathIsTelemetry
                ? telemetryPathColor
                : Colors.white.withValues(alpha: 0.85),
            strokeWidth: view.pathIsTelemetry ? 3 : 2,
            borderColor: Colors.black.withValues(alpha: 0.5),
            borderStrokeWidth: 1,
          ),
        ],
      ),
    if (range != null)
      CircleLayer(
        key: const ValueKey('flight-pulses'),
        circles: [
          for (final r in pulses)
            CircleMarker(
              point: LatLng(r.lat, r.lon),
              radius: 5,
              color: view.colorValue(r).isFinite
                  ? snrColor(view.colorValue(r), range)
                  : Colors.grey,
              borderColor: Colors.black.withValues(alpha: 0.6),
              borderStrokeWidth: 1,
            ),
        ],
      ),
  ];
}

/// The camera that shows the whole track and where each of the tag's
/// on-board bearings was taken: a rotation's pulses all sit at one hover,
/// and the session's other bearings would otherwise open off the map.
CameraFit fitFlight(FlightView view) => CameraFit.coordinates(
      coordinates: [
        ...view.pulseTrack,
        if (view.pathIsTelemetry) ...view.track,
        for (final b in view.bearings)
          if (b.tagId == view.tag && b.hasBearing)
            LatLng(b.position!.lat, b.position!.lon),
      ],
      // 190 at the top clears the tag pill, the legend and the path label.
      padding: const EdgeInsets.fromLTRB(40, 190, 80, 120),
      maxZoom: 18,
    );

/// **The tag control, the first control on the map once a flight is
/// open**: a glass pill like TriTrack's map readouts, naming the tag, how
/// many pulses are drawn, and the flight; a tap opens [showFlightSheet].
class FlightTagPill extends StatelessWidget {
  const FlightTagPill({super.key, required this.view, required this.onTap});

  final FlightView view;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final n = view.pulses.length;
    return Semantics(
      button: true,
      label: 'Choose the tag',
      child: GestureDetector(
        onTap: onTap,
        child: MapGlassPill(
          key: const ValueKey('flight-tag-pill'),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          radius: NewLook.mapTypeSwitchHeight / 2,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Tag ${view.tag}',
                style: const TextStyle(
                  fontSize: NewLook.mapTypeSwitchLabelSize,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  '$n ${view.confirmedOnly ? 'confirmed ' : ''}pulse${n == 1 ? '' : 's'}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: NewLook.mapReadoutTextSize),
                ),
              ),
              const Icon(Icons.arrow_drop_down),
            ],
          ),
        ),
      ),
    );
  }
}

/// The signal strength legend: the ramp from the weakest drawn pulse to the
/// strongest, in the glass of the map's other readouts.
class SnrLegend extends StatelessWidget {
  const SnrLegend({super.key, required this.range, this.property = PulseProperty.snr});

  final ({double min, double max}) range;
  final PulseProperty property;

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(fontSize: NewLook.mapReadoutTextSize);
    return IgnorePointer(
      child: MapGlassPill(
        key: const ValueKey('flight-snr-legend'),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (property != PulseProperty.snr) ...[
              Text(property.label, style: style.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(width: 6),
            ],
            Text(property.format(range.min), style: style),
            const SizedBox(width: 6),
            Container(
              width: 80,
              height: 10,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(5),
                gradient: const LinearGradient(colors: _ramp),
              ),
            ),
            const SizedBox(width: 6),
            Text(property.format(range.max), style: style),
          ],
        ),
      ),
    );
  }
}

/// A legend: [first] (the color bar) at its own width, and [rest] under
/// it, wrapped to that width (Michael, 2026-12-20: no wider than the
/// color bar).
class LegendColumn extends StatelessWidget {
  const LegendColumn({super.key, required this.first, required this.rest, this.gap = 8});

  final Widget first;
  final List<Widget> rest;
  final double gap;

  @override
  Widget build(BuildContext context) {
    if (rest.isEmpty) return first;
    return IntrinsicWidth(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          first,
          for (final w in rest) ...[SizedBox(height: gap), _NoWidthOfItsOwn(child: w)],
        ],
      ),
    );
  }
}

/// Reports no width of its own when the column asks, so the column is as
/// wide as the color bar and this child wraps to it.
class _NoWidthOfItsOwn extends SingleChildRenderObjectWidget {
  const _NoWidthOfItsOwn({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderNoWidth();
}

class _RenderNoWidth extends RenderProxyBox {
  @override
  double computeMinIntrinsicWidth(double height) => 0;
  @override
  double computeMaxIntrinsicWidth(double height) => 0;
}

/// The sheet behind the tag pill: the flight, its tags with their pulse
/// counts, and whether unconfirmed pulses are drawn too. Returns the new
/// view, or null when nothing changed.
Future<FlightView?> showFlightSheet(BuildContext context, FlightView view) {
  var current = view;
  final counts = <int, ({int all, int confirmed})>{};
  for (final r in view.flight.read.records) {
    final t = r.tagId.round();
    final c = counts[t] ?? (all: 0, confirmed: 0);
    counts[t] = (all: c.all + 1, confirmed: c.confirmed + (r.confirmed ? 1 : 0));
  }
  final tags = counts.keys.toList()..sort();
  final note = view.flight.read.note;
  return showModalBottomSheet<FlightView>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => StatefulBuilder(
      builder: (context, setSheet) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            key: const ValueKey('flight-sheet'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(view.flight.log.name,
                  style: Theme.of(context).textTheme.titleMedium),
              Text(view.flight.folder.name,
                  style: Theme.of(context).textTheme.bodySmall),
              if (note != null) ...[
                const SizedBox(height: 4),
                Text(note, style: Theme.of(context).textTheme.bodySmall),
              ],
              const SizedBox(height: 8),
              RadioGroup<int>(
                groupValue: current.tag,
                onChanged: (t) => setSheet(() => current = current.copyWith(tag: t)),
                child: Column(
                  children: [
                    for (final t in tags)
                      RadioListTile<int>(
                        key: ValueKey('flight-tag-$t'),
                        value: t,
                        dense: true,
                        title: Text('Tag $t'),
                        subtitle: Text('${counts[t]!.all} pulses, '
                            '${counts[t]!.confirmed} confirmed'),
                      ),
                  ],
                ),
              ),
              SwitchListTile(
                key: const ValueKey('flight-show-path'),
                dense: true,
                title: const Text('Show the flight path'),
                subtitle: Text(current.pathDetail),
                value: current.showPath,
                onChanged: (v) =>
                    setSheet(() => current = current.copyWith(showPath: v)),
              ),
              SwitchListTile(
                key: const ValueKey('flight-confirmed-only'),
                dense: true,
                title: const Text('Confirmed pulses only'),
                value: current.confirmedOnly,
                onChanged: (v) =>
                    setSheet(() => current = current.copyWith(confirmedOnly: v)),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: FilledButton(
                  key: const ValueKey('flight-sheet-done'),
                  onPressed: () => Navigator.of(context).pop(current),
                  child: const Text('Show'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Which flight path is on the map, in the glass of the map's readouts:
/// a line in the path's own color and its source.
class FlightPathLabel extends StatelessWidget {
  const FlightPathLabel({super.key, required this.view});

  final FlightView view;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: MapGlassPill(
        key: const ValueKey('flight-path-label'),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 18,
              height: 3,
              color: view.pathIsTelemetry ? telemetryPathColor : Colors.white,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                view.pathLabel,
                softWrap: true,
                style: const TextStyle(fontSize: NewLook.mapReadoutTextSize),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
