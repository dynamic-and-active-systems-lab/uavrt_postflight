// Copied from TriTrack (github not public)
// lib/features/map/widgets/map_ink.dart at commit 90967b6 on 2026-12-17;
// changes: none.

import 'package:flutter/material.dart';

import '../services/tile_sources.dart';

/// **The color of the words and lines the map draws straight onto itself**
/// (task 11.394 item 3): the scale bar, the coordinates and the map credit.
/// They have no box behind them, so their color follows the map under them:
/// **dark with a light edge over Terrain, white with a dark edge over
/// Satellite.**
///
/// Task 11.391 drew the credit white over both maps, and over Terrain —
/// pale paper and snow — white is close to invisible (Michael, looking at
/// the pictures). The scale and coordinates sat in a pill that gave them a
/// backing; with no pill they need this.
///
/// **It reads the map being drawn, not the switch.** Inside a downloaded
/// area the saved Satellite can be on screen while the switch says what it
/// says; the source's own category is what is under the words.
class MapInk {
  const MapInk._(this.text, this.edge, this.shadows);

  /// The words and the scale bar's lines.
  final Color text;

  /// The edge: the color the text is outlined in, so it stays readable where
  /// the map under it is the other kind of light.
  final Color edge;

  /// [edge] as a soft shadow, for a `TextStyle` or an `Icon`.
  final List<Shadow> shadows;

  /// White with a dark edge: the Satellite map, and any dark photograph.
  static const onSatellite = MapInk._(
    Colors.white,
    Color(0xCC000000),
    [
      Shadow(color: Color(0xCC000000), blurRadius: 3),
      Shadow(color: Color(0x99000000), blurRadius: 1),
    ],
  );

  /// Dark with a light edge: the Terrain map's pale ground.
  static const onTerrain = MapInk._(
    Color(0xFF16201B),
    Color(0xCCFFFFFF),
    [
      Shadow(color: Color(0xCCFFFFFF), blurRadius: 3),
      Shadow(color: Color(0x99FFFFFF), blurRadius: 1),
    ],
  );

  /// The ink for a map of [category].
  static MapInk forCategory(TileCategory category) => switch (category) {
        TileCategory.satellite => onSatellite,
        TileCategory.terrain => onTerrain,
      };
}
