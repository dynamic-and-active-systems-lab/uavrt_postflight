// Copied from TriTrack (github not public)
// lib/features/map/services/offline_region_store.dart at commit 90967b6 on
// 2026-12-17; changes: cut loose from TriTrack's elevation store
// (viewshed/dem_tile_store.dart): removed EraseResult and eraseInPolygon
// (the Erase tool, not used here) and the elevation helpers
// demTilesNoOtherAreaCovers, demTilesInPolygonNoAreaCovers,
// demAreaIdsCovering and _demTilesNoAreaCovers; deleteRegion and
// reconcileWithDisk lost their demStore parameter, and an elevation area,
// which this app never makes, frees nothing on delete and is dropped by
// reconcile.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';

import '../models/offline_region.dart';
import 'geo_polygon.dart';
import 'offline_tile_downloader.dart' show TileXY;
import 'tile_cache.dart';

/// Abstraction over "is this map tile on disk, how big is it, and remove it"
/// so [OfflineRegionStore.reconcileWithDisk] and
/// [OfflineRegionStore.deleteRegion] can be tested without a real tile cache.
/// The default [TileCacheCounter] is backed by [TileCache].
abstract class TileCounter {
  Future<bool> tileExists(String sourceId, int z, int x, int y);
  Future<int> tileSizeBytes(String sourceId, int z, int x, int y);

  /// Removes the tile's file if it is there. Returns the bytes freed (0 when
  /// there was nothing to remove).
  Future<int> deleteTile(String sourceId, int z, int x, int y);
}

/// [TileCounter] backed by the real on-disk [TileCache].
class TileCacheCounter implements TileCounter {
  const TileCacheCounter();

  @override
  Future<bool> tileExists(String sourceId, int z, int x, int y) async =>
      (await TileCache.tileFile(sourceId, z, x, y)).exists();

  @override
  Future<int> tileSizeBytes(String sourceId, int z, int x, int y) async {
    final file = await TileCache.tileFile(sourceId, z, x, y);
    return await file.exists() ? file.length() : 0;
  }

  @override
  Future<int> deleteTile(String sourceId, int z, int x, int y) async {
    final file = await TileCache.tileFile(sourceId, z, x, y);
    if (!await file.exists()) return 0;
    final bytes = await file.length();
    await file.delete();
    return bytes;
  }
}

/// What [OfflineRegionStore.deleteRegion] removed.
class RegionDeleteResult {
  const RegionDeleteResult({
    required this.tilesDeleted,
    required this.bytesFreed,
    required this.tilesKeptForOthers,
  });

  /// Files actually removed.
  final int tilesDeleted;

  /// Bytes those files held.
  final int bytesFreed;

  /// Tiles the deleted area covered that were left on disk because another
  /// area still covers them.
  final int tilesKeptForOthers;
}

/// Persists the offline-coverage manifest (a list of [OfflineRegion]) to
/// `<base>/offline_regions.json`.
///
/// This manifest is the source of truth the UI reads to tell users exactly
/// what they have downloaded, so it must never lie. Two safeguards:
/// - All writes are serialized through one in-memory queue, shared by every
///   store object (task 11.347), so two screens writing at once can't
///   interleave and undo each other's change or corrupt the JSON.
/// - [reconcileWithDisk] recomputes every region's completion from what is
///   actually on disk, downgrading to `partial` / dropping empty regions.
///
/// **Tiles belong to no area.** Map tiles live in one tree, one file per
/// (source, zoom, x, y), and DEM tiles in one directory, one file per 0.1°
/// square; an area is only a polygon in this manifest. So two areas that
/// overlap hold the same files, and the file is on disk once. Everything
/// below that reasons about "this area's tiles" is reasoning about a set
/// that other areas may also claim — which is why [deleteRegion] subtracts
/// every other area first, and why [reconcileWithDisk] records how much of
/// an area's footprint is shared. Task 11.230.
///
/// [baseDirectory] is injectable for tests; defaults to the application
/// support directory.
class OfflineRegionStore {
  OfflineRegionStore({this.baseDirectory});

