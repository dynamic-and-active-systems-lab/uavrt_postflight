// Copied from TriTrack (github not public)
// lib/features/map/services/offline_tile_downloader.dart at commit 90967b6
// on 2026-12-17; changes: none.

import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;

import '../../../core/net/request_deadline.dart';
import 'tile_cache.dart';
import 'tile_request_pacer.dart';
import 'tile_request_tally.dart';
import 'tile_user_agent.dart';
import 'tile_sources.dart';

/// A tile coordinate (slippy-map convention: z/x/y).
///
/// Two values are equal when they name the same tile, so a `Set<TileXY>` is
/// a set of tiles — which is what task 11.230's "the tiles one area covers
/// that no other area covers" needs to be.
class TileXY {
  const TileXY(this.z, this.x, this.y);
  final int z;
  final int x;
  final int y;

  @override
  bool operator ==(Object other) =>
      other is TileXY && other.z == z && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(z, x, y);

  @override
  String toString() => 'TileXY($z/$x/$y)';
}

/// Standard slippy-map (Web Mercator) tile math — the same convention every
/// provider in [TileSources] and `flutter_map` itself uses.
abstract final class SlippyMap {
  static int lonToTileX(double lonDeg, int z) =>
      (((lonDeg + 180.0) / 360.0) * (1 << z)).floor().clamp(0, (1 << z) - 1);

  static int latToTileY(double latDeg, int z) {
    final latRad = latDeg * math.pi / 180.0;
    final y = (1 -
            math.log(math.tan(latRad) + 1 / math.cos(latRad)) / math.pi) /
        2 *
        (1 << z);
    return y.floor().clamp(0, (1 << z) - 1);
  }

  /// Fractional tile X for [lonDeg] at zoom [z] (the integer part is the tile
  /// column, the fraction locates a point within it). Inverse of [tileXToLon].
  static double lonToTileXFrac(double lonDeg, int z) =>
      (lonDeg + 180.0) / 360.0 * (1 << z);

  /// Fractional tile Y for [latDeg] at zoom [z]. Inverse of [tileYToLat].
  static double latToTileYFrac(double latDeg, int z) {
    final latRad = latDeg * math.pi / 180.0;
    return (1 - math.log(math.tan(latRad) + 1 / math.cos(latRad)) / math.pi) /
        2 *
        (1 << z);
  }

  /// Longitude (degrees) of the left (west) edge of tile column [x] at zoom
  /// [z]. Pass a fractional value (e.g. `x + 0.5`) to get an interior point —
  /// the tile *center* longitude is `tileXToLon(x + 0.5, z)`.
  static double tileXToLon(num x, int z) => x / (1 << z) * 360.0 - 180.0;

  /// Latitude (degrees) of the top (north) edge of tile row [y] at zoom [z].
  /// The tile *center* latitude is `tileYToLat(y + 0.5, z)`. Inverse of
  /// [latToTileY].
  static double tileYToLat(num y, int z) {
    final n = math.pi - 2.0 * math.pi * y / (1 << z);
    return 180.0 / math.pi * math.atan(0.5 * (math.exp(n) - math.exp(-n)));
  }

  /// All tiles covering [minLat]..[maxLat] / [minLon]..[maxLon] at each zoom
  /// in [zoomLevels].
  static List<TileXY> tilesForBounds({
    required double minLat,
    required double minLon,
    required double maxLat,
    required double maxLon,
    required List<int> zoomLevels,
  }) {
    final tiles = <TileXY>[];
    for (final z in zoomLevels) {
      final xMin = lonToTileX(minLon, z);
      final xMax = lonToTileX(maxLon, z);
      // Latitude tile Y decreases as latitude increases (north).
      final yMin = latToTileY(maxLat, z);
      final yMax = latToTileY(minLat, z);
      for (var x = xMin; x <= xMax; x++) {
        for (var y = yMin; y <= yMax; y++) {
          tiles.add(TileXY(z, x, y));
        }
      }
    }
    return tiles;
  }
}

