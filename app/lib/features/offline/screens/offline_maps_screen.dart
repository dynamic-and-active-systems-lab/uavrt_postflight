// Adapted from TriTrack (github not public)
// lib/features/more/screens/offline_data_map_screen.dart at commit 90967b6
// on 2026-12-17. The screen's state was rewritten without Riverpod,
// projects, GPS, elevation, Erase and the terrain auto-cache, keeping
// TriTrack's layout and its selection, coverage, area-tap and area-sheet
// code; a drawn area is what is downloaded (see the class comment). The
// widgets from 'Small widgets' down are TriTrack's, with these changes: the
// selection readout drops its elevation line, the legend's two complete rows
// became one 'Saved map complete' row, the job card names the map without an
// Elevation case, and the MapTiler waiting line says 'this app' instead of
// TriTrack.

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';

import '../../../terrain/terrain_tile_source.dart' show TerrainTiles;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' as ll;

import '../../../core/theme/new_look.dart';
import '../../map/models/offline_region.dart';
import '../../map/services/desktop_map_gestures.dart';
import '../../map/services/geo_polygon.dart';
import '../../map/services/offline_tile_downloader.dart';
import '../../map/services/tile_fetch_health.dart';
import '../../map/services/tile_sources.dart';
import '../../map/state/download_manager.dart';
import '../../map/state/offline_regions.dart';
import '../../map/widgets/base_map_layers.dart';
import '../../map/widgets/map_furniture.dart';
import '../../map/widgets/map_glass.dart';
import '../../map/widgets/offline_region_actions.dart';
import '../widgets/offline_layer_choice.dart';

/// **Saved maps**: the field review app's version of TriTrack's Offline Data
/// Map. Its saved areas drawn over the map, tap one to rename, update or
/// delete it, and draw an area to download.
///
/// **One difference from TriTrack, on purpose.** TriTrack downloads maps only
/// for a project's study area (task 11.349) and uses a drawn shape for Erase
/// alone. This app has no projects, so a drawn shape is what is downloaded,
/// as TriTrack did before that task, with the same handles: drag a corner to
/// move it, drag an edge's middle to add a corner, tap a corner to delete
/// it. Erase and the terrain auto-cache are left out (there is no elevation
/// here, and Delete on an area frees its storage).
class OfflineMapsScreen extends StatefulWidget {
  const OfflineMapsScreen({
    super.key,
    required this.category,
    required this.initialCenter,
    required this.initialZoom,
  });

  /// The map type the main map is showing, so this map draws the same one.
  final TileCategory category;
  final ll.LatLng initialCenter;
  final double initialZoom;

  /// The zooms a download fetches: TriTrack's project-area range.
  static const int minZoom = offlineMapMinZoom;
  static const int maxZoom = 16;

  @override
  State<OfflineMapsScreen> createState() => _OfflineMapsScreenState();
}

/// The least map this screen may leave with nothing drawn over it: TriTrack's
/// `kOfflineMapClearBandFloor` (task 11.162).
const double kOfflineMapClearBandFloor = 96.0;

/// TriTrack's "43.57 km²" area label (`geo_math.dart`'s `formatAreaSqMeters`;
/// that file is not copied).
String formatAreaSqMeters(double squareMeters) =>
    '${(squareMeters / 1e6).toStringAsFixed(2)} km²';

/// What the area sheet was closed with.
enum _AreaAction { rename, update, delete }

class _OfflineMapsScreenState extends State<OfflineMapsScreen> {
  final _mapController = MapController();

  /// The area being drawn for a download.
  List<ll.LatLng>? _polygon;
  int? _selectedVertex;

  bool _showLegend = true;
  double _cameraRotation = 0;
  late ll.LatLng _cameraCenter = widget.initialCenter;
  late double _cameraZoom = widget.initialZoom;

  final Set<String> _dismissedJobIds = {};

  @override
  void initState() {
    super.initState();
    DownloadManager.instance.addListener(_changed);
    OfflineRegions.instance.addListener(_changed);
    OfflineRegions.instance.refresh();
  }

