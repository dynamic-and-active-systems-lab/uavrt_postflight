// Copied from TriTrack (github not public)
// lib/features/map/widgets/offline_gray_words.dart at commit 90967b6 on
// 2026-12-17; changes: the words on the offline gray are 'No connection'
// instead of 'No saved map here · No connection', because this app has no
// saved maps.

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../services/tile_fetch_health.dart';

/// **The words on the map's gray** (task 11.356, Michael, 2026-12-07): so
/// nobody takes the offline gray of tasks 11.349 and 11.355 for something
/// wrong with the app.
///
/// What the words say, and where. Offline, outside every saved area and
/// where no kept online tile reaches, the map shows its own gray
/// ([offlineGray], flutter_map's default background, which no screen of this
/// app overrides). This layer sits **under** the tile layers in
/// `BasemapLayers`, so a saved tile or a kept online tile draws over it and
/// the words show only through ground nothing was drawn on: "part of the
/// gray itself", never on a map that draws.
///
/// **Only when no tile can come** ([TileFetchHealth.unreachable]): a run of
/// requests that never reached anything. Not while tiles are loading (the
/// signal is false until several requests in a row have failed), not on a
/// connection that answers, and not where nothing was asked at all (a
/// saved area, a build with no Esri key, which has its own sentence). The
/// words name a cause, "No connection", so they listen to the narrow signal
/// rather than the band's wider "tiles are not arriving" (cause unknown).
///
/// Quiet on purpose: a mid-gray [offlineGrayWords] at about 2.4 : 1 against
/// the gray, small, repeated along a diagonal, readable up close and no
/// louder than the gray. The gray is the same in the light and dark app
/// themes (a map's background is not themed), so one color serves both.
class OfflineGrayWords extends StatelessWidget {
  const OfflineGrayWords({super.key});

  /// The sentence, as Michael chose it.
  static const String words = 'No connection';

  /// flutter_map's default background, the gray this sits on.
  static const Color offlineGray = Color(0xFFE0E0E0);

  /// The words' color: darker than [offlineGray], not by much.
  static const Color offlineGrayWords = Color(0xFF8A8A8A);

  /// Text size at the default text scale, in logical pixels.
  static const double fontSize = 13;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: TileFetchHealth.instance.unreachable,
      builder: (context, unreachable, _) {
        if (!unreachable) return const SizedBox.shrink();
        // Follows the person's text size, but not past twice it: the words
        // are repeated to fill the screen, so a larger size loses nothing
        // but a smaller count.
        final scaled = MediaQuery.textScalerOf(context)
            .clamp(maxScaleFactor: 2)
            .scale(fontSize);
        return Semantics(
          label: words,
          child: SizedBox.expand(
            child: CustomPaint(
              painter: _WordsPainter(
                scaled,
                // The app's own typeface, as every other word on the map.
                DefaultTextStyle.of(context).style.copyWith(
                  color: offlineGrayWords,
                  fontSize: scaled,
                  fontWeight: FontWeight.w500,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _WordsPainter extends CustomPainter {
  _WordsPainter(this.fontSize, this.style);

  final double fontSize;
  final TextStyle style;

  /// About 30 degrees up to the right: a diagonal, not a slope that reads as
  /// tilted by accident.
  static const double _angle = -math.pi / 6;

  @override
  void paint(Canvas canvas, Size size) {
    final text = TextPainter(
      text: TextSpan(
        text: OfflineGrayWords.words,
        style: style,
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();

    final stepX = text.width + fontSize * 4;
    final stepY = fontSize * 5;
    // Draw in a turned frame centered on the screen, over a square wide
    // enough to cover every corner of it.
    final reach = size.longestSide;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(_angle);
    var row = 0;
    for (var y = -reach; y <= reach; y += stepY, row++) {
      // Every other row starts half a step along, so the words do not stack
      // into columns.
      final shift = row.isEven ? 0.0 : stepX / 2;
      for (var x = -reach - stepX + shift; x <= reach; x += stepX) {
        text.paint(canvas, Offset(x, y));
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WordsPainter old) =>
      old.fontSize != fontSize || old.style != style;
}