  /// Root under which `offline_regions.json` lives. Injected in tests.
  final Directory? baseDirectory;

  /// **One queue for every store**, not one per store object. Seven places
  /// in the app make their own `OfflineRegionStore()` (Rename and Delete in
  /// an area's menu, a finished download, the list's own reconcile, Erase,
  /// and the two retired-map clean-ups), so a queue per object kept nothing
  /// apart: one could read the list, another write it, and the first then
  /// write back what it had read. Task 11.347 watched that undo a rename, a
  /// delete and a finished download (`saved_areas_write_together_test.dart`).
  ///
  /// One queue for every store also queues stores of different folders
  /// together, which only tests have; it costs them nothing.
  static Future<void> _writeQueue = Future<void>.value();

  /// **For tests only: forget any write still waiting in the queue.**
  /// `flutter_test_config.dart` calls this before every test.
  ///
  /// A widget test runs on a fake clock: work started inside it moves only
  /// when the test pumps, and when the test ends it never moves again. So a
  /// write a screen starts near the end of a test (the saved-areas list
  /// reconciles whenever it is first shown) can be left part-way, holding
  /// the queue for good, and with one queue for the whole program **every
  /// later write in that test file would wait behind it, and hang** — what
  /// task 11.346 hit when it first tried this queue. Starting each test with
  /// an empty queue ends that: the stranded write belonged to a test that
  /// is over, and each test has its own folder (the fake app-files folder is
  /// new for every test), so nothing it might still write is shared.
  ///
  /// Inside one test the usual rule still holds: a write started on the
  /// fake clock needs pumps to finish, and a write waiting behind it waits
  /// too.
  @visibleForTesting
  static void debugForgetWriteQueue() {
    _writeQueue = Future<void>.value();
  }

  Future<File> _file() async {
    final base = baseDirectory ??
        Directory((await getApplicationSupportDirectory()).path);
    return File('${base.path}/offline_regions.json');
  }

  /// Runs [action] after any in-flight write completes, so writes never
  /// interleave. Returns [action]'s result.
  Future<T> _serialize<T>(Future<T> Function() action) {
    final completer = _writeQueue.then((_) => action());
    // Keep the queue alive even if this action throws, so a failed write
    // doesn't wedge every subsequent one.
    _writeQueue = completer.then((_) {}, onError: (_) {});
    return completer;
  }

  Future<List<OfflineRegion>> loadAll() async {
    final file = await _file();
    if (!await file.exists()) return [];
    final text = await file.readAsString();
    if (text.trim().isEmpty) return [];
    final list = jsonDecode(text) as List<Object?>;
    return [
      for (final e in list)
        OfflineRegion.fromJson(e as Map<String, Object?>),
    ];
  }

  Future<void> _writeAll(List<OfflineRegion> regions) async {
    final file = await _file();
    await file.parent.create(recursive: true);
    await file.writeAsString(
      const JsonEncoder.withIndent('  ')
          .convert([for (final r in regions) r.toJson()]),
    );
  }

  /// Inserts [region] or replaces the existing one with the same id.
  Future<void> upsert(OfflineRegion region) => _serialize(() async {
        final regions = await loadAll();
        final i = regions.indexWhere((r) => r.id == region.id);
        if (i >= 0) {
          regions[i] = region;
        } else {
          regions.add(region);
        }
        await _writeAll(regions);
      });

  /// Inserts or replaces the region with [id], built by [entry] from the one
  /// saved under that id now (null if none). The read happens inside the
  /// queue, so a change that was waiting ahead of this write (a rename, say)
  /// is what [entry] sees — reading first and then calling [upsert] would
  /// write over it. A finished download uses this. Task 11.347.
  Future<void> upsertWith(
    String id,
    OfflineRegion Function(OfflineRegion? saved) entry,
  ) =>
      _serialize(() async {
        final regions = await loadAll();
        final i = regions.indexWhere((r) => r.id == id);
        final region = entry(i >= 0 ? regions[i] : null);
        if (i >= 0) {
          regions[i] = region;
        } else {
          regions.add(region);
        }
        await _writeAll(regions);
      });