  @override
  void dispose() {
    DownloadManager.instance.removeListener(_changed);
    OfflineRegions.instance.removeListener(_changed);
    _mapController.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final regions = OfflineRegions.instance.value;
    final jobs = DownloadManager.instance.jobs;
    final activeJobs =
        jobs.where((j) => !_dismissedJobIds.contains(j.id)).toList();

    return Scaffold(
      body: Stack(
        key: const ValueKey('offline-data-map'),
        children: [
          DesktopTrackpadZoom(
            mapController: _mapController,
            child: FlutterMap(
              mapController: _mapController,
              options: MapOptions(
                initialCenter: _cameraCenter,
                initialZoom: _cameraZoom,
                minZoom: 2,
                maxZoom: mapMaxZoom,
                cameraConstraint: const CameraConstraint.containLatitude(
                  85.05112878,
                  -85.05112878,
                ),
                interactionOptions: mapInteractionOptions(),
                onTap: (_, point) => _onMapTap(point, regions),
                onMapEvent: (event) => setState(() {
                  _cameraRotation = event.camera.rotation;
                  _cameraCenter = event.camera.center;
                  _cameraZoom = event.camera.zoom;
                }),
              ),
              children: [
                BasemapLayers(category: widget.category),
                PolygonLayer(
                  polygons: [
                    for (final r in regions)
                      if (r.kind == OfflineRegionKind.tiles)
                        _coveragePolygon(r, jobs),
                  ],
                ),
                // In-progress downloads have no saved area yet (that is
                // written on completion), so their outlines come from the
                // live job list, in the "downloading" blue.
                PolygonLayer(
                  polygons: [
                    for (final j in jobs)
                      if (!j.isTerminal && j.polygon.length >= 3)
                        Polygon(
                          points: j.polygon,
                          color: Colors.blue.withValues(alpha: 0.22),
                          borderColor: Colors.blue,
                          borderStrokeWidth: 1.5,
                        ),
                  ],
                ),
                if (_polygon != null)
                  PolygonLayer(
                    polygons: [
                      Polygon(
                        points: _polygon!,
                        color: Theme.of(context)
                            .colorScheme
                            .primary
                            .withValues(alpha: 0.18),
                        borderColor: Theme.of(context).colorScheme.primary,
                        borderStrokeWidth: 2,
                      ),
                    ],
                  ),
              ],
            ),
          ),
          // The handles live in the outer stack, not as map markers, so
          // dragging one moves the corner instead of panning the map.
          if (_polygon != null) ..._handleOverlay(),
          const Positioned(top: 0, left: 0, right: 0, child: MapTopFade()),
          Positioned.fill(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                12,
                MediaQuery.paddingOf(context).top +
                    NewLook.mapControlsBelowStatusBar,
                12,
                12,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const BackButton(key: ValueKey('offline-map-back')),
                      const SizedBox(width: 2),
                      Expanded(
                        child: MediaQuery.withClampedTextScaling(
                          maxScaleFactor: 1.3,
                          child: Text(
                            'Saved maps',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                              shadows: NewLook.mapCreditShadow,
                            ),
                          ),
                        ),
                      ),
                      MapRoundButton(
                        tooltip: 'Toggle legend',
                        active: _showLegend,
                        icon: const Icon(Icons.info_outline),
                        onPressed: () =>
                            setState(() => _showLegend = !_showLegend),
                      ),
                    ],
                  ),
                  const SizedBox(height: NewLook.mapButtonGap),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      if (_showLegend)
                        const Flexible(
                          child: _CoverageLegend(
                            key: ValueKey('offline-coverage-legend'),
                          ),
                        )
                      else
                        const Spacer(),
                      if (_cameraRotation.abs() > 0.5)
                        MapNorthArrow(
                          rotationDeg: _cameraRotation,
                          onTap: () => _mapController.rotate(0),
                        ),
                    ],
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(
                        top: kOfflineMapClearBandFloor,
                      ),
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: _bottomPanels(activeJobs),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: MediaQuery.withClampedTextScaling(
                      maxScaleFactor: 1.3,
                      child: BasemapCredit(
                        key: const ValueKey('offline-map-credit'),
                        category: widget.category,
                        center: _cameraCenter,
                        visible: visibleBoundsOf(_mapController),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: _buildBottomBar(context),
      ),
    );
  }

