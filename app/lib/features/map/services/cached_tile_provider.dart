// Copied from TriTrack (github not public)
// lib/features/map/services/cached_tile_provider.dart at commit 90967b6 on
// 2026-12-17; changes: a build without the Esri key now reports that on the
// next microtask instead of during the build that asked for the tile (see
// the comment in _StreamedTileImage._load).

import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;

import '../../../core/net/request_deadline.dart';
import 'basemap_plan.dart';
import 'streamed_tile_cache.dart';
import 'tile_cache.dart';
import 'tile_fetch_health.dart';
import 'tile_request_tally.dart';
import 'tile_sources.dart';
import 'tile_user_agent.dart';

/// **The two kinds of map tile the app draws, since task 11.349** — one
/// provider each, both built by `BasemapLayers` (`base_map_layers.dart`) and
/// by nothing else.
///
/// - [SavedTileProvider]: a project's downloaded MapTiler tiles, **from the
///   disk and never the network.** MapTiler is not streamed: what is not on
///   the disk is drawn as nothing, or, past a saved area's deepest zoom and
///   inside it, as the saved tile above it enlarged.
/// - [StreamedTileProvider]: USGS's and Esri's online maps, **from the
///   network, and since task 11.355 from a cache of what was viewed**, kept
///   apart from saved areas and only as long as each provider allows
///   ([StreamedTileCache]). Within one run of the app Flutter's image cache
///   keeps what was drawn in memory as well.
///
/// Both carry [tileUserAgent] on every request. It used to come from each
/// map's `userAgentPackageName:`, which produced `flutter_map
/// (edu.nau.tritrack)` — the library before the app, and one forgotten
/// argument away from `flutter_map (unknown)`; `flutter_map` sets its own
/// header with `putIfAbsent`, so the one passed here wins (task 11.134).
abstract class CachedTileProvider extends TileProvider {
  CachedTileProvider({required this.source, Map<String, String>? headers})
      : super(headers: {...tileRequestHeaders(), ...?headers});

  final TileSource source;

  /// **How many zooms up a missing tile looks for a saved one to enlarge**
  /// (task 11.348). Seven reaches from zoom 19, the deepest any source goes,
  /// to zoom 12. Beyond that a tile would be cut from a two-pixel square,
  /// which is a smear of one color, not a map.
  static const int maxEnlargedZooms = 7;

  /// **The zoom a tile is at on the service's own grid**: the map's zoom plus
  /// the layer's `zoomOffset`, as flutter_map's own URL builder does
  /// (`TileProvider.generateReplacementMap`). flutter_map hands a provider
  /// the map's zoom with the column and row of the grid the layer's tile size
  /// makes, and adds the offset only where it fills a URL itself; these
  /// providers fill their own.
  ///
  /// Task 11.351: without the offset, Esri's 512-pixel Outdoor and Streets
  /// tiles (drawn one zoom down) were asked for at zoom *z* with zoom
  /// *z − 1*'s column and row, so every tile came from halfway between the
  /// right place and the world's top-left corner: New Zealand's from the
  /// Scottish Borders, Flagstaff's from the Beaufort Sea
  /// (`esri_tile_position_test.dart`).
  static int serviceZoom(TileCoordinates coordinates, TileLayer options) =>
      coordinates.z + options.zoomOffset.round();
}

/// A project's saved map: the disk, and nothing else (task 11.349).
class SavedTileProvider extends CachedTileProvider {
  SavedTileProvider({required super.source, required this.coverage});

  /// Where [source] has been saved. Outside it nothing is drawn.
  final SavedCoverage coverage;

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    final z = CachedTileProvider.serviceZoom(coordinates, options);
    final x = coordinates.x, y = coordinates.y;
    return _SavedTileImage(
      sourceId: source.id,
      z: z,
      x: x,
      y: y,
      rule: coverage.ruleFor(z, x, y),
    );
  }
}

/// An online map: the network, and nothing else (task 11.349).
class StreamedTileProvider extends CachedTileProvider {
  StreamedTileProvider({
    required super.source,
    this.draws = true,
  });

  /// **False while the saved map is the view** (task 11.408: one map style in
  /// a view at a time). The tiles are still asked for, so a tile arriving
  /// tells the map (`TileFetchHealth`) that the online map can be the view
  /// again; what arrives is kept as usual and drawn as nothing.
  final bool draws;

  /// **Off in every widget test** (`test/flutter_test_config.dart`), so no
  /// test can ask USGS or Esri for a tile whatever HTTP it is given, and the
  /// maps of the hundreds of screen tests behave as they did when no build
  /// without a key could ask anybody (task 11.341). Tests of this provider
  /// turn it back on and record what would have been asked.
  @visibleForTesting
  static bool debugNetworkDisabled = false;