  /// Removes the region with [id], if present. **Touches no tile file** —
  /// this forgets an area; [deleteRegion] is what frees its storage.
  Future<void> remove(String id) => _serialize(() async {
        final regions = await loadAll()
          ..removeWhere((r) => r.id == id);
        await _writeAll(regions);
      });

  /// Gives the region with [id] a new [name]. A null or blank name clears it,
  /// and the list falls back to the kind's generic label. No-op for an
  /// unknown id.
  Future<void> rename(String id, String? name, {DateTime? now}) =>
      _serialize(() async {
        final regions = await loadAll();
        final i = regions.indexWhere((r) => r.id == id);
        if (i < 0) return;
        final trimmed = name?.trim();
        // `copyWith` cannot set a field back to null, so rebuild.
        final r = regions[i];
        regions[i] = OfflineRegion(
          id: r.id,
          kind: r.kind,
          name: (trimmed == null || trimmed.isEmpty) ? null : trimmed,
          polygon: r.polygon,
          sourceId: r.sourceId,
          minZoom: r.minZoom,
          maxZoom: r.maxZoom,
          cellSizeMeters: r.cellSizeMeters,
          tileTotal: r.tileTotal,
          tileCompleted: r.tileCompleted,
          status: r.status,
          sizeBytes: r.sizeBytes,
          sharedBytes: r.sharedBytes,
          sharedWithIds: r.sharedWithIds,
          createdAt: r.createdAt,
          updatedAt: now ?? DateTime.now(),
        );
        await _writeAll(regions);
      });

  // --- Which tiles an area covers ------------------------------------------

  /// Every map tile [region] covers, across its own zoom range. Empty for a
  /// DEM region or one with no zoom range.
  static Set<TileXY> tilesOf(OfflineRegion region) {
    if (region.kind != OfflineRegionKind.tiles) return const {};
    return GeoPolygon.tilesTouchingPolygon(
      polygon: region.polygon,
      zoomLevels: _zoomRange(region.minZoom, region.maxZoom),
    ).toSet();
  }

  /// The map tiles [region] covers that **no other tile area in [all] with
  /// the same tile source** also covers — the files deleting [region] may
  /// remove.
  ///
  /// Same source only, because a tile from a different source is a different
  /// file (`tiles/<sourceId>/...`) and cannot be shared. [all] may include
  /// [region] itself; it is skipped by id. The other areas' zoom ranges are
  /// honoured as written: an area covering zooms 12–14 does not protect a
  /// zoom-15 tile over the same ground, because it never counted that tile
  /// as its own and its completeness does not depend on it.
  static Set<TileXY> tilesNoOtherAreaCovers(
    OfflineRegion region,
    Iterable<OfflineRegion> all,
  ) {
    if (region.kind != OfflineRegionKind.tiles) return const {};
    return _tilesNoAreaCovers(
      tilesOf(region),
      region.sourceId ?? '',
      all,
      excludeId: region.id,
    );
  }

  /// The map tiles across [zoomLevels] within [polygon] that **no area in
  /// [all] with tile source [sourceId]** covers — the same rule as
  /// [tilesNoOtherAreaCovers], generalised to a shape a person drew rather
  /// than a saved area. Used by the Offline Data Map's Erase tool (task
  /// 11.231), which is not deleting one of [all] — it may not even overlap
  /// one.
  static Set<TileXY> tilesInPolygonNoAreaCovers({
    required List<LatLng> polygon,
    required List<int> zoomLevels,
    required String sourceId,
    required Iterable<OfflineRegion> all,
  }) =>
      _tilesNoAreaCovers(
        GeoPolygon.tilesInPolygon(polygon: polygon, zoomLevels: zoomLevels)
            .toSet(),
        sourceId,
        all,
      );