  /// TriTrack's one bottom column: the tiles-not-arriving band, the drawn
  /// area's readout, and a card per download, scrolling when it is full.
  Widget _bottomPanels(List<DownloadJob> activeJobs) {
    final manager = DownloadManager.instance;
    return ListView(
      key: const ValueKey('offline-bottom-panels'),
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      children: [
        const TilesNotLoadingBand(
          bannerKey: ValueKey('offline-tiles-not-loading'),
          padding: EdgeInsets.only(bottom: 8),
        ),
        // A saved area brings its elevation too (terrarium tiles, as
        // TriTrack); their sources ask to be credited where the data is
        // used (TerrainTiles.attributionLines).
        Align(
          alignment: Alignment.centerLeft,
          child: MapGlassPill(
            child: InkWell(
              key: const ValueKey('offline-elevation-credits'),
              onTap: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Elevation data'),
                  content: SingleChildScrollView(
                    child: Text(
                      'Saved areas include their terrain, used to put the flight '
                      'at its true altitude in the Google Earth export. Sources:\n\n'
                      '${TerrainTiles.attributionLines.join('\n')}',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              ),
              child: const Text('Includes terrain · credits',
                  style: TextStyle(fontSize: 12)),
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (!mapsConfigured) ...[
          const MapNoticeBanner(
            bannerKey: ValueKey('offline-maps-not-configured'),
            icon: Icons.map_outlined,
            message: TileSources.notConfiguredMessage,
          ),
          const SizedBox(height: 8),
        ],
        if (_polygon != null) ...[
          _SelectionReadout(
            key: const ValueKey('offline-selection-readout'),
            polygon: _polygon!,
            zoomMin: OfflineMapsScreen.minZoom,
            zoomMax: OfflineMapsScreen.maxZoom,
          ),
          const SizedBox(height: 8),
        ],
        for (var i = activeJobs.length - 1; i >= 0; i--) ...[
          JobProgressCard(
            key: ValueKey('offline-job-card-$i'),
            job: activeJobs[i],
            onCancel: () => manager.cancel(activeJobs[i].id),
            onRetry: () => manager.retry(activeJobs[i].id),
            onResume: () => manager.resume(activeJobs[i].id),
            onDismiss: () =>
                setState(() => _dismissedJobIds.add(activeJobs[i].id)),
          ),
          if (i > 0) const SizedBox(height: 8),
        ],
      ],
    );
  }

  Widget _buildBottomBar(BuildContext context) {
    if (_polygon == null) {
      return SizedBox(
        height: 48,
        width: double.infinity,
        child: FilledButton.icon(
          key: const ValueKey('offline-draw-area'),
          onPressed: mapsConfigured ? _startNewSelection : null,
          icon: const Icon(Icons.download_outlined),
          label: const Text('Download an area'),
        ),
      );
    }
    return Row(
      children: [
        Expanded(
          child: OutlinedButton(
            onPressed: () => setState(() {
              _polygon = null;
              _selectedVertex = null;
            }),
            child: const Text('Cancel'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 2,
          child: FilledButton(
            key: const ValueKey('offline-download-area'),
            onPressed: _openAddSheet,
            child: const Text('Download'),
          ),
        ),
      ],
    );
  }

  // --- Selection tool (TriTrack's, unchanged) -------------------------------

  void _startNewSelection() {
    ll.LatLng center = _cameraCenter;
    var halfLatSpan = 0.02;
    var halfLonSpan = 0.02;
    try {
      final camera = _mapController.camera;
      center = camera.center;
      final bounds = camera.visibleBounds;
      // ~60% of the current viewport, centered.
      halfLatSpan = (bounds.north - bounds.south) * 0.3;
      halfLonSpan = (bounds.east - bounds.west) * 0.3;
    } catch (_) {
      // MapController.camera throws until FlutterMap has completed its
      // first layout; fall back to the pre-seeded values above.
    }
    setState(() {
      _polygon = [
        ll.LatLng(center.latitude + halfLatSpan, center.longitude - halfLonSpan),
        ll.LatLng(center.latitude + halfLatSpan, center.longitude + halfLonSpan),
        ll.LatLng(center.latitude - halfLatSpan, center.longitude + halfLonSpan),
        ll.LatLng(center.latitude - halfLatSpan, center.longitude - halfLonSpan),
      ];
      _selectedVertex = null;
    });
  }

  List<Widget> _handleOverlay() {
    final polygon = _polygon!;
    MapCamera camera;
    try {
      camera = _mapController.camera;
    } catch (_) {
      return const [];
    }

    final widgets = <Widget>[];
    for (var i = 0; i < polygon.length; i++) {
      final mid = _midpoint(polygon[i], polygon[(i + 1) % polygon.length]);
      final off = camera.latLngToScreenOffset(mid);
      widgets.add(Positioned(
        left: off.dx - 16,
        top: off.dy - 16,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (_) => _insertVertexAtMidpoint(i),
          child: const _MidpointHandle(),
        ),
      ));
    }
    for (var i = 0; i < polygon.length; i++) {
      final off = camera.latLngToScreenOffset(polygon[i]);
      widgets.add(Positioned(
        left: off.dx - 22,
        top: off.dy - 22,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(
              () => _selectedVertex = _selectedVertex == i ? null : i),
          onPanUpdate: (d) => _dragVertex(i, d.delta),
          child: _VertexHandle(selected: _selectedVertex == i),
        ),
      ));
    }
    final sel = _selectedVertex;
    if (sel != null && sel < polygon.length && polygon.length > 3) {
      final off = camera.latLngToScreenOffset(polygon[sel]);
      widgets.add(Positioned(
        left: off.dx - 14,
        top: off.dy - 22 - 28,
        child: _DeleteVertexButton(onTap: _deleteSelectedVertex),
      ));
    }
    return widgets;
  }

  ll.LatLng _midpoint(ll.LatLng a, ll.LatLng b) =>
      ll.LatLng((a.latitude + b.latitude) / 2, (a.longitude + b.longitude) / 2);

  void _dragVertex(int index, Offset delta) {
    final camera = _mapController.camera;
    final current = camera.latLngToScreenOffset(_polygon![index]);
    final updated = camera.screenOffsetToLatLng(current + delta);
    setState(() => _polygon![index] = updated);
  }

  void _insertVertexAtMidpoint(int afterIndex) {
    setState(() {
      final mid = _midpoint(
        _polygon![afterIndex],
        _polygon![(afterIndex + 1) % _polygon!.length],
      );
      _polygon!.insert(afterIndex + 1, mid);
      _selectedVertex = null;
    });
  }

  void _deleteSelectedVertex() {
    final index = _selectedVertex;
    if (index == null) return;
    if (_polygon!.length <= 3) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('A selection needs at least 3 points.')),
      );
      return;
    }
    setState(() {
      _polygon!.removeAt(index);
      _selectedVertex = null;
    });
  }

  // --- Coverage overlay (TriTrack's, tiles only) ---------------------------

  Polygon _coveragePolygon(OfflineRegion region, List<DownloadJob> jobs) {
    final runningJob =
        jobs.where((j) => j.id == region.id && !j.isTerminal).firstOrNull;
    final Color fill;
    final Color border;
    if (runningJob != null) {
      fill = Colors.blue.withValues(alpha: 0.25);
      border = Colors.blue;
    } else if (region.status == OfflineRegionStatus.partial) {
      fill = Colors.amber.withValues(alpha: 0.25);
      border = Colors.amber.shade800;
    } else {
      fill = Colors.purple.withValues(alpha: 0.22);
      border = Colors.purple.shade700;
    }
    return Polygon(
      points: region.polygon,
      color: fill,
      borderColor: border,
      borderStrokeWidth: 1.5,
    );
  }

  // --- Download the drawn area ---------------------------------------------

  Future<void> _openAddSheet() async {
    final polygon = _polygon;
    if (polygon == null) return;
    final keepOpen = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Keep the app open'),
        content: const Text(
          'Downloads pause if you leave the app. Keep it open until the '
          'download finishes.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (keepOpen != true || !mounted) return;
    await _showAddSheet(List.of(polygon));
  }

  Future<void> _showAddSheet(List<ll.LatLng> polygon) async {
    final bb = GeoPolygon.boundingBox(polygon);
    final estimate = OfflineLayerEstimate(
      // High for any shape but a rectangle: TriTrack's selection readout
      // counts the same way.
      countTiles: (zoomLevels) => OfflineTileDownloader.estimateTileCount(
        minLat: bb.minLat,
        minLon: bb.minLon,
        maxLat: bb.maxLat,
        maxLon: bb.maxLon,
        zoomLevels: zoomLevels,
      ),
      minZoom: OfflineMapsScreen.minZoom,
      maxZoom: OfflineMapsScreen.maxZoom,
      elevationTiles: 0,
    );
    var layers =
        mapsConfigured ? OfflineLayerChoice.defaults : OfflineLayerChoice.nothing;
    final now = clock.now();
    var name = 'Area ${now.year}-${_two(now.month)}-${_two(now.day)}';
    var started = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) {
          return SingleChildScrollView(
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              top: 16,
              bottom: 16 + MediaQuery.of(context).viewInsets.bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Download this area',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                OwnedTextField(
                  initial: name,
                  onChanged: (v) => name = v,
                  decoration: const InputDecoration(labelText: 'Name'),
                ),
                const SizedBox(height: 8),
                OfflineLayerTicks(
                  choice: layers,
                  estimate: estimate,
                  mapsConfigured: mapsConfigured,
                  onChanged: (c) => setSheetState(() => layers = c),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    key: const ValueKey('offline-download-confirm'),
                    onPressed: layers.isEmpty
                        ? null
                        : () async {
                            if (!await confirmLargeDownload(
                              context,
                              mapTiles: estimate.mapTiles(layers),
                              bytes: estimate.bytes(layers),
                            )) {
                              return;
                            }
                            if (!context.mounted) return;
                            Navigator.of(context).pop();
                            startAreaDownload(
                              DownloadManager.instance,
                              polygon: polygon,
                              choice: layers,
                              name: name,
                            );
                            started = true;
                          },
                    child: const Text('Download'),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (started && mounted) {
      setState(() {
        _polygon = null;
        _selectedVertex = null;
      });
    }
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  // --- Tapping a saved area (TriTrack's, task 11.230) ----------------------

  Future<void> _onMapTap(ll.LatLng point, List<OfflineRegion> regions) async {
    if (_polygon != null) return;
    final hits = [
      for (final r in regions)
        if (r.kind == OfflineRegionKind.tiles &&
            GeoPolygon.pointInPolygon(point, r.polygon))
          r,
    ];
    if (hits.isEmpty) return;
    OfflineRegion? chosen = hits.length == 1 ? hits.single : null;
    chosen ??= await showModalBottomSheet<OfflineRegion>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          key: const ValueKey('offline-area-chooser'),
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                'Which area?',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            for (final r in hits)
              ListTile(
                leading: const Icon(Icons.map_outlined),
                title: Text(r.displayName),
                subtitle: Text(areaSummary(r)),
                onTap: () => Navigator.of(context).pop(r),
              ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    await _showAreaSheet(chosen, regions);
  }

  Future<void> _showAreaSheet(
    OfflineRegion region,
    List<OfflineRegion> all,
  ) async {
    final mayUpdate = regionHasKnownSource(region);
    final action = await showModalBottomSheet<_AreaAction>(
      context: context,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            key: const ValueKey('offline-area-sheet'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.map_outlined),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      region.displayName,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(areaSummary(region)),
              if (region.sharedBytes > 0)
                Text(
                  '${formatBytes(region.sharedBytes)} shared with '
                  '${sharedWithPhrase(region, all)}',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              if (!mayUpdate)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    deadSourceSentence,
                    key: const ValueKey('offline-area-dead-source'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () =>
                        Navigator.of(context).pop(_AreaAction.rename),
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Rename'),
                  ),
                  OutlinedButton.icon(
                    onPressed: mayUpdate
                        ? () => Navigator.of(context).pop(_AreaAction.update)
                        : null,
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('Update'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () =>
                        Navigator.of(context).pop(_AreaAction.delete),
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Delete'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (action == null || !mounted) return;
    switch (action) {
      case _AreaAction.rename:
        await renameRegionDialog(context, region);
      case _AreaAction.update:
        final started = updateRegion(region);
        if (!mounted) return;
        if (started) setState(() => _dismissedJobIds.remove(region.id));
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              started
                  ? 'Updating "${region.displayName}": downloading what is '
                      'missing, deleting nothing.'
                  : '"${region.displayName}" is already downloading.',
            ),
          ),
        );
      case _AreaAction.delete:
        await confirmAndDeleteRegion(context, region, all);
    }
  }
}

/// One line about a saved area: its map, whether it is whole, how many of
/// its tiles are here, and what deleting it would free. TriTrack's
/// `_areaSummary`, naming the map rather than "Map tiles".
String areaSummary(OfflineRegion r) {
  final map = TileSources.tryById(r.sourceId ?? '')?.name ?? 'Map tiles';
  final status = switch (r.status) {
    OfflineRegionStatus.complete => 'Complete',
    OfflineRegionStatus.partial => 'Partial',
    OfflineRegionStatus.downloading => 'Downloading',
    OfflineRegionStatus.failed => 'Failed',
  };
  return '$map · $status · ${r.tileCompleted}/${r.tileTotal} · '
      '${formatBytes(r.exclusiveBytes)}';
}

/// Queues one download per ticked map layer for [polygon], all under one
/// name, the way TriTrack's `ProjectAreaDownload.start` does for a project's
/// area. Each layer's id shares a prefix, so the layers are one area's.
/// Returns the job ids.
List<String> startAreaDownload(
  DownloadManager manager, {
  required List<ll.LatLng> polygon,
  required OfflineLayerChoice choice,
  required String name,
  DateTime? now,
}) {
  final stamp = (now ?? clock.now()).microsecondsSinceEpoch;
  final trimmed = name.trim();
  return [
    for (final source in choice.sources)
      manager.enqueueTiles(
        polygon: polygon,
        sourceId: source.id,
        minZoom: OfflineMapsScreen.minZoom,
        maxZoom: choice.maxZoomFor(source, OfflineMapsScreen.maxZoom),
        name: trimmed.isEmpty ? null : trimmed,
        id: 'area-$stamp-tiles-${source.id}',
      ),
  ];
}

// --- Small widgets -----------------------------------------------------

/// Pure visual for a polygon corner — the tap/drag gestures are handled by
/// the surrounding `GestureDetector` in the outer-stack overlay. The 44×44
/// box gives a generous touch target around the 18px dot.
class _VertexHandle extends StatelessWidget {
  const _VertexHandle({required this.selected});
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 44,
      height: 44,
      child: Center(
        child: Container(
          width: 18,
          height: 18,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: selected ? Colors.orange : Theme.of(context).colorScheme.primary,
            border: Border.all(color: Colors.white, width: 2),
          ),
        ),
      ),
    );
  }
}

/// Pure visual for an edge midpoint — the drag-to-insert gesture is handled
/// by the surrounding `GestureDetector` in the overlay.
class _MidpointHandle extends StatelessWidget {
  const _MidpointHandle();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 32,
      height: 32,
      child: Center(
        child: Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white,
            border: Border.all(color: Theme.of(context).colorScheme.primary, width: 2),
          ),
        ),
      ),
    );
  }
}

