// Copied from TriTrack (github not public)
// lib/features/map/widgets/base_map_layers.dart at commit 90967b6 on
// 2026-12-17; changes: no Riverpod: BasemapLayers, BasemapCredit and
// BasemapCreditLayer take the map type as a parameter and listen to the
// saved areas (OfflineRegions) and TileFetchHealth themselves;
// watchBasemapChoice and its two providers became basemapChoiceFor, which
// uses Esri online everywhere (TriTrack uses USGS by default inside the
// United States); contour lines removed.

import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../models/offline_region.dart';
import '../state/offline_regions.dart';
import '../services/basemap_plan.dart';
import '../services/cached_tile_provider.dart';
import '../services/geo_polygon.dart';
import '../services/tile_fetch_health.dart';
import '../services/tile_sources.dart';
import 'map_furniture.dart';
import 'offline_gray_words.dart';

/// **The base map, for every map in the app** (task 11.349): the online map
/// while its tiles arrive, and the saved map when they do not and a saved
/// area is in view — one map style in a view at a time (task 11.408).
///
/// One widget, placed first among a `FlutterMap`'s children, so the maps
/// (the Map, the position estimate, the Record preview, the Offline Data Map
/// and the project-area picker; *Take on map* too, until task 11.395) cannot decide differently
/// which map is drawn where; `tile_user_agent_test.dart` holds this the only
/// file in `lib/` that builds a `TileLayer`. It reads the map's own camera,
/// so it follows the map as it moves, and the decision is
/// [chooseBasemap]'s.
///
/// **A map with an `initialCameraFit` must start at the fit's center**
/// (`initialCenter`), task 11.353. flutter_map applies a fit only after the
/// first frame, and this widget asks for that frame's tiles at whatever the
/// camera says then: flutter_map's default (Kyiv) or the whole-world
/// placeholder are both outside the United States, so a map fitted to ground
/// in Oregon asked Esri for a screenful of tiles nobody saw. The Position
/// screen and the Record preview did; their tests hold it.
///
/// **[contours]: contour lines over the Satellite map** (task 11.344), drawn
/// on the device from elevation ([ContourTileProvider]). Only the Map asks
/// for them; on the other five maps the map is a backdrop to one task.
class BasemapLayers extends StatelessWidget {
  const BasemapLayers({super.key, required this.category});