  static Set<TileXY> _tilesNoAreaCovers(
    Set<TileXY> mine,
    String sourceId,
    Iterable<OfflineRegion> all, {
    String? excludeId,
  }) {
    if (mine.isEmpty) return mine;
    final claimed = <TileXY>{};
    for (final other in all) {
      if (other.id == excludeId) continue;
      if (other.kind != OfflineRegionKind.tiles) continue;
      if (other.sourceId != sourceId) continue;
      claimed.addAll(tilesOf(other));
    }
    return mine.difference(claimed);
  }

  /// Ids of tile areas in [all] that still cover at least one tile in
  /// [reached] — what the Offline Data Map's Erase tool names as "kept for"
  /// when a drawn shape overlaps a saved area. Task 11.231.
  static Set<String> tileAreaIdsCovering(
    Set<TileXY> reached,
    String sourceId,
    Iterable<OfflineRegion> all,
  ) {
    final ids = <String>{};
    for (final r in all) {
      if (r.kind != OfflineRegionKind.tiles) continue;
      if (r.sourceId != sourceId) continue;
      if (tilesOf(r).intersection(reached).isNotEmpty) ids.add(r.id);
    }
    return ids;
  }

  // --- Delete ---------------------------------------------------------------

  /// Frees the storage of the area with [id] **without touching a tile any
  /// other area still covers**, drops its manifest entry, and reconciles.
  ///
  /// The other areas are read from the manifest *now*, not from anything
  /// recorded when the area was made — areas are added and removed after
  /// that. A tile no area claims at all is fair game: panning the map writes
  /// into the same tree (`cached_tile_provider.dart`), so the cache holds
  /// tiles nobody asked for by name, and those are unowned and re-downloadable
  /// (task 11.230's brief says so in as many words; this is not a bug).
  ///
  /// Returns what was removed. An unknown [id] removes nothing.
  Future<RegionDeleteResult> deleteRegion({
    required String id,
    required TileCounter tileCounter,
    DateTime? now,
  }) async {
    // Not inside `_serialize`: the file walk below can be long, and the
    // manifest writes it needs (`remove`, `reconcileWithDisk`) each take the
    // queue themselves.
    final regions = await loadAll();
    final region = regions.where((r) => r.id == id).firstOrNull;
    if (region == null) {
      return const RegionDeleteResult(
        tilesDeleted: 0,
        bytesFreed: 0,
        tilesKeptForOthers: 0,
      );
    }

    var deleted = 0;
    var bytes = 0;
    var kept = 0;
    switch (region.kind) {
      case OfflineRegionKind.tiles:
        final src = region.sourceId ?? '';
        final mine = tilesOf(region);
        final victims = tilesNoOtherAreaCovers(region, regions);
        kept = mine.length - victims.length;
        for (final t in victims) {
          final freed = await tileCounter.deleteTile(src, t.z, t.x, t.y);
          if (freed > 0) {
            deleted++;
            bytes += freed;
          }
        }
      case OfflineRegionKind.dem:
        // Field review app: there is no elevation store, so an elevation
        // area (which this app never makes) has no files to remove.
        break;
    }

    await remove(id);
    await reconcileWithDisk(tileCounter: tileCounter, now: now);
    return RegionDeleteResult(
      tilesDeleted: deleted,
      bytesFreed: bytes,
      tilesKeptForOthers: kept,
    );
  }

  // --- Reconcile ------------------------------------------------------------