class _DeleteVertexButton extends StatelessWidget {
  const _DeleteVertexButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.red),
        child: const Icon(Icons.close, size: 18, color: Colors.white),
      ),
    );
  }
}

class _SelectionReadout extends StatelessWidget {
  const _SelectionReadout({
    super.key,
    required this.polygon,
    required this.zoomMin,
    required this.zoomMax,
  });
  final List<ll.LatLng> polygon;
  final int zoomMin;
  final int zoomMax;

  @override
  Widget build(BuildContext context) {
    final areaSqM = GeoPolygon.polygonAreaSqMeters(polygon);
    final zoomLevels = [for (var z = zoomMin; z <= zoomMax; z++) z];
    final tileCount = OfflineTileDownloader.estimateTileCount(
      minLat: GeoPolygon.boundingBox(polygon).minLat,
      minLon: GeoPolygon.boundingBox(polygon).minLon,
      maxLat: GeoPolygon.boundingBox(polygon).maxLat,
      maxLon: GeoPolygon.boundingBox(polygon).maxLon,
      zoomLevels: zoomLevels,
    );
    // Task 11.341: priced for the layers the download sheet starts with —
    // Topo and Satellite, each at its measured size per tile. The
    // count above is every tile touching the box's bounds, which a
    // free-form polygon's download can undercut.
    final estimatedBytes = defaultLayersBytes(tileCount);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(formatAreaSqMeters(areaSqM)),
            // One line, as before task 11.341: the panel column scrolls once
            // it is full, so a second line here pushed a download's card out
            // of sight (`offline_data_map_overlap_test.dart`).
            Text('≈ $tileCount tiles × ${OfflineLayerChoice.defaults.sources.length} map layers (${formatBytes(estimatedBytes)}) at zoom $zoomMin–$zoomMax'),
          ],
        ),
      ),
    );
  }
}


