// Copied from TriTrack (github not public)
// lib/viewshed/terrain_tile_source.dart at commit bb397b3 on 2026-12-19, unchanged (its relative imports
// reach this app's copies of the same TriTrack files from lib/terrain/).

import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// A decoded terrain-RGB (Mapzen/AWS "terrarium") elevation tile: a 256×256
/// slippy tile whose pixels encode elevation in their R/G/B channels.
///
/// Terrarium encoding: `elevation_m = (R * 256 + G + B / 256) - 32768`. Tiles
/// are served publicly (no API key / quota) from the AWS Open Data
/// "elevation-tiles-prod" bucket, so downloading elevation is just fetching
/// image tiles — the same speed and mechanics as map tiles, which is why this
/// replaced the point-query DEM source (that was ~3 min and ~600 API calls
/// per 0.1° tile).
class TerrainTile {
  TerrainTile(this._image);

  final img.Image _image;

  int get width => _image.width;
  int get height => _image.height;

  /// Decoded elevation (m) at pixel ([px], [py]), clamped into bounds.
  double elevationAtPixel(int px, int py) {
    final x = px.clamp(0, _image.width - 1);
    final y = py.clamp(0, _image.height - 1);
    final p = _image.getPixel(x, y);
    return (p.r * 256.0) + p.g + (p.b / 256.0) - 32768.0;
  }

  /// Decodes PNG [bytes] into a [TerrainTile], or null if they aren't a valid
  /// image (e.g. an error page returned with a 200).
  static TerrainTile? decode(Uint8List bytes) {
    final image = img.decodeImage(bytes);
    if (image == null) return null;
    return TerrainTile(image);
  }
}

/// URL template for the public AWS terrarium tiles.
abstract final class TerrainTiles {
  /// The zoom used to sample elevation. z12 ≈ 38 m/px at the equator (finer at
  /// higher latitudes) — comfortably finer than the ~90 m DEM cell size, so
  /// downsampling into the DEM grid never invents detail. A 0.1° DEM tile
  /// overlaps at most ~2×2 terrarium tiles at this zoom.
  static const int samplingZoom = 12;

  static String url(int z, int x, int y) =>
      'https://s3.amazonaws.com/elevation-tiles-prod/terrarium/$z/$x/$y.png';

  /// **Where the elevation tiles' credit requirement is published** (task
  /// 11.345 item 4). AWS's Open Data page for the tiles states no credit of its
  /// own; its License link is this page, Tilezen's *joerd* attribution list.
  static const attributionUrl =
      'https://github.com/tilezen/joerd/blob/master/docs/attribution.md';

  /// **The credit those tiles require**, one line per source, as the page
  /// above words its "Required attribution" list (read 2026-12-05). It asks
  /// for these lines wherever the data is used and says they should "appear
  /// in a place that is reasonable to the medium", so App Info carries them
  /// and the website's data-credits page repeats them. **Not shortened:** the
  /// tiles are one world-wide dataset built from these sources, and which one
  /// a given viewshed or elevation profile read depends on where it was.
  /// `app_info_screen_test.dart` fails if any line is missing from the screen.
  ///
  /// **What would make this stale:** Tilezen adding or rewording a source on
  /// that page. Nothing checks the page; re-read it when the elevation tiles'
  /// host or format changes, and at each release.
  static const attributionLines = <String>[
    'ArcticDEM terrain data DEM(s) were created from DigitalGlobe, Inc., '
        'imagery and funded under National Science Foundation awards 1043681, '
        '1559691, and 1542736;',
    'Australia terrain data © Commonwealth of Australia (Geoscience Australia) '
        '2017;',
    'Austria terrain data © offene Daten Österreichs – Digitales '
        'Geländemodell (DGM) Österreich;',
    'Canada terrain data contains information licensed under the Open '
        'Government Licence – Canada;',
    'Europe terrain data produced using Copernicus data and information '
        'funded by the European Union - EU-DEM layers;',
    'Global ETOPO1 terrain data U.S. National Oceanic and Atmospheric '
        'Administration;',
    'Mexico terrain data source: INEGI, Continental relief, 2016;',
    'New Zealand terrain data Copyright 2011 Crown copyright (c) Land '
        'Information New Zealand and the New Zealand Government (All rights '
        'reserved);',
    'Norway terrain data © Kartverket;',
    'United Kingdom terrain data © Environment Agency copyright and/or '
        'database right 2015. All rights reserved;',
    'United States 3DEP (formerly NED) and global GMTED2010 and SRTM terrain '
        'data courtesy of the U.S. Geological Survey.',
  ];
}
