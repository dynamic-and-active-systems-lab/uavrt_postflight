import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/location/device_location.dart';
import '../../../core/theme/new_look.dart';
import '../../analysis/kmz.dart' show KmlLine;
import '../../analysis/kmz_export.dart';
import '../../analysis/kmz_save.dart';
import '../../analysis/signal_map_layers.dart';
import '../../../localization/coordinate_projection.dart' show GeoPoint;
import '../services/geo_math.dart' show destinationPoint;
import '../../analysis/surface.dart' show LocalFrame, PulseProperty, SignalMap;
import '../../logs/bearing_layers.dart';
import '../../logs/flight_folder.dart';
import '../../logs/flight_layers.dart';
import '../../logs/pulse_log_reader.dart';
import '../../bearings/bearing_sets.dart';
import '../../bearings/bearings_screen.dart';
import '../../logs/known_tag.dart';
import '../../logs/map_strips.dart';
import '../../logs/log_root.dart';
import '../../../terrain/dem_tile_store.dart';
import '../../logs/rotation_plot.dart';
import '../../logs/tlog_reader.dart';
import '../../logs/flights_screen.dart';
import '../../offline/screens/offline_maps_screen.dart';
import '../models/offline_region.dart';
import '../services/desktop_map_gestures.dart';
import '../services/tile_fetch_health.dart';
import '../services/tile_sources.dart';
import '../state/offline_regions.dart';
import '../widgets/base_map_layers.dart';
import '../widgets/map_furniture.dart';
import '../widgets/map_glass.dart';
import '../widgets/map_ink.dart';
import '../widgets/metre_grid.dart';
import '../widgets/point_card.dart';
import '../widgets/selected_point_pin.dart';

/// The app's main screen for now: an edge-to-edge map laid out the way
/// TriTrack's Map is (TriTrack `lib/features/map/screens/map_screen.dart` at
/// commit 90967b6), with only the controls that make sense before any pulse
/// log is open.
///
/// Written for this app, not copied: TriTrack's screen is tied to its
/// projects, observations, GPS and state management. The placement follows
/// it, every size comes from TriTrack's [NewLook], and every control is one
/// of TriTrack's own widgets (`map_furniture.dart`, `map_glass.dart`):
///
/// - top left: the Terrain / Satellite switch, 6 below the status bar, with
///   the tiles-not-arriving notice and the north arrow (only when the map is
///   turned) in a column under it;
/// - top right: the column of round buttons: Flights, which opens the list
///   of copied TagTracker log folders, and Saved maps, which downloads map
///   areas for use with no connection.
///   TriTrack's Layers, Measure and My Location buttons belong to TriTrack's
///   data or need GPS. Pulse log controls will go here;
/// - bottom: the scale bar at the left, and the map credit on one line under
///   it;
/// - the dark fades at the top and bottom edges, so the status bar and the
///   credit read over any imagery.
///
/// The map is drawn as TriTrack draws it (`BasemapLayers`): Esri's online
/// map while its tiles arrive, and the saved MapTiler map when they do not
/// and a saved area is in view. TriTrack shows USGS's maps online inside the
/// United States; this app uses Esri everywhere, to keep one online provider.
class FieldMapScreen extends StatefulWidget {
  const FieldMapScreen({super.key});

  /// Where the map opens until there is a flight to show: Flagstaff.
  static const initialCenter = LatLng(35.1983, -111.6513);
  static const initialZoom = 13.0;

  @override
  State<FieldMapScreen> createState() => _FieldMapScreenState();
}

class _FieldMapScreenState extends State<FieldMapScreen> with WidgetsBindingObserver {
  final _mapController = MapController();
  TileCategory _category = TileCategory.satellite;
  double _rotation = 0;
  LatLng _center = FieldMapScreen.initialCenter;
  double _zoom = FieldMapScreen.initialZoom;

  /// The flight on the map, or null before one is opened.
  FlightView? _flight;

  /// The long-pressed point, shown with a pin and its card; null when none.
  LatLng? _selected;

  /// The bearing layers shown, the tapped bearing and the estimate on view.
  BearingLayersSetting _layers = const BearingLayersSetting();
  TlogBearing? _selectedBearing;
  BearingEstimate? _estimate;

  /// The signal map: what is shown, the map for the open flight's
  /// selection, its picture, and whether its card is open.
  SignalMapSetting _signalSetting = const SignalMapSetting();
  SignalMap? _signal;
  Uint8List? _surfacePng;
  bool _strongestCard = false;
  bool _slopeCard = false;

  /// The open flight's known tag position (testing), and its card.
  LatLng? _knownTag;
  bool _knownCard = false;

  void _loadKnownTag() {
    final f = _flight;
    _knownTag = f == null ? null : KnownTag.load(f.flight.folder, f.tag);
  }

  void _setKnownTag(LatLng? p) {
    final f = _flight;
    if (f == null) return;
    KnownTag.save(f.flight.folder, f.tag, p);
    setState(() {
      _knownTag = p;
      _selected = null;
      _knownCard = p != null;
    });
  }
  int _signalRun = 0;

