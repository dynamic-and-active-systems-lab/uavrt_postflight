// Copied from TriTrack (github not public)
// lib/features/map/providers/download_manager.dart at commit 90967b6 on
// 2026-12-17; changes: a ChangeNotifier with one shared instance
// (DownloadManager.instance) and a jobs list, in place of the Riverpod
// keep-alive provider and its state; no separate elevation job: removed
// enqueueDem and _runDem, and since 2026-12-19 the tiles job fetches the
// area's elevation after its tiles (_fillElevation, _runDem's loop); a
// failed job's message is the fixed
// sentence TriTrack falls back to, since its describeFailure is tied to its
// sync code.

import 'dart:collection';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../models/offline_region.dart';
import '../services/geo_polygon.dart' show GeoPolygon;
import '../services/offline_region_store.dart';
import '../services/offline_tile_downloader.dart';
import '../services/tile_sources.dart';
import '../../../terrain/dem_tile_fetcher.dart';
import '../../../terrain/dem_tile_store.dart';

/// What an app-level download job fetches.
enum DownloadJobKind { tiles, dem }

/// A job's lifecycle state. `paused` is only ever entered/exited by the
/// manager's app-lifecycle observer (backgrounded while running); `queued`
/// covers both "never started" and "resumed, waiting its turn."
enum DownloadJobStatus { queued, running, paused, complete, failed, cancelled }

/// One user-requested download (either a tile region or a DEM region). A
/// single "download this area" action from the UI enqueues one job per kind
/// (Phase C sends tiles and dem as separate jobs).
///
/// `done`/`failed` are honest per-tile tallies, not just a fraction: `failed`
/// is only ever 0 once every attempted tile succeeded, so the UI can show
/// "Completed with N failures" distinctly from a clean completion. `error` is
/// set only for a hard failure (nothing succeeded, or an exception outside
/// the per-tile loop).
class DownloadJob {
  const DownloadJob({
    required this.id,
    required this.kind,
    required this.polygon,
    this.name,
    this.sourceId,
    this.minZoom,
    this.maxZoom,
    this.status = DownloadJobStatus.queued,
    this.total = 0,
    this.done = 0,
    this.failed = 0,
    this.error,
    this.tilesPerMinute,
    this.waitingUntil,
  });

  final String id;
  final DownloadJobKind kind;
  final List<LatLng> polygon;
  final String? name;

  /// Tiles only.
  final String? sourceId;
  final int? minZoom;
  final int? maxZoom;

  final DownloadJobStatus status;
  final int total;
  final int done;
  final int failed;
  final String? error;

  /// Map tiles fetched a minute, measured over the last minute; null until
  /// there is enough to say (task 11.346). Tiles only.
  final double? tilesPerMinute;

  /// Set while this download, with every other map download on the device,
  /// is waiting because MapTiler answered "too many requests" (task 11.346).
  final DateTime? waitingUntil;

  /// The tiles still to fetch at [tilesPerMinute]; null when the rate is.
  Duration? get timeLeft => TileDownloadProgress(
        done: done,
        total: total,
        tilesPerMinute: tilesPerMinute,
      ).timeLeft;

  bool get isTerminal =>
      status == DownloadJobStatus.complete ||
      status == DownloadJobStatus.failed ||
      status == DownloadJobStatus.cancelled;

  DownloadJob copyWith({
    DownloadJobStatus? status,
    int? total,
    int? done,
    int? failed,
    String? error,
    bool clearError = false,
    double? tilesPerMinute,
    DateTime? waitingUntil,
    bool clearPace = false,
  }) =>
      DownloadJob(
        id: id,
        kind: kind,
        polygon: polygon,
        name: name,
        sourceId: sourceId,
        minZoom: minZoom,
        maxZoom: maxZoom,
        status: status ?? this.status,
        total: total ?? this.total,
        done: done ?? this.done,
        failed: failed ?? this.failed,
        error: clearError ? null : (error ?? this.error),
        tilesPerMinute:
            clearPace ? tilesPerMinute : (tilesPerMinute ?? this.tilesPerMinute),
        waitingUntil:
            clearPace ? waitingUntil : (waitingUntil ?? this.waitingUntil),
      );
}