  /// Terrain or Satellite: the map-type switch's choice, which TriTrack read
  /// from its settings provider.
  final TileCategory category;

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    final center = camera.center;
    final visible = boundsOf(camera.visibleBounds);
    return _WithBasemapInputs(
      builder: (context, failing, regions) {
        final choice = basemapChoiceFor(
          category: category,
          regions: regions,
          center: center,
          visible: visible,
          tilesArriving: !failing,
        );
        final streamed = choice.streamed;
        final drawn = choice.streamedDrawn;
        final saved = choice.saved;
        return Stack(
          children: [
            // Under every tile, so it shows only through the gray (task
            // 11.356): words that vanish wherever a tile draws.
            const OfflineGrayWords(),
            TileLayer(
              // Keyed by whether it draws, so the online map coming back as
              // the view asks for its tiles afresh (most from the cache of
              // viewed tiles, which the asking kept filled).
              key: ValueKey(
                'basemap-streamed-${streamed.id}${drawn ? '' : '-hidden'}',
              ),
              urlTemplate: streamed.urlTemplate,
              tileDimension: streamed.tileSize,
              zoomOffset: streamed.zoomOffset.toDouble(),
              maxNativeZoom: streamed.maxNativeZoom ?? streamed.maxZoom,
              maxZoom: streamed.maxZoom.toDouble(),
              tileProvider: StreamedTileProvider(
                source: streamed,
                draws: drawn,
              ),
            ),
            if (choice.drawSaved)
              TileLayer(
                key: ValueKey('basemap-saved-${saved.id}'),
                urlTemplate: saved.urlTemplate,
                tileDimension: saved.tileSize,
                maxZoom: saved.maxZoom.toDouble(),
                additionalOptions: {'coverage': choice.coverage.signature},
                tileProvider: SavedTileProvider(
                  source: saved,
                  coverage: choice.coverage,
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Field review app: rebuilds [builder] when tiles stop or start arriving and
/// when the saved areas change, the two things TriTrack's providers watched.
class _WithBasemapInputs extends StatelessWidget {
  const _WithBasemapInputs({required this.builder});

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

/// [chooseBasemap] for this app (TriTrack's `watchBasemapChoice`, without
/// Riverpod). **Field review app: Esri is the online map everywhere**,
/// inside the United States too, where TriTrack shows USGS by default; one
/// online provider keeps one credit and one key.
BasemapChoice basemapChoiceFor({
  required TileCategory category,
  required List<OfflineRegion> regions,
  required LatLng center,
  required bool tilesArriving,
  PolygonBounds? visible,
}) =>
    chooseBasemap(
      category: category,
      center: center,
      usPreference: UsOnlineMap.esri,
      tilesArriving: tilesArriving,
      visible: visible,
      regions: regions,
    );

/// **Whether the saved (downloaded) map is the view** (task 11.394 item 6;
/// since task 11.408 it is the whole view or none of it), for a map-type
/// switch's mark. The same decision the layers and their credit make, so the
/// mark, the credit and the map cannot disagree.
bool savedMapShown(BasemapChoice choice) => choice.drawSaved;

/// **The credit for what [BasemapLayers] draws**, for a map with no band of
/// its own to put it in (task 11.350 item 1): the Record preview, *Take on
/// map*, the Offline Data Map and the project-area picker.
///
/// The same [MapAttribution] the Map shows — its wrapping, its "ⓘ" and its
/// "Powered by Esri" — naming the maps in view from [creditedSources], the
/// decision the layers themselves make. Esri's terms ask for the credit and
/// "Powered by Esri" on the map; USGS's and MapTiler's ask for theirs.
///
/// [center] and [visible] are the map's camera now, so a screen that can read
/// its own camera passes them; a screen that cannot uses [BasemapCreditLayer]
/// instead, which reads them from inside the map.
class BasemapCredit extends StatelessWidget {
  const BasemapCredit({
    super.key,
    required this.category,
    required this.center,
    this.visible,
  });

  final TileCategory category;
  final LatLng center;

  /// The ground in view, or null before the map is laid out (then any saved
  /// area counts as in view).
  final PolygonBounds? visible;

  @override
  Widget build(BuildContext context) {
    return _WithBasemapInputs(
      builder: (context, failing, regions) {
        final credits = creditedSources(
          basemapChoiceFor(
            category: category,
            regions: regions,
            center: center,
            visible: visible,
            tilesArriving: !failing,
          ),
        );
        final source = credits.first;
        final also = credits.sublist(1);
        return MapAttribution(
          source: source,
          also: also,
          onShowDetails: () => showMapAttributionSheet(
            context,
            source,
            also: also,
          ),
        );
      },
    );
  }
}

/// [BasemapCredit] as a child of a `FlutterMap`, along its bottom edge: it
/// reads the map's own camera, so it follows the map with nothing for the
/// screen to wire up. Not turned with a rotated map (a `FlutterMap`'s
/// non-layer children never are). [above] is drawn directly over the credit,
/// for a screen with one thing of its own on that edge, so the two share a
/// column and neither can cover the other.
class BasemapCreditLayer extends StatelessWidget {
  const BasemapCreditLayer({super.key, required this.category, this.above});

  final TileCategory category;
  final Widget? above;

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    final b = camera.visibleBounds;
    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (above != null) ...[
              Center(child: above),
              const SizedBox(height: 4),
            ],
            BasemapCredit(
              category: category,
              center: camera.center,
              visible: boundsOf(b),
            ),
          ],
        ),
      ),
    );
  }
}

/// The map a credit line must name for [choice]: the one map style in view
/// (task 11.408), the saved one while it is the view, the online one
/// otherwise. A list so a screen's credit line keeps its shape: the first is
/// the map, the rest are maps also drawn, and since task 11.408 there are
/// none.
List<TileSource> creditedSources(BasemapChoice choice) =>
    [choice.drawSaved ? choice.saved : choice.streamed];

/// [bounds] as [PolygonBounds].
PolygonBounds boundsOf(LatLngBounds bounds) => PolygonBounds(
      minLat: bounds.south,
      minLon: bounds.west,
      maxLat: bounds.north,
      maxLon: bounds.east,
    );

/// The map's visible ground as [PolygonBounds], or null before it is laid
/// out (a `MapController`'s camera throws until then).
PolygonBounds? visibleBoundsOf(MapController controller) {
  try {
    return boundsOf(controller.camera.visibleBounds);
  } catch (_) {
    return null;
  }
}
