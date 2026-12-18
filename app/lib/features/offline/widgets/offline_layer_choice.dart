// Copied from TriTrack (github not public)
// lib/features/more/widgets/offline_layer_choice.dart at commit 90967b6 on
// 2026-12-17; changes: no elevation: the defaults tick no elevation,
// elevationOnly became nothing, the Elevation box and its sentence are gone;
// mapsConfiguredProvider became the getter mapsConfigured; the
// large-download question says 'the app' instead of TriTrack.

import 'package:flutter/material.dart';

import '../../map/services/tile_request_pacer.dart';
import '../../map/services/tile_sources.dart';

export '../../map/models/offline_region.dart' show offlineMapMinZoom;

/// **Which layers a download fetches, chosen with tick boxes** — task 11.341
/// item 3, shared by the *Finish setting up* sheet (and the Pre-Trip
/// Checklist, which opens it) and the Offline Data Map's download sheet.
///
/// **Tick boxes, not a dropdown, because of what the dropdown did.** In task
/// 11.343 it started two bulk downloads nobody meant (1,069 tiles on the Mac,
/// 1,851 on the iPhone): one control both chose the map style and decided what
/// a download would fetch, and its default was not what the map was showing.
/// Here each layer is its own box with its own size beside it, and **nothing
/// on this widget starts anything** — a download starts only from the sheet's
/// own button (`offline_layer_choice_test.dart` taps every box and finds the
/// queue still empty).
///
/// **The defaults are Michael's (2026-11-02):** Topo and Satellite to zoom
/// 16, with Elevation ticked (Streets too, until Michael dropped the Street
/// map on 2026-12-05, task 11.351); "Satellite to zoom 17" offered as an
/// option that shows its own size. Zoom 17 is three quarters of a satellite
/// download (11.343), which is why it is not the default.
class OfflineLayerChoice {
  const OfflineLayerChoice({
    required this.sourceIds,
    required this.satelliteTo17,
    required this.elevation,
  });

  /// What a sheet starts with in a build that can download maps.
  static final defaults = OfflineLayerChoice(
    sourceIds: {for (final s in TileSources.downloadable) s.id},
    satelliteTo17: false,
    // Field review app: no elevation download.
    elevation: false,
  );

  /// What a sheet starts with in a build given no MapTiler key: nothing,
  /// since this app downloads only maps (TriTrack's `elevationOnly`).
  static const nothing = OfflineLayerChoice(
    sourceIds: {},
    satelliteTo17: false,
    elevation: false,
  );

  /// The map layers ticked, by [TileSource.id].
  final Set<String> sourceIds;

  /// Whether satellite goes on to zoom 17 when the rest stop below it.
  final bool satelliteTo17;

  final bool elevation;

  bool get isEmpty => sourceIds.isEmpty && !elevation;

  /// The map layers ticked, in the order [TileSources.downloadable] lists them.
  List<TileSource> get sources => [
    for (final s in TileSources.downloadable)
      if (sourceIds.contains(s.id)) s,
  ];

  OfflineLayerChoice withSource(TileSource source, bool ticked) =>
      OfflineLayerChoice(
        // Not a cascade: `..` binds looser than `?:`, so `a ? b : c..remove()`
        // removes in both branches — a box once unticked could never be
        // ticked again (caught by `offline_layer_choice_test.dart`).
        sourceIds: ticked
            ? {...sourceIds, source.id}
            : {for (final id in sourceIds) if (id != source.id) id},
        satelliteTo17: satelliteTo17,
        elevation: elevation,
      );

  OfflineLayerChoice copyWith({bool? satelliteTo17, bool? elevation}) =>
      OfflineLayerChoice(
        sourceIds: sourceIds,
        satelliteTo17: satelliteTo17 ?? this.satelliteTo17,
        elevation: elevation ?? this.elevation,
      );

  /// The highest zoom [source] is downloaded to under this choice, when the
  /// other layers stop at [maxZoom].
  int maxZoomFor(TileSource source, int maxZoom) =>
      source.category == TileCategory.satellite && satelliteTo17 && maxZoom < 17
      ? 17
      : maxZoom;
}

// `offlineMapMinZoom`, the widest zoom a download starts from, lives with
// the saved area's model since task 11.355 (an area's Update needs it too).

/// Whether this build can download map layers. **A seam for the sheets only**:
/// a test overrides it to see the layer boxes a build with a key shows. It
/// does not reach the fetch, which reads the key itself
/// (`TileSource.isConfigured`) — so overriding it can never make a test call
/// MapTiler.
bool get mapsConfigured => TileSources.configured;

/// The tile counts and sizes behind a sheet's boxes, for one area.
class OfflineLayerEstimate {
  OfflineLayerEstimate({
    required this.countTiles,
    required this.minZoom,
    required this.maxZoom,
    required this.elevationTiles,
  });

