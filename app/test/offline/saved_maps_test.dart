// Tests for the changes made to TriTrack's saved-map code in this app: the
// elevation store cut out of the store and the download manager, the
// manager without Riverpod, the layer ticks without elevation, and the
// screen's own download of a drawn area.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'dart:typed_data';

import 'package:uavrt_field_review/features/analysis/png.dart';
import 'package:uavrt_field_review/features/map/models/offline_region.dart';
import 'package:uavrt_field_review/features/map/services/offline_region_store.dart';
import 'package:uavrt_field_review/features/map/services/tile_cache.dart';
import 'package:uavrt_field_review/features/map/services/tile_sources.dart';
import 'package:uavrt_field_review/features/map/state/download_manager.dart';
import 'package:uavrt_field_review/features/map/widgets/base_map_layers.dart';
import 'package:uavrt_field_review/features/map/widgets/offline_region_actions.dart';
import 'package:uavrt_field_review/features/offline/screens/offline_maps_screen.dart';
import 'package:uavrt_field_review/features/offline/widgets/offline_layer_choice.dart';
import 'package:uavrt_field_review/terrain/dem_tile_store.dart';

/// A tile counter over a set held in memory: TriTrack's tests' approach.
class MemoryTiles implements TileCounter {
  final Map<String, int> files = {};
  String _k(String s, int z, int x, int y) => '$s/$z/$x/$y';
  void put(String s, int z, int x, int y, [int bytes = 100]) =>
      files[_k(s, z, x, y)] = bytes;

  @override
  Future<bool> tileExists(String s, int z, int x, int y) async =>
      files.containsKey(_k(s, z, x, y));
  @override
  Future<int> tileSizeBytes(String s, int z, int x, int y) async =>
      files[_k(s, z, x, y)] ?? 0;
  @override
  Future<int> deleteTile(String s, int z, int x, int y) async =>
      files.remove(_k(s, z, x, y)) ?? 0;
}

OfflineRegion area(
  String id,
  List<LatLng> polygon, {
  OfflineRegionKind kind = OfflineRegionKind.tiles,
  String sourceId = 'maptiler_satellite',
}) {
  final t = DateTime.utc(2026, 12, 17);
  return OfflineRegion(
    id: id,
    kind: kind,
    polygon: polygon,
    sourceId: kind == OfflineRegionKind.tiles ? sourceId : null,
    minZoom: kind == OfflineRegionKind.tiles ? 10 : null,
    maxZoom: kind == OfflineRegionKind.tiles ? 10 : null,
    tileTotal: 1,
    tileCompleted: 1,
    status: OfflineRegionStatus.complete,
    sizeBytes: 0,
    createdAt: t,
    updatedAt: t,
  );
}

// A small square near Flagstaff, and one overlapping half of it.
final square = [
  const LatLng(35.20, -111.70),
  const LatLng(35.20, -111.60),
  const LatLng(35.10, -111.60),
  const LatLng(35.10, -111.70),
];
final overlapping = [
  const LatLng(35.20, -111.65),
  const LatLng(35.20, -111.50),
  const LatLng(35.10, -111.50),
  const LatLng(35.10, -111.65),
];

/// A source this keyless test build may fetch from (TriTrack's test does the
/// same: the MapTiler sources refuse before the fake client is asked).
TileSource testSource(String id) => TileSource(
      id: id,
      name: 'Test',
      category: TileCategory.satellite,
      urlTemplate: 'https://tiles.test.invalid/$id/{z}/{x}/{y}.png',
      attribution: 'test',
    );