class _CoverageLegend extends StatelessWidget {
  const _CoverageLegend({super.key});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _row(Colors.purple, 'Saved map complete'),
            _row(Colors.amber, 'Partial coverage'),
            _row(Colors.blue, 'Downloading'),
          ],
        ),
      ),
    );
  }

  Widget _row(Color color, String label) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(width: 12, height: 12, color: color),
            const SizedBox(width: 6),
            // **One line, and the rest ellipsised** (task 11.149). The
            // legend sits in a `Flexible` (task 11.162) so it cannot push
            // the map buttons off the right edge, which means it can be
            // narrower than its labels want: from xxLarge these rows
            // overflowed by 1.8 pixels and by 416 at AX5.
            //
            // Wrapping fixed the stripe on the *row* and moved it to the
            // screen. Measured at AX5 on a 6.1-inch phone with three
            // downloads running: **this legend was 632 logical pixels tall
            // against a 555-pixel map area**, so it covered the map outright,
            // cut the clear band to 12 pixels against a floor of 96, and
            // overflowed the column by 101 — the yellow-and-black stripe,
            // which reads as a crash to somebody who has never seen one.
            //
            // **This is rule 1 of the shedding decision applied to a
            // screen's own furniture** (see `BudgetedColumn`, which is where
            // that rule lives now that the app shell's banners are gone): a
            // piece of furniture shows what fits and *marks* what does not,
            // rather than growing until it covers the thing it annotates. A
            // legend row is a swatch and a short phrase; a legend row that wraps to
            // three lines has become a paragraph on top of a map.
            //
            // **What a person loses:** at the largest accessibility sizes
            // the labels read "Tiles — c…" rather than "Tiles — complete".
            // The colour swatch beside each one is the part that does the
            // work, and it is untouched. **What they gain** is the map: the
            // 96-pixel clear band now holds at every text size on the
            // ladder, and nothing stripes. Nobody has looked at this on a
            // device — in `flutter_test`'s font, about twice Roboto's width,
            // truncation starts around AX1; on a phone it will start
            // considerably higher.
            Flexible(
              child: Text(
                label,
                style: const TextStyle(fontSize: 13),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      );
}