  /// The HTTP client a tile is asked with: a seam so a test can answer with
  /// the caching headers it chooses (task 11.355), never a real request.
  @visibleForTesting
  static http.Client Function() debugClient = http.Client.new;

  /// Whether this provider may ever ask the network for [source]: never for
  /// a source that is not for viewing only. **This is what keeps MapTiler
  /// from being streamed**, whatever a screen hands this provider
  /// (`maptiler_never_streamed_test.dart`).
  bool get mayStream => source.viewOnly && source.host != _mapTilerHost;

  static const _mapTilerHost = 'api.maptiler.com';

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    final z = CachedTileProvider.serviceZoom(coordinates, options);
    final x = coordinates.x, y = coordinates.y;
    return _StreamedTileImage(
      url: TileCache.buildUrl(source, z, x, y),
      source: source,
      sourceId: source.id,
      z: z,
      x: x,
      y: y,
      headers: headers,
      ask: mayStream,
      draws: draws,
      isConfigured: source.isConfigured,
    );
  }
}

/// A 1 × 1 transparent PNG: what a tile this build may not fetch is drawn as,
/// and a tile nothing can stand in for.
final Uint8List _transparentTile = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGNgAAIAAAUAAXpeqz8AAAAASUVORK5CYII=',
);

/// What is drawn for a tile nothing can stand in for. **Not remembered**:
/// it leaves the image cache while its load is still pending, which keeps it
/// from ever being stored, so the next time this tile is needed the disk and
/// the network are asked again (task 11.348: Flutter otherwise remembers a
/// failed or empty tile for the life of the app).
Uint8List _forget(ImageProvider key) {
  PaintingBinding.instance.imageCache.evict(key);
  return _transparentTile;
}

class _SavedTileImage extends ImageProvider<_SavedTileImage> {
  const _SavedTileImage({
    required this.sourceId,
    required this.z,
    required this.x,
    required this.y,
    required this.rule,
  });

  final String sourceId;
  final int z;
  final int x;
  final int y;
  final SavedTileRule rule;

  @override
  Future<_SavedTileImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    _SavedTileImage key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _load(decode),
      scale: 1.0,
      debugLabel: 'saved $sourceId $z/$x/$y',
    );
  }

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    Uint8List bytes;
    if (!rule.draws) {
      // Outside every saved area: gray, whatever is on the disk.
      bytes = _forget(this);
    } else {
      // The tile's own file first, even past the area's recorded zoom: a
      // later download may have saved it before the list of saved areas
      // caught up, and a real tile beats an enlarged one.
      final file = await TileCache.tileFile(sourceId, z, x, y);
      if (await file.exists()) {
        bytes = await file.readAsBytes();
      } else if (rule.enlargeFromZoom == null) {
        bytes = _forget(this);
      } else {
        bytes = await _standIn(rule.enlargeFromZoom!);
      }
    }
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  /// **Past a saved area's deepest zoom, the saved tile above, enlarged**
  /// (task 11.348), looking up from [fromZoom], the area's deepest. Since
  /// task 11.349 only inside a saved area ([SavedCoverage.ruleFor]): outside
  /// one the map is gray, so the edge of what was saved can be seen.
  ///
  /// A stand-in is not remembered either, or it would outlive the real tile.
  Future<Uint8List> _standIn(int fromZoom) async {
    PaintingBinding.instance.imageCache.evict(this);
    final first = z - fromZoom;
    for (var up = first; up <= CachedTileProvider.maxEnlargedZooms && up <= z; up++) {
      if (up < 1) continue;
      final above = await TileCache.tileFile(sourceId, z - up, x >> up, y >> up);
      if (!await above.exists()) continue;
      try {
        return await _enlarge(await above.readAsBytes(), up);
      } catch (_) {
        // A saved tile that will not decode is no use to enlarge; a tile
        // further up may do.
      }
    }
    return _transparentTile;
  }

  /// The part of the tile [up] zooms above that covers this tile, at that
  /// tile's own size. Its own size, so a 512-pixel tile keeps its detail.
  Future<Uint8List> _enlarge(Uint8List aboveBytes, int up) async {
    final codec = await ui.instantiateImageCodec(aboveBytes);
    final frame = await codec.getNextFrame();
    codec.dispose();
    final image = frame.image;
    final size = image.width.toDouble();
    final part = size / (1 << up);
    final mask = (1 << up) - 1;
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawImageRect(
      image,
      ui.Rect.fromLTWH((x & mask) * part, (y & mask) * part, part, part),
      ui.Rect.fromLTWH(0, 0, size, size),
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
    final enlarged = await recorder.endRecording().toImage(image.width, image.width);
    image.dispose();
    final data = await enlarged.toByteData(format: ui.ImageByteFormat.png);
    enlarged.dispose();
    return data!.buffer.asUint8List();
  }

  @override
  bool operator ==(Object other) =>
      other is _SavedTileImage &&
      other.sourceId == sourceId &&
      other.z == z &&
      other.x == x &&
      other.y == y;

  @override
  int get hashCode => Object.hash('saved', sourceId, z, x, y);
}