/// Tallied result of a [OfflineTileDownloader.downloadTiles] /
/// [OfflineTileDownloader.downloadRegion] run.
class TileDownloadResult {
  const TileDownloadResult({
    required this.completed,
    required this.failed,
    required this.total,
  });

  /// Cached + successfully downloaded tiles.
  final int completed;

  /// Tiles that still failed after their retries (network, HTTP or write
  /// failure).
  final int failed;

  /// Total tiles attempted.
  final int total;

  /// A region is only fully successful when every tile succeeded.
  bool get isFullSuccess => failed == 0 && completed >= total;
}

/// How a running download is going, for its card (task 11.346, item 6).
class TileDownloadProgress {
  const TileDownloadProgress({
    required this.done,
    required this.total,
    this.tilesPerMinute,
    this.waitingUntil,
  });

  /// Tiles attempted so far, the cached ones included, out of [total].
  final int done;
  final int total;

  /// Map tiles fetched over the last minute (or since the first request, if
  /// that is shorter). Null until there is enough to say anything: ten
  /// seconds of requests.
  final double? tilesPerMinute;

  /// Set while every download on the device is waiting because MapTiler
  /// answered "too many requests" (429).
  final DateTime? waitingUntil;

  /// The tiles still to fetch at [tilesPerMinute]; null when the rate is.
  Duration? get timeLeft {
    final rate = tilesPerMinute;
    if (rate == null || rate <= 0) return null;
    final left = total - done;
    if (left <= 0) return Duration.zero;
    return Duration(seconds: (left / rate * 60).ceil());
  }
}

/// Where a download keeps its tiles: the shared tile cache on disk in the
/// app ([DiskTileStore]). Tests on a fake clock pass one in memory, because
/// real file I/O never completes inside a fake clock.
abstract interface class TileStore {
  Future<bool> has(String sourceId, TileXY tile);
  Future<void> put(String sourceId, TileXY tile, List<int> bytes);
}

/// The shared tile cache (`tile_cache.dart`), which the live map reads.
class DiskTileStore implements TileStore {
  const DiskTileStore();

  @override
  Future<bool> has(String sourceId, TileXY t) async =>
      (await TileCache.tileFile(sourceId, t.z, t.x, t.y)).exists();

  @override
  Future<void> put(String sourceId, TileXY t, List<int> bytes) async {
    final file = await TileCache.tileFile(sourceId, t.z, t.x, t.y);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes);
  }
}

/// What one request for one tile came to.
enum _Answer {
  /// Fetched and written.
  downloaded,

  /// Not worth asking again: refused (403), missing (404), a write that
  /// failed, or a build with no key.
  failed,

  /// Worth asking again later: a network error, a timeout, a server error
  /// (5xx, 408).
  retry,

  /// MapTiler said too many requests (429): everybody waits, then this tile
  /// is asked again later.
  tooMany,
}

/// Downloads and caches map tiles into the shared tile cache — the "Manage
/// Offline Maps" download-by-extent action, and (via [downloadTiles]) the
/// polygon-shaped downloads driven by the app-level download manager.
/// A tile already on disk is never requested again, so re-runs (e.g. after
/// adding a zoom level) cost only the new tiles.
abstract final class OfflineTileDownloader {
  /// **Requests kept in flight by one download** (task 11.346), each next
  /// one starting the moment one finishes.
  ///
  /// **Chosen from a measurement**, Mac, 2026-11-02, 509 MapTiler Topo
  /// tiles nobody had asked for before: the first byte took 967 ms at the
  /// median and 1.5 s for the slowest tenth; receiving the tile took 3 ms
  /// and writing it under 1 ms. To reach the 900-a-minute limit (15 a second)
  /// at a second each, 15 must be out at once; 16 leaves the limiter, not
  /// the waiting, as what sets the pace. **What would make this wrong:**
  /// MapTiler drawing a new tile much more slowly, which raises the number
  /// needed, or answering more slowly the more it is asked at once, which
  /// the after-measurement in task 11.346's report looks at.
  static const maxInFlight = 16;