/// One download's progress card: queued, a count and a bar while it runs,
/// paused, completed, failed or canceled, with the button that fits.
///
/// Public since task 11.340 item 8: the Offline Data list draws the same card
/// for a download another screen started (the *Finish setting up* sheet), so
/// the two screens cannot describe one download in different words.
class JobProgressCard extends StatelessWidget {
  const JobProgressCard({
    super.key,
    required this.job,
    required this.onCancel,
    required this.onRetry,
    required this.onResume,
    required this.onDismiss,
  });

  final DownloadJob job;
  final VoidCallback onCancel;
  final VoidCallback onRetry;
  final VoidCallback onResume;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    // Task 11.346: the layers of an area now download at the same time, so
    // each card names its layer ("MapTiler Topo"), not only "Map tiles".
    final kind = TileSources.tryById(job.sourceId ?? '')?.name ?? 'Map tiles';
    // Task 11.230: the area's name, when it has one, so two downloads on the
    // stack can be told apart. The card text wraps inside its column.
    final kindLabel = job.name == null ? kind : '$kind · ${job.name}';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _content(context, kindLabel),
                  // **Task 11.135 — why a download is failing, on the card
                  // that is already there.**
                  //
                  // Before this the card said `(3 failed)` and stopped. A
                  // count is what happened; it is not what to do, and it is
                  // not even clear that it *is* a network fact rather than
                  // something wrong with the region drawn. This line is a
                  // line inside a panel that already exists, so it costs the
                  // map nothing (the card grows by one wrapped sentence, and
                  // only while a download has actually lost tiles), and it is
                  // one tap from the same explanation the map band opens.
                  //
                  // **It names no cause**, for the same reason the band does
                  // not: the downloader knows one fact — some requests came
                  // back with nothing usable — and a refusal, a rate limit, a
                  // dead radio and a provider outage are indistinguishable
                  // from here. It says what a retry will and will not do,
                  // which is the part a person can act on.
                  if (job.failed > 0) ...[
                    const SizedBox(height: 4),
                    _FailedTilesNote(
                      key: const ValueKey('offline-job-failed-note'),
                      failed: job.failed,
                    ),
                  ],
                ],
              ),
            ),
            ..._actions(context),
          ],
        ),
      ),
    );
  }

  Widget _content(BuildContext context, String kindLabel) {
    switch (job.status) {
      case DownloadJobStatus.queued:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('$kindLabel: queued…'),
            const SizedBox(height: 4),
            const LinearProgressIndicator(),
          ],
        );
      case DownloadJobStatus.running:
        // Indeterminate only until we know the tile count; once we do, the
        // bar is determinate so the user sees real movement.
        final value = job.total == 0 ? null : job.done / job.total;
        final pace = jobPaceLine(job);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('$kindLabel: downloading ${job.done} / ${job.total == 0 ? '…' : job.total}'),
            const SizedBox(height: 4),
            LinearProgressIndicator(value: value),
            if (pace != null) ...[
              const SizedBox(height: 4),
              Text(
                pace,
                key: const ValueKey('offline-job-pace'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            ],
          ],
        );
      case DownloadJobStatus.paused:
        return Text('$kindLabel: paused — ${job.done}/${job.total} done');
      case DownloadJobStatus.complete:
        // **"Completed" and "some tiles never arrived" are two facts, and
        // this used to print only one of them** — the parenthesised count
        // replaced the done/total rather than joining it, so a run that
        // fetched 4000 of 4003 tiles said "(3 failed)" and nothing about the
        // 4000. Both now, with the why on the line below.
        return Text(
          job.failed > 0
              ? '$kindLabel: Completed ✓ '
                  '(${job.done - job.failed}/${job.total}, '
                  '${job.failed} did not arrive)'
              : '$kindLabel: Completed ✓ (${job.done}/${job.total})',
        );
      case DownloadJobStatus.failed:
        return Text('$kindLabel: Failed — ${job.error ?? 'unknown error'}');
      case DownloadJobStatus.cancelled:
        return Text('$kindLabel: Canceled (${job.done}/${job.total} done)');
    }
  }

  List<Widget> _actions(BuildContext context) {
    switch (job.status) {
      case DownloadJobStatus.queued:
      case DownloadJobStatus.running:
        return [TextButton(onPressed: onCancel, child: const Text('Cancel'))];
      case DownloadJobStatus.paused:
        return [TextButton(onPressed: onResume, child: const Text('Resume'))];
      case DownloadJobStatus.failed:
        return [
          TextButton(onPressed: onRetry, child: const Text('Retry')),
          IconButton(onPressed: onDismiss, icon: const Icon(Icons.close)),
        ];
      case DownloadJobStatus.complete:
      case DownloadJobStatus.cancelled:
        return [
          if (job.status == DownloadJobStatus.complete && job.failed > 0)
            TextButton(onPressed: onRetry, child: const Text('Retry')),
          IconButton(onPressed: onDismiss, icon: const Icon(Icons.close), tooltip: 'Done'),
        ];
    }
  }
}

