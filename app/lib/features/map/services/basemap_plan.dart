// Copied from TriTrack (github not public)
// lib/features/map/services/basemap_plan.dart at commit 90967b6 on
// 2026-12-17; changes: none.

import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../models/offline_region.dart';
import 'esri_key.dart';
import 'geo_polygon.dart';
import 'tile_sources.dart';
import 'us_outline.dart';

/// **Which map is drawn where** — task 11.349, Michael's map plan of
/// 2026-12-05, and since task 11.408 **one map style in a view at a time**
/// (Michael, 2026-12-14). One function, asked by every map in the app through
/// `BasemapLayers` (`base_map_layers.dart`), so no screen can decide it
/// differently.
///
/// - **While new online tiles are arriving, the whole view is the online
///   map**: inside the United States ([UsOutline], the map's center), USGS
///   by default with a switch to Esri; elsewhere, Esri. Terrain → Topo
///   (Esri's Outdoor abroad), Satellite → Imagery. There is no Street map
///   (task 11.351): USGS Topo and Esri's Outdoor both carry the roads. Saved
///   areas are not drawn over it, whoever saved them.
/// - **Only when they are not arriving** (no connection, or the service
///   refusing) **and a saved area is in view, the view is the saved map**:
///   the saved MapTiler tiles wherever there are any, the deepest saved zoom
///   enlarged past it, and gray everywhere else, holes included. The online
///   layer stays in place to notice when tiles arrive again, and draws
///   nothing ([BasemapChoice.streamedDrawn]).
/// - **Task 11.408's cause.** Until then the saved map was drawn over the
///   online one wherever a saved tile existed, online or not, so a view
///   north of Mount Elden showed this project's saved area, a band of the
///   online map where nothing was saved, and another project's saved area
///   above it: three blocks, two styles. Measured on the Mac's own saved
///   areas (the report in `TASK_COMMS.md`); no hole in an area was needed.
/// - **MapTiler is never streamed.** The saved layer reads the disk and
///   nothing else (`SavedTileProvider`); the streamed layer refuses any source
///   that is not for viewing only (`StreamedTileProvider`).
/// - **Offline, outside every saved area, the online map's own kept tiles
///   still draw** (task 11.355's cache of what was viewed): with no saved
///   area in view there is only one style to show.
class BasemapChoice {
  const BasemapChoice({
    required this.category,
    required this.inUnitedStates,
    required this.streamed,
    required this.saved,
    required this.coverage,
    required this.drawSaved,
    required this.tilesArriving,
  });

  final TileCategory category;

  /// Whether the map's center is inside the bundled United States outline.
  final bool inUnitedStates;

  /// The online map. Never a MapTiler source.
  final TileSource streamed;

  /// The project's saved map for [category]: MapTiler's.
  final TileSource saved;

  /// Where [saved] has been downloaded, and to which zooms.
  final SavedCoverage coverage;

  /// Whether the view is the saved map: no new tiles arriving, and a saved
  /// area in view. Never true while tiles arrive (task 11.408).
  final bool drawSaved;

  /// Whether new map tiles are arriving (`TileFetchHealth`). The app has no
  /// other sign of a connection, on purpose (`sync_schedule.dart`).
  final bool tilesArriving;

  /// Whether the online layer draws what it fetches. False while the saved
  /// map is the view: the layer still asks, so the map learns when tiles
  /// arrive again, and draws nothing, so the view stays one style.
  bool get streamedDrawn => !drawSaved;
}

/// The online source for [category] in the United States, by preference.
TileSource usgsFor(TileCategory category) => switch (category) {
  TileCategory.terrain => TileSources.usgsTopo,
  TileCategory.satellite => TileSources.usgsImagery,
};

/// The Esri source for [category].
TileSource esriFor(TileCategory category) => switch (category) {
  TileCategory.terrain => TileSources.esriTopo,
  TileCategory.satellite => TileSources.esriImagery,
};

/// The online map in the United States: USGS's or Esri's.
enum UsOnlineMap { usgs, esri }

/// **The decision.** Pure, so a test can ask it anything.
///
/// [visible] is the ground in view, or null before the map is laid out (then
/// any saved area of the type counts as in view).
///
/// [esriConfigured] is false in a build with no Esri key: the United States
/// then gets USGS whatever the preference, and elsewhere the Esri layer is
/// still chosen, draws nothing and says it is not set up
/// (`TileSources.esriNotConfiguredMessage`).
BasemapChoice chooseBasemap({
  required TileCategory category,
  required LatLng center,
  required UsOnlineMap usPreference,
  required bool tilesArriving,
  required List<OfflineRegion> regions,
  PolygonBounds? visible,
  bool esriConfigured = hasEsriKey,
  List<TileSource>? downloadable,
  List<TileSource>? esri,
}) {
  final inUs = UsOutline.contains(center);
  final streamed = inUs && (usPreference == UsOnlineMap.usgs || !esriConfigured)
      ? usgsFor(category)
      : esri == null
          ? esriFor(category)
          : esri.firstWhere((s) => s.category == category);
  final saved = (downloadable ?? TileSources.downloadable).firstWhere(
    (s) => s.category == category,
  );
  final coverage = SavedCoverage.of(regions, saved.id);
  final savedInView =
      !coverage.isEmpty && (visible == null || coverage.meets(visible));
  return BasemapChoice(
    category: category,
    inUnitedStates: inUs,
    streamed: streamed,
    saved: saved,
    coverage: coverage,
    drawSaved: !tilesArriving && savedInView,
    tilesArriving: tilesArriving,
  );
}