/// App-level download queue: runs tile/DEM downloads independent of any
/// dialog or screen, so navigating within the app never kills an in-flight
/// download (only backgrounding the whole app pauses it — see class doc on
/// [didChangeAppLifecycleState]).
///
/// `keepAlive`d and never tied to a widget's lifetime. Phase C screens
/// `ref.watch(downloadManagerProvider)` for the job list (id, kind,
/// status, done/total/failed, error) and call [enqueueTiles]/[enqueueDem]/
/// [cancel]/[retry]/[resume] to drive it — no other public surface is
/// needed.
class DownloadManager extends ChangeNotifier with WidgetsBindingObserver {
  /// Field review app: one manager for the app, in place of TriTrack's
  /// keep-alive Riverpod provider. Screens listen to it for [jobs].
  DownloadManager() {
    WidgetsBinding.instance.addObserver(this);
  }

  static final DownloadManager instance = DownloadManager();

  /// The jobs, in the order they were first queued. What TriTrack's
  /// provider state was.
  List<DownloadJob> jobs = const [];

  final Map<String, DownloadJob> _jobs = {};
  final Set<String> _cancelled = {};
  final Queue<String> _queue = Queue<String>();
  bool _appBackgrounded = false;
  int _running = 0;

  /// **How many downloads run at once** (task 11.346, item 5): the three map
  /// layers and the elevation of one area. Until this task they ran one
  /// after another. Measured on the Mac against MapTiler, 2026-11-02, three
  /// layers of 509 tiles each on fresh areas of the same size: 835 tiles a
  /// minute one after another, 872 together, because each layer's slowest
  /// last few tiles no longer hold up the next layer. Every map layer still
  /// goes through the one 900-a-minute limit (`tile_request_pacer.dart`),
  /// so running together can never ask MapTiler for more; on a connection
  /// slow enough that one layer cannot reach the limit alone, it is the
  /// difference between reaching it and not.
  static const maxRunningJobs = 4;

  /// **Jobs finish one at a time.** Finishing writes the saved-areas list,
  /// and [_store] is a new `OfflineRegionStore` each time; until task 11.347
  /// each store had its own one-write-at-a-time queue, which therefore never
  /// covered two jobs. With the
  /// layers running together two can finish at once; each then read the
  /// list, added itself and wrote it back, and a test finishing four layers
  /// together kept one of them, five runs in five. Task 11.347 then fixed
  /// it at the source: the store's queue is now one for every store, which
  /// also keeps a rename or a delete from another screen apart from a
  /// finishing job. Finishing one at a time stays because it keeps each
  /// job's own steps together (its write, its reconcile, then its status).
  Future<void> _finishing = Future<void>.value();


  // Testing-only injection seam: lets tests substitute a fake HTTP client so
  // job-lifecycle tests never touch the network. Both tile fetches and DEM
  // (terrain-tile) fetches go through http, so one client covers both.
  // Production code never sets this, so the services fall back to their real
  // defaults.
  http.Client? _httpClientOverride;

  // Testing-only, beside the client above: a source for a job's id that a
  // build with no MapTiler key may fetch from (task 11.341). Without it every
  // test build's sources refuse before the fake client is ever asked.
  TileSource Function(String id)? _sourceByIdOverride;

  // Testing-only: what a finished job's reconcile reads the disk through, so
  // a test can hold that reconcile part-way while other screens write the
  // saved-areas list (task 11.347). Production always reads the tile cache.
  TileCounter? _tileCounterOverride;

  @visibleForTesting
  void debugConfigureForTesting({
    http.Client? httpClient,
    TileSource Function(String id)? sourceById,
    TileCounter? tileCounter,
  }) {
    _httpClientOverride = httpClient;
    _sourceByIdOverride = sourceById;
    _tileCounterOverride = tileCounter;
  }