/// The line under a download that lost tiles: how many, what a retry does,
/// and one tap to the same honest explanation the map band opens.
///
/// **Task 11.135.** Sized by its text rather than by a constant, and present
/// only while `failed > 0`, so a download that goes cleanly pays nothing for
/// it. Tapping opens [showTilesNotLoadingSheet] — the same words the Main Map
/// and this screen's own band lead to, because it is the same question.
/// **The line under a running download's bar** (task 11.346, item 6): how
/// fast it is going and how long is left, or, while MapTiler has asked every
/// download on the device to wait, that it is waiting and for how long. Null
/// when there is nothing yet to say (the first ten seconds of a download, and
/// elevation, whose rate nobody measures).
///
/// The rate is measured over the last minute, so it follows the network: a
/// download that moves from a fast link to a slow one says so within a
/// minute, and the time left with it.
String? jobPaceLine(DownloadJob job, {DateTime? now}) {
  final at = now ?? clock.now();
  final waiting = job.waitingUntil;
  if (waiting != null && waiting.isAfter(at)) {
    final left = waiting.difference(at);
    final when = left.inSeconds < 60
        ? 'about ${(left.inSeconds / 5).ceil() * 5} seconds'
        : 'about ${_minutes((left.inSeconds / 60).ceil())}';
    return 'Waiting: MapTiler asked this app to slow down. It carries on by '
        'itself in $when.';
  }
  final rate = job.tilesPerMinute;
  final timeLeft = job.timeLeft;
  if (rate == null || timeLeft == null) return null;
  final shown = rate >= 100 ? (rate / 10).round() * 10 : rate.round();
  final String left;
  if (timeLeft.inSeconds < 60) {
    left = 'less than a minute left';
  } else if (timeLeft.inMinutes < 90) {
    left = 'about ${_minutes((timeLeft.inSeconds / 60).ceil())} left';
  } else {
    final hours = timeLeft.inMinutes ~/ 60;
    final minutes = (timeLeft.inMinutes % 60 / 5).round() * 5;
    left = 'about $hours ${hours == 1 ? 'hour' : 'hours'}'
        '${minutes == 0 ? '' : ' ${_minutes(minutes)}'} left';
  }
  return 'About $shown tiles a minute · $left';
}

String _minutes(int n) => n == 1 ? '1 minute' : '$n minutes';

class _FailedTilesNote extends StatelessWidget {
  const _FailedTilesNote({super.key, required this.failed});

  final int failed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: () => showTilesNotLoadingSheet(context),
      borderRadius: BorderRadius.circular(6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.cloud_off_outlined, size: 14, color: scheme.onSurfaceVariant),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '${TileFetchHealth.notArrivedCount(failed)} '
              '${TileFetchHealth.retryFetchesOnlyWhatIsMissing}',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
            ),
          ),
          const SizedBox(width: 4),
          Icon(Icons.info_outline, size: 14, color: scheme.onSurfaceVariant),
        ],
      ),
    );
  }
}