  /// The bearing sets and the catalog of every on-board bearing in the
  /// copied sessions (2026-12-20 redesign): which bearings are combined is
  /// chosen apart from which log is open.
  BearingSetState _sets = BearingSetState();
  List<CatalogBearing> _catalog = const [];

  /// New bearings being asked about; drawn dashed until decided.
  List<CatalogBearing> _pending = const [];
  bool _asking = false;

  Future<void> _loadSets() async {
    final s = await BearingSetStore.instance.load();
    if (mounted) setState(() => _sets = s);
    await _refreshCatalog();
  }

  Future<void> _refreshCatalog() async {
    final folders = await FlightLibrary().list();
    final c = await BearingCatalog.load(folders);
    if (!mounted) return;
    setState(() => _catalog = c);
    _askAboutNew();
  }

  /// The bearings drawn and combined: the active set's, whatever log is
  /// open; with no set, the open session's for its tag, as before.
  List<TlogBearing> get _shownBearings {
    final set = _sets.active;
    if (set != null) {
      return [
        for (final b in set.resolve(_catalog).found)
          if (b.bearing.hasBearing) b.bearing,
      ];
    }
    final f = _flight;
    return f == null ? const [] : drawableBearings(f.bearings, f.tag);
  }

  int get _shownTag => _sets.active?.tag ?? _flight?.tag ?? 0;

  Future<void> _openBearings() async {
    final r = await Navigator.of(context).push<BearingsResult>(MaterialPageRoute(
      builder: (_) => BearingsScreen(
        catalog: _catalog,
        state: _sets,
        initialTag: _flight?.tag,
      ),
    ));
    if (r == null || !mounted) return;
    await BearingSetStore.instance.save(r.state);
    setState(() {
      _sets = r.state;
      _estimate = null;
      _clearCards();
    });
    final shown = _shownBearings;
    // The bearings' starts and, where they cross, the estimate.
    final est = shown.length >= 2 ? BearingEstimate.of(_shownTag, shown).position : null;
    final pts = [
      for (final b in shown) LatLng(b.position!.lat, b.position!.lon),
      ?est,
    ];
    if (r.showOnMap && pts.isNotEmpty) {
      _mapController.fitCamera(CameraFit.coordinates(
        coordinates: pts.length == 1 ? [pts.first, pts.first] : pts,
        padding: const EdgeInsets.fromLTRB(40, 190, 80, 160),
        maxZoom: 17,
      ));
    }
  }