  /// The waits before each further try of the tiles that failed for a
  /// reason that may pass (a dropped connection, a server error, a 429).
  /// Three tries after the first; what still fails is reported as failed.
  static const retryWaits = [
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 15),
  ];

  /// Downloads [source]'s tiles for the given bounds/zooms into the shared
  /// tile cache. Calls [onProgress] after each tile attempt (cached hits
  /// count too, so the bar always reaches [total]). Checks [isCancelled]
  /// between tiles and stops early if it returns true. [client] is injectable
  /// for tests; defaults to a plain [http.Client].
  static Future<TileDownloadResult> downloadRegion({
    required TileSource source,
    required double minLat,
    required double minLon,
    required double maxLat,
    required double maxLon,
    required List<int> zoomLevels,
    void Function(int done, int total)? onProgress,
    bool Function()? isCancelled,
    http.Client? client,
  }) {
    final tiles = SlippyMap.tilesForBounds(
      minLat: minLat,
      minLon: minLon,
      maxLat: maxLat,
      maxLon: maxLon,
      zoomLevels: zoomLevels,
    );
    return downloadTiles(
      tiles: tiles,
      source: source,
      onProgress: onProgress,
      isCancelled: isCancelled,
      client: client,
    );
  }

  /// Same as [downloadRegion] but takes an explicit tile list, so callers
  /// (e.g. a polygon-shaped download) can pass exactly the tiles they want
  /// rather than every tile in a bounding box.
  ///
  /// **Task 11.346.** Tiles already on disk are counted first, without a
  /// request. The rest go out as a steady stream, [maxInFlight] at a time,
  /// each one through [pacer] — by default the one limit every MapTiler
  /// download on the device shares ([TileRequestPacer.mapTiler]); a source
  /// that is not MapTiler's has none. Tiles that failed for a reason that
  /// may pass are asked again after each of [retryWaits]. [onStatus] gets
  /// the rate, time left and any wait MapTiler asked for, after every tile
  /// and once a second.
  static Future<TileDownloadResult> downloadTiles({
    required List<TileXY> tiles,
    required TileSource source,
    void Function(int done, int total)? onProgress,
    void Function(TileDownloadProgress progress)? onStatus,
    bool Function()? isCancelled,
    http.Client? client,
    TileRequestPacer? pacer,
    @visibleForTesting TileStore store = const DiskTileStore(),
    @visibleForTesting int inFlight = maxInFlight,
    @visibleForTesting List<Duration> retryWaits = retryWaits,
  }) async {
    // **Bounded, like everything else this app sends** (task 11.61). A tile is
    // a small request: 30 seconds for the tile server to say anything, and no
    // byte for 60 aborts it. Before this, a tile host that accepted the
    // connection and then went quiet stalled a region download indefinitely on
    // Android, Windows and Linux, with the progress bar frozen on the tile that
    // hung and nothing saying why.
    //
    // **Deliberately not `createPlatformHttpClient`**, which is the *server*
    // seam and carries decisions that are about the server — App Transport
    // Security, and the refusal of an address this device will not use. A tile
    // host is neither, and moving third-party tile traffic onto NSURLSession is
    // a separate question nobody has asked. What both seams share is the
    // deadline, which is the thing this task owns.
    final httpClient = client ?? withRequestDeadlines(http.Client());
    final limiter = pacer ?? pacerFor(source);
    bool cancelled() => isCancelled?.call() ?? false;

    var done = 0;
    var failed = 0;
    DateTime? firstRequest;
    // When each tile fetched in the last minute arrived: the rate.
    final arrivals = Queue<DateTime>();

    TileDownloadProgress status() {
      final now = clock.now();
      while (arrivals.isNotEmpty &&
          now.difference(arrivals.first) > const Duration(minutes: 1)) {
        arrivals.removeFirst();
      }
      double? rate;
      final since = firstRequest == null ? null : now.difference(firstRequest!);
      if (since != null && since >= const Duration(seconds: 10)) {
        final span = since > const Duration(minutes: 1)
            ? const Duration(minutes: 1)
            : since;
        rate = arrivals.length / (span.inMilliseconds / 60000);
      }
      final waiting = limiter?.waitingUntil.value;
      return TileDownloadProgress(
        done: done,
        total: tiles.length,
        tilesPerMinute: rate,
        waitingUntil: waiting != null && waiting.isAfter(now) ? waiting : null,
      );
    }

    void report() {
      onProgress?.call(done, tiles.length);
      if (onStatus != null) onStatus(status());
    }

    report();

    // Tiles already on disk: counted, never requested.
    final pending = <TileXY>[];
    const chunk = 64;
    for (var i = 0; i < tiles.length; i += chunk) {
      if (cancelled()) {
        return TileDownloadResult(
          completed: done - failed,
          failed: failed,
          total: tiles.length,
        );
      }
      final part = tiles.skip(i).take(chunk).toList();
      final have = await Future.wait(part.map((t) => store.has(source.id, t)));
      for (var j = 0; j < part.length; j++) {
        if (have[j]) {
          done++;
        } else {
          pending.add(part[j]);
        }
      }
      report();
    }

    // Task 11.341: a build with no MapTiler key asks nobody. This, not the
    // empty key in the URL, is what keeps a test or the nightly from
    // spending a MapTiler request (`tile_hosts_test.dart`).
    //
    // Task 11.349: and a map for viewing only (USGS, Esri) is never
    // downloaded, by whatever path it was handed here. Esri's terms allow its
    // tiles for viewing only outside its own SDKs; a saved area is MapTiler's
    // alone. Refused before any request, the same way.
    if (!source.isConfigured || source.viewOnly) {
      done += pending.length;
      failed += pending.length;
      report();
      return TileDownloadResult(
        completed: done - failed,
        failed: failed,
        total: tiles.length,
      );
    }

    final ticker = onStatus == null
        ? null
        : Timer.periodic(const Duration(seconds: 1), (_) => onStatus(status()));
    try {
      var round = pending;
      for (var attempt = 0; round.isNotEmpty; attempt++) {
        final again = <TileXY>[];
        // **A steady stream** (task 11.346, item 2): [inFlight] workers each
        // take the next tile the moment their last one is answered, so one
        // slow tile holds up nothing but itself.
        var next = 0;
        Future<void> worker() async {
          while (!cancelled()) {
            if (next >= round.length) return;
            final tile = round[next++];
            // Canceled while waiting for its turn: never asked, so not
            // counted, like every tile behind it.
            if (limiter != null &&
                !await limiter.acquire(isCancelled: isCancelled)) {
              return;
            }
            firstRequest ??= clock.now();
            final answer = await _fetchOne(httpClient, source, store, tile,
                limiter: limiter);
            switch (answer) {
              case _Answer.downloaded:
                done++;
                arrivals.add(clock.now());
              case _Answer.failed:
                done++;
                failed++;
              case _Answer.retry:
              case _Answer.tooMany:
                again.add(tile);
            }
            report();
          }
        }

        final workers = math.min(inFlight, round.length);
        await Future.wait([for (var i = 0; i < workers; i++) worker()]);

        if (again.isEmpty) break;
        if (cancelled() || attempt >= retryWaits.length) {
          // Asked and not answered with a tile: failed, as before retries.
          done += again.length;
          failed += again.length;
          report();
          break;
        }
        final wake = clock.now().add(retryWaits[attempt]);
        while (!cancelled() && clock.now().isBefore(wake)) {
          final left = wake.difference(clock.now());
          await Future<void>.delayed(
            left > const Duration(seconds: 1) ? const Duration(seconds: 1) : left,
          );
        }
        if (cancelled()) {
          // Canceled during the wait: these were asked and failed.
          done += again.length;
          failed += again.length;
          report();
          break;
        }
        round = again;
      }
    } finally {
      ticker?.cancel();
    }
    return TileDownloadResult(
      completed: done - failed,
      failed: failed,
      total: tiles.length,
    );
  }

  /// The limit a download from [source] goes through: the one every
  /// MapTiler download on the device shares, or none for a source that is
  /// not MapTiler's.
  static TileRequestPacer? pacerFor(TileSource source) =>
      source.needsMapTilerKey ? TileRequestPacer.mapTiler : null;

  static Future<_Answer> _fetchOne(
    http.Client client,
    TileSource source,
    TileStore store,
    TileXY t, {
    TileRequestPacer? limiter,
  }) async {
    final url = TileCache.buildUrl(source, t.z, t.x, t.y);
    final http.Response response;
    // Counted when it is sent, answered or not (task 11.345).
    TileRequestTally.instance.recordRequestTo(url);
    try {
      // **This is the request task 11.134 measured going out as
      // `Dart/3.12 (dart:io)`** — the SDK's default, because nothing passed
      // headers, on the one path in the app that asks for thousands of tiles
      // at a time. A tile provider can block a library default, and a block
      // here would present as a region download that silently failed every
      // tile. MapTiler's key accepts only the app's own (task 11.341).
      response =
          await client.get(Uri.parse(url), headers: tileRequestHeaders());
    } catch (_) {
      // A network blip, a timeout: asked again after the others.
      return _Answer.retry;
    }
    final code = response.statusCode;
    if (code == 429) {
      limiter?.slowDown(
        retryAfter:
            TileRequestPacer.parseRetryAfter(response.headers['retry-after']),
      );
      return _Answer.tooMany;
    }
    limiter?.succeeded();
    if (code == 200) {
      try {
        await store.put(source.id, t, response.bodyBytes);
        return _Answer.downloaded;
      } catch (_) {
        // A full or unwritable disk does not get better by asking again.
        return _Answer.failed;
      }
    }
    if (code == 408 || code >= 500) return _Answer.retry;
    return _Answer.failed;
  }

  /// Estimated tile count for a region — shown before starting so the user
  /// can choose a smaller extent or fewer zoom levels rather than kicking off
  /// an unexpectedly huge download.
  /// How many tiles [minLat]..[maxLat] × [minLon]..[maxLon] covers at
  /// [zoomLevels] — **counted, never enumerated.**
  ///
  /// **Task 11.103 found this the hard way.** It used to call
  /// `SlippyMap.tilesForBounds(...).length`, which builds the whole list to
  /// measure it. The Offline Data Map's "new selection" seeds a box covering
  /// 60% of whatever is on screen, so a person who has pinched out to see
  /// where they are and then taps it asks this to allocate a `TileXY` for
  /// every tile on the visible planet at zooms 12–16 — on the UI thread. That
  /// is hundreds of millions of objects, and the app does not come back.
  ///
  /// Nothing about the number needed the list. It is one multiplication per
  /// zoom level, and the count is what every caller wanted; the only caller
  /// of the list form is the downloader, which is bounded by a polygon a
  /// person has confirmed. Found because a change to that screen's default
  /// zoom took its own test suite from under a second to four minutes.
  ///
  /// **Exact for a rectangle**, which is what a project's area is, since a
  /// saved area keeps every tile it touches
  /// (`GeoPolygon.tilesTouchingPolygon`); high for any other shape.
  static int estimateTileCount({
    required double minLat,
    required double minLon,
    required double maxLat,
    required double maxLon,
    required List<int> zoomLevels,
  }) {
    var total = 0;
    for (final z in zoomLevels) {
      final across = SlippyMap.lonToTileX(maxLon, z) -
          SlippyMap.lonToTileX(minLon, z) +
          1;
      // Tile Y decreases as latitude increases (north), so max latitude is
      // the smaller Y — the same inversion `tilesForBounds` handles.
      final down =
          SlippyMap.latToTileY(minLat, z) - SlippyMap.latToTileY(maxLat, z) + 1;
      if (across <= 0 || down <= 0) continue;
      total += across * down;
    }
    return total;
  }
}