  /// How many map tiles the area has at a list of zooms — exact for a
  /// rectangle, high for any other shape (the caller decides which).
  final int Function(List<int> zoomLevels) countTiles;
  final int minZoom;
  final int maxZoom;
  final int elevationTiles;

  /// Elevation, measured: 319 KB per tile (a 0.1° square), in two parts.
  ///
  /// - **The viewshed's 90 m grid, 194 KB**: the mean of 11 stored elevation
  ///   tiles on Michael's Mac (192.7 to 199.5 KB), task 11.340 item 9.
  /// - **The contour lines' elevation beside it, 125 KB** (task 11.344's
  ///   `ElevationPatch`): the mean of 8 squares built from the real AWS tiles
  ///   on 2026-12-06 — 113 to 170 KB around Flagstaff, Mount Elden, the
  ///   Grand Canyon and Sedona, 25 KB on the flat ground at Phoenix. It
  ///   compresses, so rough ground costs more than flat.
  ///
  /// What would make it wrong: a change to how either is stored
  /// (`dem_ascii.dart`, `elevation_patch.dart`).
  static const int bytesPerElevationTile = 319 * 1024;

  List<int> _zooms(int from, int to) => [for (var z = from; z <= to; z++) z];

  /// Map tiles of [source] at the sheet's zoom range.
  int tilesAtRange(TileSource source) => countTiles(_zooms(minZoom, maxZoom));

  /// Map tiles the satellite option adds above the range (zero when the
  /// range already reaches 17).
  int tilesAddedBy17() =>
      maxZoom >= 17 ? 0 : countTiles(_zooms(maxZoom + 1, 17));

  /// Map tiles [choice] fetches for [source], zero when it is not ticked.
  int tilesFor(OfflineLayerChoice choice, TileSource source) {
    if (!choice.sourceIds.contains(source.id)) return 0;
    return countTiles(_zooms(minZoom, choice.maxZoomFor(source, maxZoom)));
  }

  /// Every map tile [choice] fetches. **One tile is one MapTiler request**
  /// (256-pixel tiles; 11.343 measured it), so this is also the number of map
  /// requests — at most, since a tile already on the device is not asked for
  /// again.
  int mapTiles(OfflineLayerChoice choice) => [
    for (final s in TileSources.downloadable) tilesFor(choice, s),
  ].fold(0, (a, b) => a + b);

  int bytes(OfflineLayerChoice choice) =>
      [
        for (final s in TileSources.downloadable)
          s.estimateBytes(tilesFor(choice, s)),
      ].fold(0, (a, b) => a + b) +
      (choice.elevation ? elevationTiles * bytesPerElevationTile : 0);
}

/// What [tilesPerLayer] tiles of every layer [OfflineLayerChoice.defaults]
/// ticks take on disk — the Offline Data Map's selection readout.
int defaultLayersBytes(int tilesPerLayer) => [
  for (final s in OfflineLayerChoice.defaults.sources)
    s.estimateBytes(tilesPerLayer),
].fold(0, (a, b) => a + b);

/// "about 34 MB" — rounded up, because it is said before a download on
/// somebody's data plan, and "about 0 MB" would be a promise.
String aboutMegabytes(int bytes) {
  final mb = (bytes / (1024 * 1024)).ceil();
  if (mb >= 1024) return 'about ${(mb / 1024).toStringAsFixed(1)} GB';
  return 'about ${mb < 1 ? 1 : mb} MB';
}

/// A whole number with thousands separated: 74512 → "74,512".
String groupedCount(int n) => n.toString().replaceAllMapped(
  RegExp(r'\B(?=(\d{3})+(?!\d))'),
  (_) => ',',
);

/// The boxes. Reports every change through [onChanged] and does nothing
/// else; the sheet holding it owns the choice and the button that acts on it.
class OfflineLayerTicks extends StatelessWidget {
  const OfflineLayerTicks({
    super.key,
    required this.choice,
    required this.estimate,
    required this.onChanged,
    required this.mapsConfigured,
    this.enabled = true,
  });

  final OfflineLayerChoice choice;
  final OfflineLayerEstimate estimate;
  final ValueChanged<OfflineLayerChoice> onChanged;

  /// False in a build given no MapTiler key: the map boxes are shown, off
  /// and disabled, with one line saying why, so the sheet does not pretend.
  final bool mapsConfigured;

  /// False greys out every box (the *Finish setting up* sheet, when its
  /// download box is unticked).
  final bool enabled;