  /// A new bearing for the active set's tag: add it, start a new set with
  /// it, or leave it unticked on the Bearings screen.
  Future<void> _askAboutNew() async {
    final set = _sets.active;
    if (set == null || _asking) return;
    final fresh = _sets.unasked(_catalog);
    if (fresh.isEmpty) return;
    _asking = true;
    setState(() => _pending = fresh);
    final n = fresh.length;
    final choice = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        key: const ValueKey('new-bearing-prompt'),
        title: Text('$n new bearing${n == 1 ? '' : 's'} for tag ${set.tag}'),
        content: Text([
          for (final b in fresh.take(4))
            '${b.bearing.bearingDeg.toStringAsFixed(1)}° from ${b.folder}'
                '${b.rotationFile == null ? '' : ' (${b.rotationFile})'}',
          if (n > 4) '… and ${n - 4} more',
        ].join('\n')),
        actions: [
          TextButton(
            key: const ValueKey('new-bearing-not-now'),
            onPressed: () => Navigator.of(context).pop('later'),
            child: const Text('Not now'),
          ),
          TextButton(
            key: const ValueKey('new-bearing-new-set'),
            onPressed: () => Navigator.of(context).pop('new'),
            child: Text('Start a new set for tag ${set.tag}'),
          ),
          FilledButton(
            key: const ValueKey('new-bearing-add'),
            onPressed: () => Navigator.of(context).pop('add'),
            child: Text('Add to ${set.name}'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    final keys = [for (final b in fresh) b.key.id];
    setState(() {
      _sets.seen.addAll(keys);
      if (choice == 'add') {
        set.keys.addAll(keys);
      } else if (choice == 'new') {
        final s = BearingSet(
            id: _sets.newId(), name: 'Tag ${set.tag}, new', tag: set.tag, keys: keys);
        _sets.sets.add(s);
        _sets.activeId = s.id;
      }
      _pending = const [];
      _estimate = null;
    });
    _asking = false;
    await BearingSetStore.instance.save(_sets);
  }

  /// Whether the map is narrow (set each build), for where the set strip goes.
  bool _narrow = false;

  /// The open log's folder's logs, read when a log opens, for the log
  /// strip and its < >.
  List<PulseLogSummary> _folderLogs = const [];

  void _readFolderLogs() {
    final f = _flight;
    _folderLogs = f == null
        ? const []
        : [
            for (final file in [...f.flight.folder.pulseLogs, ...f.flight.folder.rotationLogs])
              PulseLogSummary.of(file),
          ];
  }

  Future<void> _step(int delta) async {
    final f = _flight;
    if (f == null) return;
    final logs = _folderLogs;
    var i = logs.indexWhere((l) => l.file.path == f.flight.log.file.path);
    while (true) {
      i += delta;
      if (i < 0 || i >= logs.length) return;
      final l = logs[i];
      if (l.read != null && l.read!.records.isNotEmpty) {
        await _open(OpenedFlight(folder: f.flight.folder, log: l));
        return;
      }
    }
  }

  /// The colors the pulses and the legend use: the signal map's range when
  /// it is drawn, so the two read alike; the pulses' own otherwise.
  ({double min, double max})? get _signalColors {
    final m = _signal;
    if (m?.displayGrid == null || _surfacePng == null) return null;
    final r = m!.displayRange;
    return (min: r.$1, max: r.$2);
  }

  void _clearCards() {
    _selected = null;
    _selectedBearing = null;
    _strongestCard = false;
    _slopeCard = false;
    _knownCard = false;
  }

  /// Recomputes the signal map for the open flight, off the UI thread; a
  /// newer request wins over one still running.
  Future<void> _updateSignal({bool floorOnly = false}) async {
    final run = ++_signalRun;
    final f = _flight;
    // The map is computed for the surface or for the surface-slope bearing.
    if (f == null || (!_signalSetting.show && !_layers.surfaceSlope)) {
      setState(() {
        _signal = null;
        _surfacePng = null;
        _strongestCard = false;
      });
      return;
    }
    var m = _signal;
    if (!floorOnly || m == null) {
      m = await computeSignalMap(f, _signalSetting);
      if (!mounted || run != _signalRun) return;
    }
    final floorDb = _signalSetting.floorDb;
    final done = m;
    final png = done.displayGrid == null || !_signalSetting.show
        ? null
        : await surfacePngOffThread(done, floorDb);
    if (!mounted || run != _signalRun) return;
    setState(() {
      _signal = done;
      _surfacePng = png;
      if (done.strongest == null) _strongestCard = false;
    });
  }

  /// The local x, y metres view: no basemap, a metre grid from takeoff.
  bool _metres = false;

  /// Whether the Signal map panel is docked at the bottom of the map.
  bool _panelOpen = false;

  void _openSignalMap() => setState(() => _panelOpen = !_panelOpen);

  Widget _signalPanel() => SignalPanel(
        view: _flight!,
        setting: _signalSetting,
        // The pulses follow a handle as it moves; the signal map is
        // recomputed when it is let go.
        onView: (v, {required bool live}) {
          setState(() => _flight = v);
          if (!live) _updateSignal();
        },
        onSetting: (s) {
          final floorOnly = s.show == _signalSetting.show &&
              s.smooth == _signalSetting.smooth &&
              s.gridResM == _signalSetting.gridResM;
          setState(() => _signalSetting = s);
          _updateSignal(floorOnly: floorOnly);
        },
        onExport: _exportKmz,
        onClose: () => setState(() => _panelOpen = false),
      );

  /// The Google Earth export of what the map shows. Returns where it went.
  Future<String?> _exportKmz() async {
    final f = _flight;
    if (f == null) return null;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final map = _signal ?? await computeSignalMap(f, _signalSetting);
      final bearings = _layers.bearings
          ? [
              for (final b in _shownBearings)
                () {
                  final end = destinationPoint(GeoPoint(b.position!.lat, b.position!.lon),
                      b.bearingDeg, BearingStyle.rayMeters);
                  return KmlLine(
                    'Tag ${b.tagId} ${b.bearingDeg.toStringAsFixed(1)}°',
                    [(b.position!.lat, b.position!.lon), (end.latitude, end.longitude)],
                    description: 'r² ${b.rSquared.toStringAsFixed(2)}, '
                        '${b.validSlices} slices, ${b.utc.toIso8601String()}',
                  );
                }(),
            ]
          : const <KmlLine>[];
      final p = _estimate?.position;
      final name = f.flight.log.file.uri.pathSegments.last.replaceAll('.csv', '');
      // Terrain at takeoff (the log's first position, the signal map's
      // origin) from the saved maps' elevation, for absolute altitudes.
      final home = f.flight.read.pythonRecords.first;
      double? takeoff;
      try {
        takeoff = await DemTileStore().elevationAt(home.lat, home.lon);
      } catch (_) {
        takeoff = null;
      }
      final content = signalMapKmzContent(
        name: name,
        tag: f.tag,
        records: f.flight.read.pythonRecords,
        map: map,
        floorDb: _signalSetting.floorDb,
        track: f.showPath ? [for (final q in f.track) (q.latitude, q.longitude)] : const [],
        trackAlts: f.trackAlts,
        takeoffElevation: takeoff,
        bearings: bearings,
        estimate: p == null ? null : (p.latitude, p.longitude),
        slopeBearing: _layers.surfaceSlope,
        knownTag: _knownTag == null ? null : (_knownTag!.latitude, _knownTag!.longitude),
      );
      final bytes = await buildKmzOffThread(content);
      return await KmzSaver.instance.save(bytes, '${name}_tag${f.tag}.kmz');
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Could not export: $e')));
      return null;
    }
  }

  final _location = DeviceLocation.instance;

  @override
  void initState() {
    super.initState();
    _location.addListener(_locationChanged);
    // New flights from the log folder: at start and whenever the app comes
    // back to the front, so the flight just landed is waiting in Flights.
    WidgetsBinding.instance.addObserver(this);
    LogRootSync.instance.addListener(_logRootChanged);
    LogRootSync.instance.sync();
    _loadSets();
    SignalMapSetting.load().then((m) {
      if (mounted) {
        setState(() => _signalSetting =
            _signalSetting.copyWith(smooth: m.smooth, gridResM: m.gridResM, ruleSpacing: m.gridResM == null));
      }
    });
  }

  DateTime? _lastSync;
  void _logRootChanged() {
    final t = LogRootSync.instance.lastChecked;
    if (t != null && t != _lastSync && !LogRootSync.instance.syncing) {
      _lastSync = t;
      _refreshCatalog();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) LogRootSync.instance.sync();
  }

  void _locationChanged() {
    if (mounted) setState(() {});
  }

  /// TriTrack's My Location: center on the latest fix, at the current zoom.
  /// The position is first asked for here, so the app asks permission only
  /// when somebody presses the button.
  Future<void> _centerOnMyLocation() async {
    final messenger = ScaffoldMessenger.of(context);
    if (!_location.started) {
      final problem = await _location.start();
      if (problem != null) {
        messenger.showSnackBar(SnackBar(content: Text(problem.message)));
        return;
      }
    }
    final gps = _location.position;
    if (gps == null) {
      // TriTrack's words. The map centers when the next press finds a fix.
      messenger.showSnackBar(
          const SnackBar(content: Text('Waiting for a GPS fix…')));
      return;
    }
    _mapController.move(LatLng(gps.latitude, gps.longitude), _zoom);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    LogRootSync.instance.removeListener(_logRootChanged);
    _location.removeListener(_locationChanged);
    _mapController.dispose();
    super.dispose();
  }

  Future<void> _openFlights() async {
    final opened = await Navigator.of(context).push<OpenedFlight>(
      MaterialPageRoute(
        builder: (_) => FlightsScreen(
          current: _flight?.flight.log.file.path,
          setKeys: {...?_sets.active?.keys},
        ),
      ),
    );
    _refreshCatalog();
    if (opened == null || !mounted) return;
    await _open(opened);
  }

  /// Opens one log on the map: from Flights, or by < > on the log strip.
  Future<void> _open(OpenedFlight opened) async {
    final showPath = await FlightPathSetting.load();
    var view = FlightView(
      flight: opened,
      tag: FlightView.defaultTag(opened.read),
      showPath: showPath,
    );
    if (!mounted) return;
    setState(() {
      _flight = view;
      _readFolderLogs();
      _loadKnownTag();
      _estimate = null;
      _signal = null;
      _surfacePng = null;
      _clearCards();
    });
    _updateSignal();
    _mapController.fitCamera(fitFlight(view));
    // The folder's rotation logs, for the pulse roses.
    final rotations = <List<PulseRecord>>[];
    for (final f in opened.folder.rotationLogs) {
      final s = PulseLogSummary.of(f);
      if (s.read != null) rotations.add(s.read!.records);
    }
    // The telemetry path follows once read (off the main isolate).
    final telemetry =
        await TelemetryPath.forLog(opened.folder, opened.log.file);
    if (!mounted || !identical(_flight?.flight, opened)) return;
    view = _flight!.copyWith(telemetry: telemetry, rotations: rotations);
    setState(() => _flight = view);
    if (telemetry.hasPath) _mapController.fitCamera(fitFlight(view));
  }

  Future<void> _openFlightSheet() async {
    final view = _flight;
    if (view == null) return;
    final changed = await showFlightSheet(context, view);
    if (changed != null && mounted) {
      setState(() {
        _flight = changed;
        _loadKnownTag();
      });
      _updateSignal();
      if (changed.showPath != view.showPath) {
        await FlightPathSetting.save(changed.showPath);
      }
    }
  }

  /// Which rose petal a tap fell on: its rotation's index.
  final LayerHitNotifier<Object> _roseHits = ValueNotifier(null);

  /// The pulse roses of the open flight's rotations, for its tag. A tap on
  /// one opens that rotation's bearing plot.
  List<Widget> _roseLayers() {
    final f = _flight!;
    final petals = <Polygon<Object>>[];
    for (var i = 0; i < f.rotations.length; i++) {
      final rose = PulseRose.of([
        for (final p in f.rotations[i])
          if (p.tagId.round() == f.tag && (!f.confirmedOnly || p.confirmed)) p,
      ]);
      if (rose != null) petals.addAll(rose.petals(hitValue: i));
    }
    if (petals.isEmpty) return const [];
    return [
      GestureDetector(
        onTap: () {
          final hit = _roseHits.value?.hitValues;
          if (hit == null || hit.isEmpty) return;
          _openRotation(hit.first as int);
        },
        child: PolygonLayer<Object>(
          key: const ValueKey('pulse-roses'),
          polygons: petals,
          hitNotifier: _roseHits,
        ),
      ),
    ];
  }

  Future<void> _openRotation(int index) async {
    final f = _flight;
    if (f == null || index >= f.rotations.length) return;
    final data = RotationPlotData.of(index + 1, f.rotations[index], f.tag, f.bearings);
    if (data == null) return;
    await showRotationSheet(context, data);
  }

  /// TriTrack's Layers sheet, for the bearing layers, and Estimate position.
  Future<void> _openLayers() async {
    final f = _flight;
    if (f == null) return;
    final usable = _shownBearings;
    var layers = _layers;
    var colorBy = f.colorBy;
    final knownText = TextEditingController(
        text: _knownTag == null
            ? ''
            : '${_knownTag!.latitude.toStringAsFixed(6)}, ${_knownTag!.longitude.toStringAsFixed(6)}');
    String? knownNote;
    final estimate = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) {
          Widget sw(String key, String title, bool v, ValueChanged<bool> on) =>
              SwitchListTile(
                key: ValueKey(key),
                dense: true,
                title: Text(title),
                value: v,
                onChanged: (x) => setSheet(() => on(x)),
              );
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                key: const ValueKey('layers-sheet'),
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Layers', style: Theme.of(context).textTheme.titleMedium),
                  Text(
                    usable.isEmpty
                        ? 'No on-board bearings for tag ${f.tag} in this '
                            'session\'s telemetry log.'
                        : '${usable.length} on-board bearing'
                            '${usable.length == 1 ? '' : 's'} for tag ${f.tag}.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  Text('Color the pulses and the map by',
                      style: Theme.of(context).textTheme.bodyMedium),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final p in PulseProperty.values)
                        ChoiceChip(
                          key: ValueKey('color-by-${p.name}'),
                          label: Text(p.label),
                          selected: colorBy == p,
                          onSelected: (_) => setSheet(() => colorBy = p),
                        ),
                    ],
                  ),
                  Text(
                    'The strongest signal, the lobes and the floor always come '
                    'from the signal strength.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 4),
                  sw('layer-bearings', 'Bearings', layers.bearings,
                      (x) => layers = layers.copyWith(bearings: x)),
                  sw('layer-wedges', 'Uncertainty wedges', layers.wedges,
                      (x) => layers = layers.copyWith(wedges: x)),
                  sw('layer-intersections', 'Intersections',
                      layers.intersections,
                      (x) => layers = layers.copyWith(intersections: x)),
                  sw('layer-roses', 'Pulse roses', layers.roses,
                      (x) => layers = layers.copyWith(roses: x)),
                  sw('layer-slope', 'Surface-slope bearing (experimental)',
                      layers.surfaceSlope,
                      (x) => layers = layers.copyWith(surfaceSlope: x)),
                  const SizedBox(height: 8),
                  Text('Known tag position (testing)',
                      style: Theme.of(context).textTheme.bodyMedium),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('known-tag-entry'),
                          controller: knownText,
                          decoration: const InputDecoration(
                            hintText: 'lat, lon (or long-press the map)',
                            isDense: true,
                          ),
                          keyboardType: const TextInputType.numberWithOptions(
                              signed: true, decimal: true),
                        ),
                      ),
                      TextButton(
                        key: const ValueKey('known-tag-set'),
                        onPressed: () {
                          final p = KnownTag.parse(knownText.text);
                          if (p == null) {
                            setSheet(() => knownNote = 'Enter decimal degrees: lat, lon.');
                            return;
                          }
                          _setKnownTag(p);
                          setSheet(() => knownNote = 'Set for tag ${f.tag}.');
                        },
                        child: const Text('Set'),
                      ),
                      TextButton(
                        key: const ValueKey('known-tag-clear'),
                        onPressed: () {
                          _setKnownTag(null);
                          knownText.clear();
                          setSheet(() => knownNote = 'Cleared.');
                        },
                        child: const Text('Clear'),
                      ),
                    ],
                  ),
                  if (knownNote != null)
                    Text(knownNote!, style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: FilledButton(
                      key: const ValueKey('estimate-position'),
                      onPressed: usable.length < 2
                          ? null
                          : () => Navigator.of(context).pop(true),
                      child: Text(usable.length < 2
                          ? 'Estimate position (needs 2 bearings)'
                          : 'Estimate position from ${usable.length} bearings'),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (!mounted) return;
    final recolor = (colorBy != f.colorBy || layers.surfaceSlope != _layers.surfaceSlope) &&
        identical(_flight, f);
    setState(() {
      _layers = layers;
      if (recolor) _flight = f.copyWith(colorBy: colorBy);
      if (estimate == true) {
        _clearCards();
        _estimate = BearingEstimate.of(_shownTag, usable);
      }
    });
    if (recolor) _updateSignal();
    final p = _estimate?.position;
    if (estimate == true && p != null) {
      _mapController.fitCamera(CameraFit.coordinates(
        coordinates: [
          p,
          for (final b in usable) LatLng(b.position!.lat, b.position!.lon),
        ],
        // 190 at the top clears the tag pill, the legend and the path label;
        // 260 at the bottom clears the estimate card.
        padding: const EdgeInsets.fromLTRB(40, 190, 80, 260),
        maxZoom: 17,
      ));
    }
  }

  void _openSavedMaps() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => OfflineMapsScreen(
          category: _category,
          initialCenter: _center,
          initialZoom: _zoom,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final insets = MediaQuery.paddingOf(context);
    final topBase = insets.top + NewLook.mapControlsBelowStatusBar;
    final bottomBase = insets.bottom;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      // White status bar icons over the dark top fade, as on TriTrack's Map.
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        body: LayoutBuilder(builder: (context, box) {
          // Narrow (a phone held upright): the set strip goes under the log
          // strip, clear of the map-type switch.
          _narrow = box.maxWidth < 700;
          return Stack(
          key: const ValueKey('main-map'),
          children: [
            DesktopTrackpadZoom(
              mapController: _mapController,
              child: FlutterMap(
                mapController: _mapController,
                options: MapOptions(
                  initialCenter: FieldMapScreen.initialCenter,
                  initialZoom: FieldMapScreen.initialZoom,
                  minZoom: 2,
                  maxZoom: mapMaxZoom,
                  // TriTrack's: past Web Mercator's latitude limit the scale
                  // bar's maths returns NaN.
                  cameraConstraint: const CameraConstraint.containLatitude(
                    85.05112878,
                    -85.05112878,
                  ),
                  interactionOptions: mapInteractionOptions(),
                  // TriTrack's: a long-press picks a point and shows its
                  // coordinates; a tap anywhere else lets it go.
                  onLongPress: (_, point) => setState(() {
                    _clearCards();
                    _selected = point;
                  }),
                  onTap: (_, _) {
                    if (_selected != null || _selectedBearing != null) {
                      setState(_clearCards);
                    }
                  },
                  onMapEvent: (event) => setState(() {
                    _rotation = event.camera.rotation;
                    _center = event.camera.center;
                    _zoom = event.camera.zoom;
                  }),
                ),
                children: [
                  if (_metres && _flight != null)
                    MetreGridLayer(
                      frame: LocalFrame(_flight!.flight.read.pythonRecords.first.lat,
                          _flight!.flight.read.pythonRecords.first.lon),
                    )
                  else
                    BasemapLayers(category: _category),
                  if (_flight != null && _signal?.displayGrid != null && _surfacePng != null)
                    ...surfaceLayers(_signal!, _surfacePng!),
                  // Drawing-only layers ignore pointers: flutter_map's polygon
                  // and line layers claim a tap inside any of their shapes,
                  // which kept taps from the pulse roses under a bearing
                  // wedge.
                  if (_flight != null)
                    for (final w in flightLayers(_flight!, colorRange: _signalColors))
                      IgnorePointer(child: w),
                  if (_flight != null && _layers.roses) ..._roseLayers(),
                  if (_estimate != null)
                    for (final w in estimateLayers(_estimate!, _layers))
                      IgnorePointer(child: w),
                  if (_flight != null)
                    for (final w in bearingLayers(
                      _shownBearings,
                      _layers,
                      selected: _selectedBearing,
                      onTap: (b) => setState(() {
                        _clearCards();
                        _selectedBearing = b;
                      }),
                    ))
                      w.key == const ValueKey('bearing-origins')
                          ? w
                          : IgnorePointer(child: w),
                  if (_flight != null && _signal != null && _layers.surfaceSlope)
                    ...slopeLayers(_signal!,
                        onTap: () => setState(() {
                              _clearCards();
                              _estimate = null;
                              _slopeCard = true;
                            })),
                  if (_flight != null && _signal != null && _signalSetting.show)
                    ...peakLayers(_signal!,
                        onTap: () => setState(() {
                              _clearCards();
                              _estimate = null;
                              _strongestCard = true;
                            })),
                  if (_pending.isNotEmpty)
                    IgnorePointer(
                      child: PolylineLayer(
                        key: const ValueKey('pending-bearings'),
                        polylines: [
                          for (final b in _pending)
                            if (b.bearing.hasBearing)
                              Polyline(
                                points: [
                                  LatLng(b.bearing.position!.lat, b.bearing.position!.lon),
                                  () {
                                    final e = destinationPoint(
                                        GeoPoint(b.bearing.position!.lat, b.bearing.position!.lon),
                                        b.bearing.bearingDeg,
                                        BearingStyle.rayMeters);
                                    return LatLng(e.latitude, e.longitude);
                                  }(),
                                ],
                                color: BearingStyle.ray,
                                strokeWidth: 3,
                                pattern: StrokePattern.dashed(segments: const [12, 8]),
                              ),
                        ],
                      ),
                    ),
                  if (_flight != null && _knownTag != null)
                    ...knownTagLayers(_knownTag!,
                        onTap: () => setState(() {
                              _clearCards();
                              _knownCard = true;
                            })),
                  // TriTrack's position dot: the theme's green, a white rim.
                  if (_location.position != null)
                    MarkerLayer(
                      key: const ValueKey('device-position'),
                      markers: [
                        Marker(
                          point: LatLng(_location.position!.latitude,
                              _location.position!.longitude),
                          width: 20,
                          height: 20,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.primary,
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 2),
                            ),
                          ),
                        ),
                      ],
                    ),
                  if (_selected != null)
                    MarkerLayer(
                      key: const ValueKey('selected-point-pin'),
                      markers: [
                        Marker(
                          point: _selected!,
                          width: SelectedPointPin.width,
                          height: SelectedPointPin.height,
                          // The tip on the point (see SelectedPointPin).
                          alignment: Alignment.topCenter,
                          child: const SelectedPointPin(),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            const Positioned(
              key: ValueKey('map-top-fade'),
              top: 0,
              left: 0,
              right: 0,
              child: MapTopFade(),
            ),
            const Positioned(
              key: ValueKey('map-bottom-fade'),
              bottom: 0,
              left: 0,
              right: 0,
              child: MapBottomFade(),
            ),
            Positioned(
              key: const ValueKey('map-left-band'),
              left: NewLook.mapControlInset,
              top: topBase + NewLook.mapTypeSwitchHeight + NewLook.mapButtonGap,
              right: NewLook.mapControlInset +
                  NewLook.mapButtonSize +
                  NewLook.mapButtonGap,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // The tag is the first control once a flight is open.
                  if (_flight != null) ...[
                    Builder(builder: (context) {
                      final logs = _folderLogs;
                      final i = logs.indexWhere(
                          (l) => l.file.path == _flight!.flight.log.file.path);
                      return LogStrip(
                        view: _flight!,
                        index: i < 0 ? 0 : i,
                        count: logs.isEmpty ? 1 : logs.length,
                        onPrevious: i > 0 ? () => _step(-1) : null,
                        onNext: i >= 0 && i < logs.length - 1 ? () => _step(1) : null,
                      );
                    }),
                    const SizedBox(height: 8),
                    // On a narrow screen the set strip sits here, under the
                    // log strip, clear of the map-type switch.
                    if ((_catalog.isNotEmpty || _sets.active != null) &&
                        _narrow) ...[
                      SetStrip(
                        summary: _sets.active == null ? null : setSummary(_sets.active!, _catalog),
                        onEdit: _openBearings,
                      ),
                      const SizedBox(height: 8),
                    ],
                    FlightTagPill(view: _flight!, onTap: _openFlightSheet),
                    const SizedBox(height: 8),
                    if ((_signalColors ?? _flight!.colorRange) != null) ...[
                      SnrLegend(
                          range: (_signalColors ?? _flight!.colorRange)!,
                          property: _flight!.colorBy),
                      const SizedBox(height: 8),
                    ],
                    if (_flight!.showPath) ...[
                      FlightPathLabel(view: _flight!),
                      const SizedBox(height: 8),
                    ],
                    if (_metres) ...[
                      const MapGlassPill(
                        key: ValueKey('metres-label'),
                        child: Text('x east, y north, metres from takeoff (the first position)',
                            style: TextStyle(fontSize: NewLook.mapReadoutTextSize)),
                      ),
                      const SizedBox(height: 8),
                    ],
                  ],
                  const TilesNotLoadingBand(
                    bannerKey: ValueKey('map-tiles-not-loading'),
                    padding: EdgeInsets.only(bottom: 8),
                  ),
                  if (_rotation.abs() > 0.5) ...[
                    MapNorthArrow(
                      rotationDeg: _rotation,
                      onTap: () => _mapController.rotate(0),
                    ),
                    const SizedBox(height: 8),
                  ],
                ],
              ),
            ),
            Positioned(
              key: const ValueKey('map-bottom-band'),
              left: NewLook.mapControlInset,
              right: NewLook.mapControlInset,
              bottom: bottomBase + 6,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_knownCard && _knownTag != null && _flight != null) ...[
                    Align(
                      alignment: Alignment.bottomLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: knownTagCard(
                          _knownTag!,
                          _flight!.tag,
                          strongest: _signal?.strongest == null || !_signalSetting.show
                              ? null
                              : LatLng(_signal!.strongest!.lat, _signal!.strongest!.lon),
                          estimate: _estimate?.position,
                          onClose: () => setState(() => _knownCard = false),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (_slopeCard && _signal != null && _layers.surfaceSlope) ...[
                    Align(
                      alignment: Alignment.bottomLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: slopeCard(_signal!, _flight!.tag,
                            onClose: () => setState(() => _slopeCard = false)),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (_strongestCard && _signal?.strongest != null) ...[
                    Align(
                      alignment: Alignment.bottomLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: strongestCard(
                            _signal!, _flight!.tag, _signalSetting.floorDb,
                            onClose: () => setState(() => _strongestCard = false)),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (_selectedBearing != null || _estimate != null) ...[
                    Align(
                      alignment: Alignment.bottomLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: _selectedBearing != null
                            ? bearingCard(_selectedBearing!,
                                onClose: () => setState(
                                    () => _selectedBearing = null))
                            : estimateCard(_estimate!,
                                onClose: () => setState(() => _estimate = null)),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (_selected != null) ...[
                    Align(
                      alignment: Alignment.bottomLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: PointCard(
                          point: _selected!,
                          onClose: () => setState(() => _selected = null),
                          onSetKnownTag:
                              _flight == null ? null : () => _setKnownTag(_selected),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (_panelOpen && _flight != null) ...[
                    Align(
                      alignment: Alignment.bottomLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 640),
                        child: _signalPanel(),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  Align(
                    alignment: Alignment.bottomLeft,
                    child: IgnorePointer(
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: MapScaleBar(
                          latitude: _center.latitude,
                          zoom: _zoom,
                          ink: MapInk.forCategory(_category),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  if (!_metres || _flight == null)
                  BasemapCredit(
                    category: _category,
                    center: _center,
                    visible: visibleBoundsOf(_mapController),
                  ),
                ],
              ),
            ),
            Positioned(
              key: const ValueKey('map-top-band'),
              top: topBase,
              left: NewLook.mapControlInset,
              child: _SavedMapAware(
                builder: (context, failing, regions) => MapTypeToggle(
                  category: _category,
                  // TriTrack's mark on the switch when the saved map is what
                  // is drawn (task 11.394 item 6).
                  savedMapShowing: savedMapShown(
                    basemapChoiceFor(
                      category: _category,
                      regions: regions,
                      center: _center,
                      visible: visibleBoundsOf(_mapController),
                      tilesArriving: !failing,
                    ),
                  ),
                  onChanged: (c) => setState(() => _category = c),
                ),
              ),
            ),
            if ((_catalog.isNotEmpty || _sets.active != null) &&
                !_narrow)
              Positioned(
                key: const ValueKey('map-set-strip'),
                top: topBase,
                right: NewLook.mapControlInset + NewLook.mapButtonSize + NewLook.mapButtonGap,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: SetStrip(
                    summary: _sets.active == null ? null : setSummary(_sets.active!, _catalog),
                    onEdit: _openBearings,
                  ),
                ),
              ),
            Positioned(
              key: const ValueKey('map-right-controls'),
              right: NewLook.mapControlInset,
              top: topBase,
              child: Column(
                children: [
                  MapRoundButton(
                    key: const ValueKey('map-flights-button'),
                    tooltip: 'Flights',
                    icon: const Icon(Icons.folder_open_outlined),
                    onPressed: _openFlights,
                  ),
                  const SizedBox(height: NewLook.mapButtonGap),
                  if (_flight != null) ...[
                    MapRoundButton(
                      key: const ValueKey('map-layers-button'),
                      tooltip: 'Layers',
                      icon: const Icon(Icons.layers_outlined),
                      onPressed: _openLayers,
                    ),
                    const SizedBox(height: NewLook.mapButtonGap),
                    MapRoundButton(
                      key: const ValueKey('map-metres-button'),
                      tooltip: _metres ? 'Back to the map' : 'Local x, y metres',
                      icon: Icon(_metres ? Icons.map_outlined : Icons.grid_on),
                      onPressed: () => setState(() => _metres = !_metres),
                    ),
                    const SizedBox(height: NewLook.mapButtonGap),
                    MapRoundButton(
                      key: const ValueKey('map-signal-button'),
                      tooltip: 'Signal map',
                      icon: const Icon(Icons.blur_on),
                      onPressed: _openSignalMap,
                    ),
                    const SizedBox(height: NewLook.mapButtonGap),
                  ],
                  MapRoundButton(
                    key: const ValueKey('map-my-location-button'),
                    tooltip: 'Center on my location',
                    icon: const Icon(Icons.my_location),
                    onPressed: _centerOnMyLocation,
                  ),
                  const SizedBox(height: NewLook.mapButtonGap),
                  MapRoundButton(
                    key: const ValueKey('map-saved-maps-button'),
                    tooltip: 'Saved maps',
                    icon: const Icon(Icons.download_for_offline_outlined),
                    onPressed: _openSavedMaps,
                  ),
                ],
              ),
            ),
          ],
        );
        }),
      ),
    );
  }
}

/// Rebuilds when tiles stop or start arriving and when the saved areas
/// change: what decides whether the saved map is drawn.
class _SavedMapAware extends StatelessWidget {
  const _SavedMapAware({required this.builder});

  final Widget Function(
    BuildContext context,
    bool failing,
    List<OfflineRegion> regions,
  ) builder;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: TileFetchHealth.instance.failing,
        builder: (context, failing, _) =>
            ValueListenableBuilder<List<OfflineRegion>>(
          valueListenable: OfflineRegions.instance,
          builder: (context, regions, _) => builder(context, failing, regions),
        ),
      );
}
