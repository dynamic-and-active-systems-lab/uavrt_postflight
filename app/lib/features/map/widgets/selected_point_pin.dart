// Copied from TriTrack (github not public)
// lib/features/map/widgets/selected_point_pin.dart at commit 90967b6 on
// 2026-12-18; changes: none.

import 'package:flutter/material.dart';

/// **The red pin where a long-press landed** (task 11.394 item 2). Michael:
/// *"there is no marker to show what point was selected."* A long-press opens
/// the coordinate box; this shows the point that box is about, and is gone
/// when the box closes.
///
/// Option A of the planning session's sheet, which he picked: red about
/// #D7352B, a 2-point white rim, a white dot in its head and a soft shadow,
/// **its tip on the point**, about 34 × 46 points. **Red is used nowhere else
/// on the map**, so it cannot be mistaken for a bearing (orange), the
/// navigation line (blue) or an estimate.
///
/// The tip is at the bottom center of the box ([tipOffsetFor]), by
/// construction, the way `MapPinMarker` guarantees it for the navigation pin.
/// **Which `Marker.alignment` then puts that tip on the point is not the one it
/// sounds like:** flutter_map puts the point `height * (1 - y) / 2` down from
/// the top of the box, so the point is at the bottom only for `y = -1`, which
/// is `Alignment.topCenter` (`bottomCenter` hangs the box *below* the point).
class SelectedPointPin extends StatelessWidget {
  const SelectedPointPin({super.key});

  /// The pin's red.
  static const color = Color(0xFFD7352B);

  /// The pin's box, in points.
  static const width = 34.0;
  static const height = 46.0;

  /// The rim around the pin.
  static const rimWidth = 2.0;

  /// The head's radius; the dot in it is a third of that.
  static const headRadius = 15.0;

  /// The point the pin tips out at, for a box of [size]: its bottom center.
  static Offset tipOffsetFor(Size size) => Offset(size.width / 2, size.height);

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: width,
      height: height,
      child: CustomPaint(painter: _SelectedPointPinPainter()),
    );
  }
}

class _SelectedPointPinPainter extends CustomPainter {
  const _SelectedPointPinPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final tip = SelectedPointPin.tipOffsetFor(size);
    const r = SelectedPointPin.headRadius;
    // Leave room for the rim inside the box, so the stroke is not clipped.
    final center = Offset(size.width / 2, r + SelectedPointPin.rimWidth);
    // The head is a circle; the point is a triangle from the circle's
    // equator down to the tip. Their union is the usual teardrop.
    final head = Path()..addOval(Rect.fromCircle(center: center, radius: r));
    final point = Path()
      ..moveTo(center.dx - r * 0.86, center.dy + r * 0.5)
      ..lineTo(tip.dx, tip.dy)
      ..lineTo(center.dx + r * 0.86, center.dy + r * 0.5)
      ..close();
    final pin = Path.combine(PathOperation.union, head, point);

    // A soft shadow, a little down and to the side.
    canvas.drawPath(
      pin.shift(const Offset(0, 2)),
      Paint()
        ..color = const Color(0x59000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.drawPath(pin, Paint()..color = SelectedPointPin.color);
    canvas.drawPath(
      pin,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = SelectedPointPin.rimWidth
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawCircle(center, r / 3, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_SelectedPointPinPainter old) => false;
}