/// One saved area of one map layer: where it is and which zooms it holds.
class SavedArea {
  const SavedArea({
    required this.polygon,
    required this.bounds,
    required this.minZoom,
    required this.maxZoom,
    required this.complete,
  });

  final List<LatLng> polygon;
  final PolygonBounds bounds;
  final int minZoom;
  final int maxZoom;

  /// Every tile of the area is on the disk.
  final bool complete;
}

/// **Where a saved map may be drawn**, tile by tile (task 11.349 item 4).
///
/// A download keeps every tile that touches its area (task 11.348), so a tile
/// touching a saved area at one of its zooms is on the disk; deeper than the
/// area's deepest saved zoom, the saved tile above it is enlarged (task
/// 11.348's enlargement, kept inside the area). **Anywhere else the saved
/// layer draws nothing**, so offline the map turns gray where saved maps
/// stop: no enlarged lower-zoom tile spills past the edge, and no tile
/// fetched while panning before task 11.349 shows outside the areas.
class SavedCoverage {
  const SavedCoverage(this.areas);

  static const none = SavedCoverage([]);

  /// The saved areas of [sourceId] among [regions], finished or not.
  factory SavedCoverage.of(List<OfflineRegion> regions, String sourceId) {
    final areas = <SavedArea>[];
    for (final r in regions) {
      if (r.kind != OfflineRegionKind.tiles || r.sourceId != sourceId) continue;
      if (r.polygon.length < 3) continue;
      final minZoom = r.minZoom;
      final maxZoom = r.maxZoom;
      if (minZoom == null || maxZoom == null) continue;
      areas.add(SavedArea(
        polygon: r.polygon,
        bounds: GeoPolygon.boundingBox(r.polygon),
        minZoom: minZoom,
        maxZoom: maxZoom,
        complete: r.status == OfflineRegionStatus.complete,
      ));
    }
    return SavedCoverage(areas);
  }

  final List<SavedArea> areas;

  bool get isEmpty => areas.isEmpty;

  /// A short signature, for the tile layer to notice the coverage changed and
  /// ask again for the tiles it has drawn (a new area, a deleted one).
  String get signature => [
    for (final a in areas)
      '${a.bounds.minLat},${a.bounds.minLon},${a.bounds.maxLat},'
          '${a.bounds.maxLon},${a.minZoom},${a.maxZoom},${a.complete}',
  ].join(';');

  /// What the saved layer may do at tile ([z], [x], [y]).
  SavedTileRule ruleFor(int z, int x, int y) {
    final tile = tileBounds(z, x, y);
    var draw = false;
    int? enlargeFrom;
    for (final a in areas) {
      if (!_overlaps(tile, a.bounds)) continue;
      if (z >= a.minZoom && z <= a.maxZoom) {
        draw = true;
      } else if (z > a.maxZoom) {
        enlargeFrom = math.max(enlargeFrom ?? a.maxZoom, a.maxZoom);
      }
    }
    if (draw) return const SavedTileRule.saved();
    if (enlargeFrom != null) return SavedTileRule.enlarge(enlargeFrom);
    return const SavedTileRule.nothing();
  }

  /// Whether any saved area is inside [bounds] at all: whether the saved
  /// map can be the view there (task 11.408), and its credit and mark.
  bool meets(PolygonBounds bounds) => areas.any((a) => _overlaps(a.bounds, bounds));

  /// The ground tile ([z], [x], [y]) covers, in Web Mercator.
  static PolygonBounds tileBounds(int z, int x, int y) {
    final n = math.pow(2, z).toDouble();
    double lat(int row) {
      final m = math.pi * (1 - 2 * row / n);
      return math.atan((math.exp(m) - math.exp(-m)) / 2) * 180 / math.pi;
    }

    return PolygonBounds(
      minLat: lat(y + 1),
      maxLat: lat(y),
      minLon: x / n * 360 - 180,
      maxLon: (x + 1) / n * 360 - 180,
    );
  }

  /// Overlap with some area, not merely a shared edge: a tile that only
  /// meets an area along a line was never downloaded with it.
  static bool _overlaps(PolygonBounds a, PolygonBounds b) =>
      a.minLat < b.maxLat &&
      a.maxLat > b.minLat &&
      a.minLon < b.maxLon &&
      a.maxLon > b.minLon;
}

/// What the saved layer does at one tile.
class SavedTileRule {
  const SavedTileRule.saved() : enlargeFromZoom = null, draws = true;
  const SavedTileRule.enlarge(int fromZoom)
    : enlargeFromZoom = fromZoom,
      draws = true;
  const SavedTileRule.nothing() : enlargeFromZoom = null, draws = false;

  /// Whether anything is drawn here.
  final bool draws;

  /// When set, the tile is not saved at its own zoom; the saved tile above
  /// it at this zoom (or the nearest saved one above that) is enlarged.
  final int? enlargeFromZoom;
}