Future<void> pollUntil(bool Function() done) async {
  for (var i = 0; i < 1000 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('saved-area store without the elevation store', () {
    late Directory dir;
    late OfflineRegionStore store;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('uavrt_store_');
      addTearDown(() => dir.deleteSync(recursive: true));
      store = OfflineRegionStore(baseDirectory: dir);
    });

    test('reconcile keeps an area with tiles and drops an elevation area',
        () async {
      final tiles = MemoryTiles();
      for (final t in OfflineRegionStore.tilesOf(area('a', square))) {
        tiles.put('maptiler_satellite', t.z, t.x, t.y);
      }
      await store.upsert(area('a', square));
      await store.upsert(area('e', square, kind: OfflineRegionKind.dem));
      await store.reconcileWithDisk(tileCounter: tiles);
      final saved = await store.loadAll();
      expect(saved.map((r) => r.id), ['a']);
      expect(saved.single.status, OfflineRegionStatus.complete);
      expect(saved.single.sizeBytes, greaterThan(0));
    });

    test('delete frees only the tiles no other area covers', () async {
      final tiles = MemoryTiles();
      final a = area('a', square), b = area('b', overlapping);
      final all = {
        ...OfflineRegionStore.tilesOf(a),
        ...OfflineRegionStore.tilesOf(b),
      };
      for (final t in all) {
        tiles.put('maptiler_satellite', t.z, t.x, t.y);
      }
      await store.upsert(a);
      await store.upsert(b);
      final onlyA = OfflineRegionStore.tilesNoOtherAreaCovers(a, [a, b]);
      final result = await store.deleteRegion(id: 'a', tileCounter: tiles);
      expect(result.tilesDeleted, onlyA.length);
      expect(result.tilesKeptForOthers,
          OfflineRegionStore.tilesOf(a).length - onlyA.length);
      expect(tiles.files.length, all.length - onlyA.length);
      expect((await store.loadAll()).map((r) => r.id), ['b']);
    });
  });

  group('download manager', () {
    test('downloads an area, saves the tiles and records the area', () async {
      final manager = DownloadManager();
      addTearDown(manager.dispose);
      // The area's elevation comes with its tiles: a made-up flat terrain
      // tile at 2100 m (terrarium: R * 256 + G + B / 256 - 32768).
      final demDir = Directory.systemTemp.createTempSync('uavrt_dem_');
      addTearDown(() => demDir.deleteSync(recursive: true));
      manager.demStore = DemTileStore(baseDirectory: demDir);
      final flat = Uint8List(256 * 256 * 4);
      for (var i = 0; i < flat.length; i += 4) {
        flat.setAll(i, [136, 52, 0, 255]);
      }
      final terrain = encodePngRgba(256, 256, flat);
      final asked = <Uri>[];
      final elevationAsked = <Uri>[];
      manager.debugConfigureForTesting(
        httpClient: MockClient((request) async {
          if (request.url.host == 's3.amazonaws.com') {
            elevationAsked.add(request.url);
            return http.Response.bytes(terrain, 200);
          }
          asked.add(request.url);
          return http.Response.bytes([1, 2, 3], 200);
        }),
        sourceById: testSource,
      );
      var notified = 0;
      manager.addListener(() => notified++);
      final id = manager.enqueueTiles(
        polygon: square,
        sourceId: 'test_layer',
        minZoom: 10,
        maxZoom: 10,
        name: 'Flagstaff',
      );
      await pollUntil(() =>
          manager.jobs.isNotEmpty && manager.jobs.single.isTerminal);
      final job = manager.jobs.single;
      expect(job.status, DownloadJobStatus.complete);
      expect(job.failed, 0);
      expect(job.done, job.total);
      expect(asked.length, job.total);
      expect(elevationAsked, isNotEmpty);
      expect(elevationAsked.first.path, startsWith('/elevation-tiles-prod/terrarium/12/'));
      expect(await manager.demStore.elevationAt(35.15, -111.65), 2100);
      expect(notified, greaterThan(0));
      // The tile asked for is on the disk where the saved map reads it.
      final seg = asked.first.pathSegments; // test_layer/z/x/y.png
      final file = await TileCache.tileFile(
        'test_layer',
        int.parse(seg[1]),
        int.parse(seg[2]),
        int.parse(seg[3].split('.').first),
      );
      expect(await file.exists(), isTrue);
      final saved = await OfflineRegionStore().loadAll();
      expect(saved.single.id, id);
      expect(saved.single.name, 'Flagstaff');
      expect(saved.single.kind, OfflineRegionKind.tiles);
      expect(saved.single.status, OfflineRegionStatus.complete);
    });

    test('an elevation area cannot be updated', () {
      expect(updateRegion(area('e', square, kind: OfflineRegionKind.dem)),
          isFalse);
    });
  });

  group('downloading a drawn area', () {
    test('queues one job per ticked layer under one name', () async {
      final manager = DownloadManager();
      addTearDown(manager.dispose);
      manager.debugConfigureForTesting(
        httpClient: MockClient((_) async => http.Response.bytes([1], 200)),
        sourceById: testSource,
      );
      final ids = startAreaDownload(
        manager,
        polygon: square,
        choice: OfflineLayerChoice.defaults,
        name: '  Ponui flight  ',
        now: DateTime.utc(2026, 12, 17),
      );
      expect(ids.length, TileSources.downloadable.length);
      final prefix = ids.first.substring(0, ids.first.indexOf('-tiles-'));
      expect(ids.every((i) => i.startsWith(prefix)), isTrue);
      expect(manager.jobs.map((j) => j.name).toSet(), {'Ponui flight'});
      expect(manager.jobs.map((j) => j.minZoom).toSet(),
          {OfflineMapsScreen.minZoom});
      await pollUntil(() => manager.jobs.every((j) => j.isTerminal));
    });

    test('the layer ticks fetch no elevation', () {
      final choice = OfflineLayerChoice.defaults;
      expect(choice.elevation, isFalse);
      expect(OfflineLayerChoice.nothing.isEmpty, isTrue);
      final estimate = OfflineLayerEstimate(
        countTiles: (z) => 10 * z.length,
        minZoom: 2,
        maxZoom: 16,
        elevationTiles: 99,
      );
      final mapOnly = [
        for (final s in TileSources.downloadable)
          s.estimateBytes(estimate.tilesFor(choice, s)),
      ].fold(0, (a, b) => a + b);
      expect(estimate.bytes(choice), mapOnly);
    });
  });

  group('which map is drawn', () {
    test('Esri online outside the United States, MapTiler saved', () {
      final choice = basemapChoiceFor(
        category: TileCategory.satellite,
        regions: const [],
        center: const LatLng(-41.29, 174.78), // Wellington
        tilesArriving: true,
      );
      expect(choice.streamed.id, TileSources.esriImagery.id);
      expect(choice.saved.id, TileSources.mapTilerSatellite.id);
      expect(choice.drawSaved, isFalse);
    });

    test('with no tiles arriving, a saved area in view is the view', () {
      final choice = basemapChoiceFor(
        category: TileCategory.satellite,
        regions: [area('a', square)],
        center: const LatLng(35.15, -111.65),
        tilesArriving: false,
      );
      expect(choice.drawSaved, isTrue);
      expect(creditedSources(choice).single.id,
          TileSources.mapTilerSatellite.id);
    });
  });
}