  static String labelFor(TileSource source) => switch (source.category) {
    TileCategory.terrain => 'Terrain (contour lines and shading)',
    TileCategory.satellite => 'Satellite',
  };

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    final maxZoom = estimate.maxZoom;
    Widget box({
      required Key key,
      required bool value,
      required String title,
      String? subtitle,
      required ValueChanged<bool>? onTicked,
      double indent = 0,
    }) => CheckboxListTile(
      key: key,
      dense: true,
      contentPadding: EdgeInsets.only(left: indent),
      controlAffinity: ListTileControlAffinity.leading,
      value: value,
      onChanged: onTicked == null ? null : (v) => onTicked(v ?? false),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!mapsConfigured)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(TileSources.notConfiguredMessage, style: small),
          ),
        for (final source in TileSources.downloadable) ...[
          box(
            key: ValueKey('offline-layer-${source.id}'),
            value: choice.sourceIds.contains(source.id),
            title:
                '${labelFor(source)}'
                '${source.category == TileCategory.satellite ? ', to zoom $maxZoom' : ''}'
                ' (${aboutMegabytes(source.estimateBytes(estimate.tilesAtRange(source)))})',
            onTicked: enabled && mapsConfigured
                ? (v) => onChanged(choice.withSource(source, v))
                : null,
          ),
          if (source.category == TileCategory.satellite && maxZoom < 17)
            box(
              key: const ValueKey('offline-layer-satellite-17'),
              indent: 32,
              value: choice.satelliteTo17 &&
                  choice.sourceIds.contains(source.id),
              title:
                  'Sharper satellite, to zoom 17 (adds '
                  '${aboutMegabytes(source.estimateBytes(estimate.tilesAddedBy17()))})',
              onTicked:
                  enabled &&
                      mapsConfigured &&
                      choice.sourceIds.contains(source.id)
                  ? (v) => onChanged(choice.copyWith(satelliteTo17: v))
                  : null,
            ),
        ],
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            key: const ValueKey('offline-layer-total'),
            choice.isEmpty
                ? 'Nothing ticked.'
                : 'In all: ${aboutMegabytes(estimate.bytes(choice))}, and up '
                      'to ${groupedCount(estimate.mapTiles(choice))} map '
                      'requests to MapTiler.',
            style: small,
          ),
        ),
      ],
    );
  }
}

/// More map tiles than this in one download asks a second time (task 11.341
/// item 4).
///
/// **Why a number, and why this one.** Every map tile is a billed MapTiler
/// request, and this app's offline use rests on MapTiler's trial terms
/// (written agreement before a public release). 60,000 is a 50 × 50 km area
/// at the sheets' zooms for all three layers (about 42,000) with room to spare, so
/// an ordinary field area never sees the question; a whole national park at
/// zoom 17 does.
///
/// **What 11.343 measured about speed, 2026-10-31 and 2026-11-01:** between
/// 60 and 1,000 tiles a minute, varying about ten times over on the same
/// network. **Task 11.346 found the cause, 2026-11-02:** MapTiler takes
/// about a second to send a tile nobody has asked for before and about
/// 50 ms for one it has drawn already, and the old downloader's lock-step
/// groups of six then ran at 235 and 4,267 a minute on the same Mac. So the
/// question says how long the download could take at both ends:
/// - **the fast end is the limit**, 900 a minute
///   ([TileRequestPacer.mapTilerPerMinute]); no download goes faster;
/// - **the slow end is the slowest measured, 60 a minute, on the iPhone with
///   the old downloader.** Task 11.346 made the Mac's new-tile speed 235 →
///   802; the iPhone with the new downloader is measured in that task's
///   device check, and this number should follow it when it is.
const int largeDownloadTiles = 60000;
const int _slowTilesPerMinute = 60;
const int _fastTilesPerMinute = TileRequestPacer.mapTilerPerMinute;

/// Asks again before a download of more than [largeDownloadTiles] map tiles,
/// naming the number. True to go ahead; always true at or under the limit.
Future<bool> confirmLargeDownload(
  BuildContext context, {
  required int mapTiles,
  required int bytes,
}) async {
  if (mapTiles <= largeDownloadTiles) return true;
  String duration(int minutes) => minutes < 90
      ? '$minutes minutes'
      : '${(minutes / 60).round()} hours';
  final fastest = (mapTiles / _fastTilesPerMinute).ceil();
  final slowest = (mapTiles / _slowTilesPerMinute).ceil();
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('This is a very large download'),
      content: Text(
        '${groupedCount(mapTiles)} map tiles, ${aboutMegabytes(bytes)}. Each '
        'one is a request to MapTiler, and at the speeds seen so far it could '
        'take anywhere from ${duration(fastest)} to ${duration(slowest)}, '
        'with the app kept open.\n\n'
        'A smaller area, or fewer layers or zooms, is usually enough for '
        'field work.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('large-download-confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text('Download ${groupedCount(mapTiles)} tiles'),
        ),
      ],
    ),
  );
  return ok == true;
}