  OfflineRegionStore get _store => OfflineRegionStore();

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Backgrounding the app (not merely navigating within it) pauses any
  /// running job at its next cooperative checkpoint; resuming re-queues
  /// whatever was paused. True OS backgrounding (app fully killed) is out of
  /// scope for this phase — the UI is expected to tell the user to keep the
  /// app open.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
        _appBackgrounded = true;
      case AppLifecycleState.resumed:
        _appBackgrounded = false;
        for (final job in _jobs.values.toList()) {
          if (job.status == DownloadJobStatus.paused) {
            _setJob(job.copyWith(status: DownloadJobStatus.queued));
            _queue.add(job.id);
          }
        }
        _pump();
      case AppLifecycleState.detached:
        break;
    }
  }

  /// Whether a job with [id] is queued, running or paused — the states in
  /// which enqueueing it again would be a second copy of the same download.
  bool isInFlight(String id) {
    final job = _jobs[id];
    return job != null && !job.isTerminal;
  }

  /// **Re-queuing an existing id is how a saved area is downloaded again**
  /// (task 11.230's "Update"): the job carries the area's own id, so
  /// [_finishJob] upserts the same manifest entry. Two things that has to
  /// get right, both found by reading this class rather than by a report:
  /// a still-running job with that id must not be queued twice, and a
  /// cancellation left in [_cancelled] from the area's *first* download
  /// would stop the second one at its first tile.
  bool _admit(String jobId) {
    if (isInFlight(jobId)) return false;
    _cancelled.remove(jobId);
    return true;
  }

  /// Enqueues a tile-region download over [polygon] across
  /// `[minZoom, maxZoom]` and starts the queue if idle. Returns the job id.
  /// Passing the [id] of a job already in flight returns that id and queues
  /// nothing — ask [isInFlight] first to tell the two apart.
  String enqueueTiles({
    required List<LatLng> polygon,
    required String sourceId,
    required int minZoom,
    required int maxZoom,
    String? name,
    String? id,
  }) {
    final jobId = id ?? 'tiles-${DateTime.now().microsecondsSinceEpoch}';
    if (!_admit(jobId)) return jobId;
    _setJob(DownloadJob(
      id: jobId,
      kind: DownloadJobKind.tiles,
      polygon: polygon,
      name: name,
      sourceId: sourceId,
      minZoom: minZoom,
      maxZoom: maxZoom,
    ));
    _queue.add(jobId);
    _pump();
    return jobId;
  }

  /// Cooperatively cancels job [jobId]. A queued/paused job is cancelled
  /// immediately; a running job stops at its next per-tile checkpoint.
  void cancel(String jobId) {
    _cancelled.add(jobId);
    final job = _jobs[jobId];
    if (job == null) return;
    if (job.status == DownloadJobStatus.queued ||
        job.status == DownloadJobStatus.paused) {
      _queue.remove(jobId);
      _setJob(job.copyWith(status: DownloadJobStatus.cancelled));
    }
  }

  /// Re-queues a failed or cancelled job from scratch (progress counters
  /// reset; already-downloaded tiles are skipped again as cache hits).
  void retry(String jobId) {
    final job = _jobs[jobId];
    if (job == null) return;
    _cancelled.remove(jobId);
    _setJob(job.copyWith(
      status: DownloadJobStatus.queued,
      done: 0,
      failed: 0,
      total: 0,
      clearError: true,
    ));
    _queue.add(jobId);
    _pump();
  }

  /// Re-queues a job the lifecycle observer paused. (Auto-resume also
  /// happens on app resume; this lets the UI offer an explicit control too.)
  void resume(String jobId) {
    final job = _jobs[jobId];
    if (job == null || job.status != DownloadJobStatus.paused) return;
    _cancelled.remove(jobId);
    _setJob(job.copyWith(status: DownloadJobStatus.queued));
    _queue.add(jobId);
    _pump();
  }

  void _setJob(DownloadJob job) {
    _jobs[job.id] = job;
    jobs = List.unmodifiable(_jobs.values);
    notifyListeners();
  }

  /// Starts queued jobs, up to [maxRunningJobs] at once; each one that
  /// ends starts the next.
  void _pump() {
    while (_queue.isNotEmpty &&
        _running < maxRunningJobs &&
        !_appBackgrounded) {
      final jobId = _queue.removeFirst();
      final job = _jobs[jobId];
      if (job == null || job.status == DownloadJobStatus.cancelled) continue;
      _running++;
      _run(job).whenComplete(() {
        _running--;
        _pump();
      });
    }
  }

  bool _shouldStop(String jobId) =>
      _cancelled.contains(jobId) || _appBackgrounded;

  Future<void> _run(DownloadJob job) async {
    _setJob(job.copyWith(status: DownloadJobStatus.running));
    try {
      // Field review app: the map tiles job also fetches the area's
      // elevation (_fillElevation); there is no separate elevation job.
      await _runTiles(job.id);
    } catch (e) {
      final current = _jobs[job.id];
      if (current == null) return;
      // `error` is rendered verbatim by the job card on the Offline Data Map
      // screen ("Failed — …"), so the sentence a person reads is composed
      // here, where the code knows what was being downloaded. A raw `$e`
      // here put an HTTP or filesystem exception on that card.
      // Field review app: TriTrack's `describeFailure` is tied to its sync
      // code, so the fallback sentence is used as it stands.
      const message = 'Could not finish downloading these map tiles; those '
          'already downloaded are kept. Check your connection and tap Retry.';
      _setJob(
        current.copyWith(status: DownloadJobStatus.failed, error: message),
      );
    }
  }

  Future<void> _runTiles(String jobId) async {
    final job = _jobs[jobId]!;
    final zoomLevels = [for (var z = job.minZoom!; z <= job.maxZoom!; z++) z];
    final tiles = GeoPolygon.tilesTouchingPolygon(polygon: job.polygon, zoomLevels: zoomLevels);
    final source = (_sourceByIdOverride ?? TileSources.byId)(job.sourceId!);
    _setJob(_jobs[jobId]!.copyWith(total: tiles.length));

    final result = await OfflineTileDownloader.downloadTiles(
      tiles: tiles,
      source: source,
      onStatus: (p) {
        final current = _jobs[jobId];
        if (current == null) return;
        _setJob(current.copyWith(
          done: p.done,
          total: p.total,
          tilesPerMinute: p.tilesPerMinute,
          waitingUntil: p.waitingUntil,
          clearPace: true,
        ));
      },
      isCancelled: () => _shouldStop(jobId),
      client: _httpClientOverride,
    );

    // Field review app (2026-12-19, Michael: the terrain should be part of
    // the maps that get downloaded): the area's elevation follows its map
    // tiles in the same job, as TriTrack's _runDem fetches it (terrarium
    // tiles into the elevation store), so the Google Earth export can put
    // the flight at its true altitude offline. A square that fails is left
    // for the next download of the area; it does not fail the map tiles.
    await _fillElevation(jobId);

    await _finishJob(
      jobId,
      done: result.completed,
      failed: result.failed,
      total: result.total,
    );
  }

  /// The elevation store; replaced in tests.
  DemTileStore demStore = DemTileStore();

  /// TriTrack's _runDem loop, inside the map tiles job.
  Future<void> _fillElevation(String jobId) async {
    final job = _jobs[jobId];
    if (job == null || _shouldStop(jobId)) return;
    final List<DemTileId> missing;
    try {
      missing = await demStore.missingTilesForPolygon(job.polygon);
    } catch (_) {
      return; // no elevation store here; the map tiles stand
    }
    final cache = TerrainTileCache();
    for (final id in missing) {
      if (_shouldStop(jobId)) break;
      try {
        final grid = await DemTileFetcher.fetchTile(
          id,
          client: _httpClientOverride,
          isCancelled: () => _shouldStop(jobId),
          cache: cache,
        );
        await demStore.saveTile(id, grid);
      } catch (_) {
        // Left for the next download of this area.
      }
    }
  }

  /// Maps a finished attempt to a terminal state and persists the manifest.
  ///
  /// [DownloadJobStatus] itself has no `partial` value: a job is `complete`
  /// once it finished attempting every tile (even if some individually
  /// failed — `failed`/`total` on the job say how many), and only `failed`
  /// when NOTHING succeeded. The finer complete/partial/failed distinction
  /// the manifest needs lives on [OfflineRegion.status] instead, computed
  /// from the same counts.
  Future<void> _finishJob(
    String jobId, {
    required int done,
    required int failed,
    required int total,
  }) {
    final finished = _finishing.then(
      (_) => _finishJobNow(jobId, done: done, failed: failed, total: total),
    );
    _finishing = finished.then((_) {}, onError: (_) {});
    return finished;
  }

  Future<void> _finishJobNow(
    String jobId, {
    required int done,
    required int failed,
    required int total,
  }) async {
    final job = _jobs[jobId]?.copyWith(clearPace: true);
    if (job == null) return;

    if (_appBackgrounded) {
      // Don't re-queue here: `didChangeAppLifecycleState(resumed)` re-queues
      // every `paused` job exactly once. Adding it here too would leave two
      // copies of this job id in the queue once the app resumes.
      _setJob(job.copyWith(status: DownloadJobStatus.paused, done: done, failed: failed, total: total));
      return;
    }
    if (_cancelled.contains(jobId)) {
      _setJob(job.copyWith(status: DownloadJobStatus.cancelled, done: done, failed: failed, total: total));
      return;
    }

    final regionStatus = failed == 0
        ? OfflineRegionStatus.complete
        : (done > 0 ? OfflineRegionStatus.partial : OfflineRegionStatus.failed);

    final now = DateTime.now();
    // `upsertWith` reads the saved entry inside the store's queue: read
    // before it, a rename waiting in the queue would be read too early and
    // then written over (task 11.347).
    await _store.upsertWith(jobId, (existing) => OfflineRegion(
      id: jobId,
      kind: job.kind == DownloadJobKind.tiles ? OfflineRegionKind.tiles : OfflineRegionKind.dem,
      // A name given on the manifest since this job was queued (a rename
      // during an update) outranks the one the job was queued with.
      name: existing?.name ?? job.name,
      polygon: job.polygon,
      sourceId: job.sourceId,
      minZoom: job.minZoom,
      maxZoom: job.maxZoom,
      cellSizeMeters: null,
      tileTotal: total,
      tileCompleted: done,
      status: regionStatus,
      sizeBytes: existing?.sizeBytes ?? 0,
      sharedBytes: existing?.sharedBytes ?? 0,
      sharedWithIds: existing?.sharedWithIds ?? const [],
      createdAt: existing?.createdAt ?? now,
      updatedAt: now,
    ));
    await _store.reconcileWithDisk(
      tileCounter: _tileCounterOverride ?? const TileCacheCounter(),
      now: now,
    );

    // Set the job's own terminal status only after the manifest write above
    // has landed, so anything that watches this provider to decide "is it
    // safe to read the manifest now" never observes a terminal job whose
    // manifest entry hasn't been persisted yet.
    final jobStatus = (total > 0 && done == 0)
        ? DownloadJobStatus.failed
        : DownloadJobStatus.complete;
    _setJob(job.copyWith(
      status: jobStatus,
      done: done,
      failed: failed,
      total: total,
      error: jobStatus == DownloadJobStatus.failed ? 'All tiles failed' : null,
      clearError: jobStatus != DownloadJobStatus.failed,
    ));
  }
}