class _StreamedTileImage extends ImageProvider<_StreamedTileImage> {
  const _StreamedTileImage({
    required this.url,
    required this.source,
    required this.sourceId,
    required this.z,
    required this.x,
    required this.y,
    required this.headers,
    required this.ask,
    required this.draws,
    required this.isConfigured,
  });

  final String url;
  final TileSource source;
  final String sourceId;
  final int z;
  final int x;
  final int y;
  final Map<String, String> headers;

  /// False for a source that may not be streamed: nothing is asked.
  final bool ask;

  /// False while the saved map is the view: asked, and drawn as nothing.
  final bool draws;
  final bool isConfigured;

  @override
  Future<_StreamedTileImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    _StreamedTileImage key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _load(decode),
      scale: 1.0,
      // Not the URL: Esri's has the key in it.
      debugLabel: 'streamed $sourceId $z/$x/$y',
    );
  }

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    Uint8List bytes;
    if (!ask || StreamedTileProvider.debugNetworkDisabled) {
      bytes = _forget(this);
    } else if (!isConfigured) {
      // A build with no Esri key asks nobody and says why the map is empty
      // (`TilesNotLoadingBand`) instead of reporting a network fault.
      //
      // Field review app: reported on the next microtask, not here. flutter_map
      // asks for the first tiles while it is building, so reporting here
      // rebuilt the notice in the middle of a build, which Flutter refuses
      // with an assertion in a debug build without the key.
      scheduleMicrotask(TileFetchHealth.instance.recordNotConfigured);
      bytes = _forget(this);
    } else {
      final fetched = await streamedTileBytes(
        source: source,
        url: url,
        z: z,
        x: x,
        y: y,
        headers: headers,
      );
      bytes = fetched == null || !draws ? _forget(this) : fetched;
    }
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) =>
      other is _StreamedTileImage &&
      other.sourceId == sourceId &&
      other.draws == draws &&
      other.z == z &&
      other.x == x &&
      other.y == y;

  @override
  int get hashCode => Object.hash('streamed', sourceId, draws, z, x, y);
}

/// **One online map tile, from the cache of viewed tiles or the network**
/// (task 11.355), or null when neither has it.
///
/// 1. A kept tile its headers still call fresh: drawn, **no request.**
/// 2. Otherwise asked for; what arrives is drawn, and kept for as long as
///    the response's headers and the provider's rule allow
///    ([StreamedTileCache.write]).
/// 3. When the request fails (no connection, or the service refusing): a
///    kept tile that has not run out, though no longer fresh. Esri's run out
///    when they stop being fresh, so for Esri this step finds nothing.
///
/// A visible seam only so a test can ask it with a fake client and clock.
@visibleForTesting
Future<Uint8List?> streamedTileBytes({
  required TileSource source,
  required String url,
  required int z,
  required int x,
  required int y,
  required Map<String, String> headers,
}) async {
  final cache = StreamedTileCache.instance;
  final kept = await cache.read(source, z, x, y);
  if (kept != null && kept.fresh) return kept.bytes;
  final fetched = await _fetch(url, headers);
  if (fetched != null) {
    await cache.write(source, z, x, y, fetched.bodyBytes, fetched.headers);
    return fetched.bodyBytes;
  }
  return kept?.bytes;
}

/// The tile from the network, or null when none came. Both outcomes are
/// reported to [TileFetchHealth]: a refused request and a dead network look
/// identical on screen, and the map is the only place that can say so.
Future<http.Response?> _fetch(String url, Map<String, String> headers) async {
  final http.Response response;
  // **Bounded, like every other request this app makes** (task 11.61): a
  // host that accepted the connection and went quiet once held a tile open
  // forever, and nothing said so.
  final client = withRequestDeadlines(StreamedTileProvider.debugClient());
  try {
    // Counted when it is sent, answered or not (task 11.345).
    TileRequestTally.instance.recordRequestTo(url);
    response = await client.get(Uri.parse(url), headers: headers);
  } catch (_) {
    TileFetchHealth.instance.recordNetworkFailure();
    return null;
  } finally {
    client.close();
  }
  if (response.statusCode != 200) {
    // Something answered, so there is a connection (task 11.356).
    TileFetchHealth.instance.recordNetworkFailure(serverAnswered: true);
    return null;
  }
  TileFetchHealth.instance.recordNetworkSuccess();
  return response;
}
