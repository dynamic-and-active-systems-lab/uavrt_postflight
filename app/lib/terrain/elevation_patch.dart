// Copied from TriTrack (github not public)
// lib/viewshed/elevation_patch.dart at commit bb397b3 on 2026-12-19, unchanged (its relative imports
// reach this app's copies of the same TriTrack files from lib/terrain/).

import 'dart:io' show gzip;
import 'dart:math' as math;
import 'dart:typed_data';

import '../features/map/services/offline_tile_downloader.dart' show SlippyMap;

/// **The elevation an area download keeps for contour lines** (task 11.344).
///
/// The viewshed's elevation download fetches the public AWS elevation tiles
/// (zoom 12, about 31 m a pixel at Flagstaff) and resamples them to a 90 m
/// grid, one 0.1° square at a time (`DemTileFetcher`, `DemTileStore`). The
/// 90 m grid is right for a viewshed and too coarse for contour lines at the
/// zooms a person walks at, so the same download now also keeps **the
/// elevation tiles' own pixels over that square**: one patch per 0.1° square,
/// stored beside its grid and deleted with it, so an area's contours exist
/// exactly as long as its elevation does and cost nothing more to fetch.
///
/// Coordinates are pixels of the zoom-12 elevation tiles' whole-world grid
/// (column = tile x × 256 + pixel), so patches from neighboring squares and
/// tiles fetched online all line up without any resampling.
///
/// Heights are kept to a quarter meter in two bytes each and compressed: a
/// 0.1° square near Flagstaff is about 290 × 355 pixels.
class ElevationPatch {
  ElevationPatch({
    required this.x0,
    required this.y0,
    required this.width,
    required this.height,
    required this.heights,
  }) : assert(heights.length == width * height);

  /// The patch's top-left pixel in the zoom-12 whole-world grid.
  final int x0;
  final int y0;
  final int width;
  final int height;

  /// Row-major meters; NaN where the source had nothing.
  final Float32List heights;

  /// The zoom of the elevation tiles patches are cut from.
  static const int zoom = 12;

  /// Pixels across one elevation tile.
  static const int tilePixels = 256;

  /// The pixel window covering a 0.1° square (or any box), widened to whole
  /// pixels.
  static ({int x0, int y0, int width, int height}) windowFor({
    required double south,
    required double west,
    required double north,
    required double east,
  }) {
    final x0 = (SlippyMap.lonToTileXFrac(west, zoom) * tilePixels).floor();
    final x1 = (SlippyMap.lonToTileXFrac(east, zoom) * tilePixels).ceil();
    final y0 = (SlippyMap.latToTileYFrac(north, zoom) * tilePixels).floor();
    final y1 = (SlippyMap.latToTileYFrac(south, zoom) * tilePixels).ceil();
    return (x0: x0, y0: y0, width: x1 - x0, height: y1 - y0);
  }

  /// How many pixels hold a height.
  int get filled {
    var n = 0;
    for (final h in heights) {
      if (!h.isNaN) n++;
    }
    return n;
  }

  static const _magic = [0x54, 0x54, 0x45, 0x31]; // "TTE1"
  static const _offset = 500.0; // meters below sea level the encoding reaches
  static const _steps = 4.0; // per meter

  /// The stored form: a short header, then one 16-bit value per pixel (0 =
  /// nothing), compressed.
  Uint8List encode() {
    final out = ByteData(4 + 16 + width * height * 2);
    for (var i = 0; i < 4; i++) {
      out.setUint8(i, _magic[i]);
    }
    out
      ..setInt32(4, x0, Endian.little)
      ..setInt32(8, y0, Endian.little)
      ..setInt32(12, width, Endian.little)
      ..setInt32(16, height, Endian.little);
    for (var i = 0; i < heights.length; i++) {
      final h = heights[i];
      final q = h.isNaN
          ? 0
          : (((h + _offset) * _steps).round() + 1).clamp(1, 65535);
      out.setUint16(20 + i * 2, q, Endian.little);
    }
    return Uint8List.fromList(gzip.encode(out.buffer.asUint8List()));
  }

  /// The patch in [bytes], or null if they are not one (truncated, another
  /// format, or damaged): a patch that cannot be read is no contour lines,
  /// never a wrong height.
  static ElevationPatch? decode(Uint8List bytes) {
    final List<int> raw;
    try {
      raw = gzip.decode(bytes);
    } catch (_) {
      return null;
    }
    if (raw.length < 20) return null;
    final data = ByteData.sublistView(Uint8List.fromList(raw));
    for (var i = 0; i < 4; i++) {
      if (data.getUint8(i) != _magic[i]) return null;
    }
    final x0 = data.getInt32(4, Endian.little);
    final y0 = data.getInt32(8, Endian.little);
    final width = data.getInt32(12, Endian.little);
    final height = data.getInt32(16, Endian.little);
    if (width <= 0 || height <= 0 || raw.length != 20 + width * height * 2) {
      return null;
    }
    final heights = Float32List(width * height);
    for (var i = 0; i < heights.length; i++) {
      final q = data.getUint16(20 + i * 2, Endian.little);
      heights[i] = q == 0 ? double.nan : (q - 1) / _steps - _offset;
    }
    return ElevationPatch(
      x0: x0,
      y0: y0,
      width: width,
      height: height,
      heights: heights,
    );
  }

  /// Copies this patch's heights into [dest], a [destWidth]-wide window whose
  /// top-left pixel is ([destX0], [destY0]), where the two overlap. Pixels
  /// this patch has no height for are left as they were.
  void copyInto(Float32List dest, int destX0, int destY0, int destWidth) {
    final destHeight = dest.length ~/ destWidth;
    final left = math.max(x0, destX0);
    final right = math.min(x0 + width, destX0 + destWidth);
    final top = math.max(y0, destY0);
    final bottom = math.min(y0 + height, destY0 + destHeight);
    for (var gy = top; gy < bottom; gy++) {
      final src = (gy - y0) * width;
      final dst = (gy - destY0) * destWidth;
      for (var gx = left; gx < right; gx++) {
        final h = heights[src + gx - x0];
        if (!h.isNaN) dest[dst + gx - destX0] = h;
      }
    }
  }
}