  /// Recomputes every region's completion from disk truth:
  /// - tiles: counts existing tile files among the region's
  ///   [GeoPolygon.tilesTouchingPolygon] via [tileCounter];
  /// - dem: counts existing DEM tiles among those intersecting the polygon.
  ///
  /// Updates `tileTotal`/`tileCompleted`/`sizeBytes`, sets `status` to
  /// `complete` (all present), `partial` (some), and DROPS regions with zero
  /// remaining coverage. [now] stamps `updatedAt` on changed regions
  /// (defaults to [DateTime.now]).
  ///
  /// Also records, per region, how much of its `sizeBytes` is held by a tile
  /// some other region covers too (`sharedBytes`) and which regions those
  /// are (`sharedWithIds`) — the numbers the "Offline Data" list and the
  /// delete confirmation use to say what a delete would really free. The
  /// per-tile sizes are read once here and reused, so this costs the set
  /// arithmetic and no second walk of the disk.
  Future<void> reconcileWithDisk({
    required TileCounter tileCounter,
    DateTime? now,
  }) =>
      _serialize(() async {
        final stamp = now ?? DateTime.now();
        final regions = await loadAll();

        // Pass 1 — what is on disk, per region. Keys are `Object` so one
        // map shape serves both kinds: a `TileXY` prefixed by its source
        // for map tiles, a `DemTileId` for elevation. A key only ever
        // collides with a key of the same kind, since the two types are
        // never equal to each other.
        final present = <String, Map<Object, int>>{};
        final wantCount = <String, int>{};
        for (final region in regions) {
          final have = <Object, int>{};
          switch (region.kind) {
            case OfflineRegionKind.tiles:
              final src = region.sourceId ?? '';
              final want = tilesOf(region);
              for (final t in want) {
                if (await tileCounter.tileExists(src, t.z, t.x, t.y)) {
                  have[_SourcedTile(src, t)] =
                      await tileCounter.tileSizeBytes(src, t.z, t.x, t.y);
                }
              }
              wantCount[region.id] = want.length;
            case OfflineRegionKind.dem:
              // Field review app: no elevation store, so an elevation area
              // has nothing on disk and is dropped below.
              wantCount[region.id] = 0;
          }
          present[region.id] = have;
        }

        // Pass 2 — completion, and what each region shares with the others.
        // "Shares" is over tiles actually on disk: a tile neither area has
        // fetched yet is not storage, so it is not shared storage.
        final kept = <OfflineRegion>[];
        for (final region in regions) {
          final have = present[region.id]!;
          final total = wantCount[region.id]!;
          final completed = have.length;

          // Zero remaining coverage → drop the region entirely.
          if (completed == 0) continue;

          var size = 0;
          var shared = 0;
          final sharedWith = <String>[];
          final othersByKey = <Object, bool>{};
          for (final other in regions) {
            if (other.id == region.id || other.kind != region.kind) continue;
            final theirs = present[other.id]!;
            var overlaps = false;
            for (final key in theirs.keys) {
              if (have.containsKey(key)) {
                othersByKey[key] = true;
                overlaps = true;
              }
            }
            if (overlaps) sharedWith.add(other.id);
          }
          for (final entry in have.entries) {
            size += entry.value;
            if (othersByKey.containsKey(entry.key)) shared += entry.value;
          }

          final status = completed >= total
              ? OfflineRegionStatus.complete
              : OfflineRegionStatus.partial;

          final changed = region.tileTotal != total ||
              region.tileCompleted != completed ||
              region.sizeBytes != size ||
              region.sharedBytes != shared ||
              !_sameIds(region.sharedWithIds, sharedWith) ||
              region.status != status;

          kept.add(changed
              ? region.copyWith(
                  tileTotal: total,
                  tileCompleted: completed,
                  sizeBytes: size,
                  sharedBytes: shared,
                  sharedWithIds: sharedWith,
                  status: status,
                  updatedAt: stamp,
                )
              : region);
        }

        await _writeAll(kept);
      });

  static bool _sameIds(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static List<int> _zoomRange(int? minZoom, int? maxZoom) {
    if (minZoom == null || maxZoom == null || maxZoom < minZoom) {
      return const [];
    }
    return [for (var z = minZoom; z <= maxZoom; z++) z];
  }
}

/// A map tile plus the source it belongs to — the identity of one file in
/// the tile tree, so [OfflineRegionStore.reconcileWithDisk] can tell a tile
/// shared between two areas from the same coordinates at two sources.
class _SourcedTile {
  const _SourcedTile(this.sourceId, this.tile);
  final String sourceId;
  final TileXY tile;

  @override
  bool operator ==(Object other) =>
      other is _SourcedTile && other.sourceId == sourceId && other.tile == tile;

  @override
  int get hashCode => Object.hash(sourceId, tile);
}
