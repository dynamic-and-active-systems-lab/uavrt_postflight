// Copied from TriTrack (github not public) test/features/map/services/basemap_plan_test.dart at commit 90967b6 on
// 2026-12-17; changes: package imports renamed from tritrack to
// uavrt_field_review.

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:uavrt_field_review/features/map/models/offline_region.dart';
import 'package:uavrt_field_review/features/map/services/basemap_plan.dart';
import 'package:uavrt_field_review/features/map/services/geo_polygon.dart';
import 'package:uavrt_field_review/features/map/services/tile_sources.dart';

/// **Task 11.349 item 2: which map is drawn where**, asked of the one
/// function every map uses (`chooseBasemap`); since task 11.408, one map style
/// in a view at a time.
void main() {
  const flagstaff = LatLng(35.243422, -111.638815);
  const vancouver = LatLng(49.25, -123.10);

  // A 10 × 10 km area around the comparison point, saved for Terrain only,
  // at zoom 2–16, as a project's download records it.
  OfflineRegion area(String sourceId, {OfflineRegionStatus? status}) =>
      OfflineRegion(
        id: 'area-$sourceId',
        kind: OfflineRegionKind.tiles,
        name: 'Elden',
        sourceId: sourceId,
        minZoom: 2,
        maxZoom: 16,
        polygon: const [
          LatLng(35.20, -111.69),
          LatLng(35.20, -111.58),
          LatLng(35.29, -111.58),
          LatLng(35.29, -111.69),
        ],
        tileTotal: 100,
        tileCompleted: 100,
        status: status ?? OfflineRegionStatus.complete,
        sizeBytes: 1,
        createdAt: DateTime.utc(2026, 12, 5),
        updatedAt: DateTime.utc(2026, 12, 5),
      );

  BasemapChoice choose({
    TileCategory category = TileCategory.terrain,
    LatLng center = flagstaff,
    UsOnlineMap us = UsOnlineMap.usgs,
    bool arriving = true,
    List<OfflineRegion> regions = const [],
    PolygonBounds? visible,
    bool esri = true,
  }) =>
      chooseBasemap(
        category: category,
        center: center,
        usPreference: us,
        tilesArriving: arriving,
        regions: regions,
        visible: visible,
        esriConfigured: esri,
      );

  group('online, outside any downloaded area', () {
    test('in the United States: USGS by default, Terrain on USGS Topo, '
        'Satellite on USGS Imagery', () {
      expect(choose(category: TileCategory.terrain).streamed, TileSources.usgsTopo);
      expect(choose(category: TileCategory.satellite).streamed,
          TileSources.usgsImagery);
      expect(choose().inUnitedStates, isTrue);
    });

    test('in the United States, switched to Esri: Esri for each type', () {
      for (final (category, source) in [
        (TileCategory.terrain, TileSources.esriTopo),
        (TileCategory.satellite, TileSources.esriImagery),
      ]) {
        expect(choose(category: category, us: UsOnlineMap.esri).streamed, source);
      }
    });

    test('elsewhere: Esri, whatever the United States switch says', () {
      for (final us in UsOnlineMap.values) {
        final choice = choose(center: vancouver, us: us);
        expect(choice.inUnitedStates, isFalse);
        expect(choice.streamed, TileSources.esriTopo);
      }
    });

    test('a build with no Esri key: USGS in the United States even when Esri '
        'is chosen; elsewhere still Esri, which then says it is not set up',
        () {
      expect(choose(us: UsOnlineMap.esri, esri: false).streamed,
          TileSources.usgsTopo);
      expect(choose(center: vancouver, esri: false).streamed,
          TileSources.esriTopo);
    });

    test('nothing saved: no saved layer', () {
      final choice = choose();
      expect(choice.drawSaved, isFalse);
      expect(choice.saved, TileSources.mapTilerTopo);
    });
  });

  group('inside a downloaded area: one map style in a view (task 11.408)', () {
    // The view the Map frames the area in, and a view 25 km west of it.
    const inView = PolygonBounds(
      minLat: 35.22,
      minLon: -111.66,
      maxLat: 35.27,
      maxLon: -111.61,
    );
    const awayView = PolygonBounds(
      minLat: 35.22,
      minLon: -111.95,
      maxLat: 35.27,
      maxLon: -111.90,
    );

    test('while tiles arrive, the online map is the whole view: no saved map '
        'over it, and it draws every tile (watched red against task 11.349\'s '
        'saved-over-online)', () {
      for (final visible in [inView, null]) {
        final choice = choose(regions: [area('maptiler_topo')], visible: visible);
        expect(choice.drawSaved, isFalse);
        expect(choice.streamedDrawn, isTrue);
      }
    });

    test('with no tiles arriving and a saved area in view, the saved map is '
        'the view and the online layer draws nothing', () {
      for (final visible in [inView, null]) {
        final choice = choose(
          regions: [area('maptiler_topo')],
          arriving: false,
          visible: visible,
        );
        expect(choice.drawSaved, isTrue);
        expect(choice.streamedDrawn, isFalse,
            reason: 'one style: the online map\'s kept tiles must not show '
                'through the saved map\'s holes');
      }
    });

    test('with no tiles arriving and no saved area in view, the online map\'s '
        'own kept tiles stay the view', () {
      final choice = choose(
        regions: [area('maptiler_topo')],
        arriving: false,
        visible: awayView,
      );
      expect(choice.drawSaved, isFalse);
      expect(choice.streamedDrawn, isTrue);
    });

    test('only the saved map of the type showing', () {
      final choice = choose(
        category: TileCategory.satellite,
        regions: [area('maptiler_topo')],
        arriving: false,
      );
      expect(choice.drawSaved, isFalse,
          reason: 'Terrain was saved, Satellite was not');
    });
  });

  group('where the saved map may draw (item 4, the gray edge)', () {
    final coverage = SavedCoverage.of([area('maptiler_topo')], 'maptiler_topo');

    // The comparison point is in zoom-16 tile 12444 / 25904, and 25 km west
    // of it is tile 12395 / 25904 (computed from the coordinates).
    const inX = 12444, inY = 25904, outX = 12395;
    test('a tile of the area at a saved zoom is drawn from the disk', () {
      final rule = coverage.ruleFor(16, inX, inY);
      expect(rule.draws, isTrue);
      expect(rule.enlargeFromZoom, isNull);
    });

    test('past the deepest saved zoom, inside the area, the tile above is '
        'enlarged', () {
      final rule = coverage.ruleFor(18, inX * 4, inY * 4);
      expect(rule.draws, isTrue);
      expect(rule.enlargeFromZoom, 16);
    });

    test('outside the area nothing is drawn, at any zoom, so offline the map '
        'is gray there', () {
      for (final (z, x, y) in [
        (16, outX, inY),
        (18, outX * 4, inY * 4),
        (13, outX >> 3, inY >> 3),
      ]) {
        expect(coverage.ruleFor(z, x, y).draws, isFalse, reason: 'zoom $z');
      }
    });
  });
}
