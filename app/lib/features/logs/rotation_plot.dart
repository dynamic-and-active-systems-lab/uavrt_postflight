// The rotation bearing plot: one rotation's pulses as TagTracker's rotation
// rose draws them during the flight (TagTracker custom/src/RotationRose.qml,
// read for its look, not copied): north up, one wedge per heading slice,
// its length the slice's strongest signal over the rotation's strongest,
// labelled with the value; orange where the slice has only unconfirmed
// pulses; the drone's on-board bearing as an arrow, green when confirmed
// with r² over 0.85, yellow over 0.6, red below, grey when not confirmed;
// and the slice the bearing falls in outlined. Opened by tapping a pulse
// rose on the map.
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../localization/angles.dart';
import 'pulse_log_reader.dart';
import 'tlog_reader.dart';

/// One heading slice of a rotation.
class RotationSlice {
  RotationSlice(this.sliceId, this.headingDeg, this.snr, this.lowConfidenceOnly, this.pulses);

  final int sliceId;

  /// Where the antenna pointed: the mean of the slice's pulses' headings
  /// (yaw plus the antenna offset), true north.
  final double headingDeg;

  /// The slice's strongest signal: its confirmed pulses', or all of them
  /// when none is confirmed.
  final double snr;
  final bool lowConfidenceOnly;
  final int pulses;
}

class RotationPlotData {
  RotationPlotData(this.number, this.tag, this.slices, this.bearing, this.startUtc);

  final int number, tag;
  final List<RotationSlice> slices;

  /// The drone's BEARING_RESULT for this rotation, from the telemetry log:
  /// the one whose collection id is the rotation's. Null when none came.
  final TlogBearing? bearing;
  final DateTime? startUtc;

  double get maxSnr => slices.map((s) => s.snr).fold(-double.infinity, math.max);

  /// The slice nearest the bearing, or null.
  int? get bearingSlice {
    final b = bearing;
    if (b == null || !b.bearingDeg.isFinite || slices.isEmpty) return null;
    var best = 0;
    var bestD = double.infinity;
    for (var i = 0; i < slices.length; i++) {
      final d = Angles.normalizeDegrees(slices[i].headingDeg - b.bearingDeg + 180) - 180;
      if (d.abs() < bestD) {
        bestD = d.abs();
        best = i;
      }
    }
    return best;
  }

  /// One rotation log's pulses for [tag], and the matching bearing.
  static RotationPlotData? of(
      int number, List<PulseRecord> rotation, int tag, List<TlogBearing> bearings) {
    final pulses = [
      for (final p in rotation)
        if (p.tagId.round() == tag && p.yawDeg.isFinite && p.snr.isFinite) p,
    ];
    if (pulses.isEmpty) return null;
    final bySlice = <int, List<PulseRecord>>{};
    for (final p in pulses) {
      final id = p.sliceId.isFinite ? p.sliceId.round() : 0;
      bySlice.putIfAbsent(id, () => []).add(p);
    }
    final slices = <RotationSlice>[];
    for (final id in bySlice.keys.toList()..sort()) {
      final ps = bySlice[id]!;
      var sx = 0.0, sy = 0.0;
      for (final p in ps) {
        final off = p.antennaOffsetDeg.isFinite ? p.antennaOffsetDeg : 0.0;
        final h = (p.yawDeg + off) * math.pi / 180;
        sx += math.sin(h);
        sy += math.cos(h);
      }
      final heading = Angles.normalizeDegrees(math.atan2(sx, sy) * 180 / math.pi);
      final confirmed = ps.where((p) => p.confirmed).toList();
      final use = confirmed.isEmpty ? ps : confirmed;
      slices.add(RotationSlice(id, heading, use.map((p) => p.snr).reduce(math.max),
          confirmed.isEmpty, ps.length));
    }
    final collection = pulses.first.collectionId;
    TlogBearing? bearing;
    for (final b in bearings) {
      if (b.tagId == tag && b.collectionId.toDouble() == collection) bearing = b;
    }
    final t = pulses.first.startTimeSeconds;
    return RotationPlotData(
      number,
      tag,
      slices,
      bearing,
      t.isFinite && t > 1e9
          ? DateTime.fromMillisecondsSinceEpoch((t * 1000).round(), isUtc: true)
          : null,
    );
  }

  /// TagTracker's line under the rose.
  String get summary {
    final b = bearing;
    if (b == null) return 'No on-board bearing for this rotation in the telemetry log';
    if (!b.bearingDeg.isFinite) return 'Heard, no bearing';
    final s = bearingSlice;
    return '${s == null ? '' : 'Sector ${s + 1}  '}BRG ${b.bearingDeg.round()}°  '
        'R² ${b.rSquared.toStringAsFixed(2)}  '
        '${b.confirmed ? 'Confirmed' : 'Not confirmed'}';
  }

  /// The arrow's colour, as TagTracker's.
  Color get arrowColor {
    final b = bearing!;
    if (!b.confirmed) return const Color(0xFFC0C0C0);
    if (b.rSquared > 0.85) return const Color(0xFF00E000);
    if (b.rSquared > 0.6) return const Color(0xFFFFCC00);
    return const Color(0xFFFF3333);
  }
}

class RotationRosePainter extends CustomPainter {
  RotationRosePainter(this.data, {required this.ink, required this.faint});

  final RotationPlotData data;
  final Color ink, faint;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = math.min(size.width, size.height) / 2 - 28;
    // Rings and the compass points.
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..color = faint
      ..strokeWidth = 1;
    for (final f in [0.25, 0.5, 0.75, 1.0]) {
      canvas.drawCircle(c, r * f, ring);
    }
    for (final (deg, label) in [(0.0, 'N'), (90.0, 'E'), (180.0, 'S'), (270.0, 'W')]) {
      final a = (deg - 90) * math.pi / 180;
      canvas.drawLine(c, c + Offset(math.cos(a), math.sin(a)) * r, ring);
      _text(canvas, label, c + Offset(math.cos(a), math.sin(a)) * (r + 14),
          TextStyle(color: ink, fontWeight: FontWeight.w800, fontSize: 13));
    }
    final n = data.slices.length;
    final width = 2 * math.pi / math.max(n, 1);
    final max = data.maxSnr;
    final highlighted = data.bearingSlice;
    for (var i = 0; i < n; i++) {
      final s = data.slices[i];
      final frac = max > 0 ? (s.snr / max).clamp(0.1, 1.0) : 1.0;
      final mid = (s.headingDeg - 90) * math.pi / 180;
      final rect = Rect.fromCircle(center: c, radius: r * frac);
      final path = Path()
        ..moveTo(c.dx, c.dy)
        ..arcTo(rect, mid - width / 2, width, false)
        ..close();
      canvas.drawPath(
          path,
          Paint()
            ..color = (s.lowConfidenceOnly ? Colors.orange : const Color(0xFF16A34A))
                .withValues(alpha: 0.75));
      canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..color = Colors.white
            ..strokeWidth = 1);
      if (i == highlighted) {
        final full = Path()
          ..moveTo(c.dx, c.dy)
          ..arcTo(Rect.fromCircle(center: c, radius: r), mid - width / 2, width, false)
          ..close();
        canvas.drawPath(
            full,
            Paint()
              ..style = PaintingStyle.stroke
              ..color = data.bearing!.confirmed ? const Color(0xFF00E000) : const Color(0xFFC0C0C0)
              ..strokeWidth = data.bearing!.confirmed ? 4 : 2);
      }
      _text(
          canvas,
          s.snr.toStringAsFixed(1),
          c + Offset(math.cos(mid), math.sin(mid)) * (r * math.max(frac, 0.35) * 0.72),
          const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: 12,
              shadows: [Shadow(color: Colors.black, blurRadius: 3)]));
    }
    final b = data.bearing;
    if (b != null && b.bearingDeg.isFinite) {
      final a = (b.bearingDeg - 90) * math.pi / 180;
      final tip = c + Offset(math.cos(a), math.sin(a)) * r;
      final paint = Paint()
        ..color = data.arrowColor
        ..strokeWidth = 3.5
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(c, tip, paint);
      final head = r * 0.12;
      final p = Path()
        ..moveTo(tip.dx, tip.dy)
        ..lineTo(tip.dx - head * math.cos(a - 0.4), tip.dy - head * math.sin(a - 0.4))
        ..lineTo(tip.dx - head * math.cos(a + 0.4), tip.dy - head * math.sin(a + 0.4))
        ..close();
      canvas.drawPath(p, Paint()..color = data.arrowColor);
    }
  }

  void _text(Canvas canvas, String s, Offset at, TextStyle style) {
    final tp = TextPainter(text: TextSpan(text: s, style: style), textDirection: TextDirection.ltr)
      ..layout();
    tp.paint(canvas, at - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  bool shouldRepaint(RotationRosePainter old) => old.data != data;
}

String _two(int v) => v.toString().padLeft(2, '0');

/// The sheet with one rotation's plot.
Future<void> showRotationSheet(BuildContext context, RotationPlotData data) {
  final theme = Theme.of(context);
  final t = data.startUtc?.toLocal();
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          key: const ValueKey('rotation-sheet'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Rotation ${data.number} · tag ${data.tag}', style: theme.textTheme.titleMedium),
            Text(
              '${data.slices.length} headings, '
              '${data.slices.fold<int>(0, (a, s) => a + s.pulses)} pulses'
              '${t == null ? '' : ' · ${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}'}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Center(
              child: SizedBox(
                width: 320,
                height: 320,
                child: CustomPaint(
                  key: const ValueKey('rotation-rose'),
                  painter: RotationRosePainter(data,
                      ink: theme.colorScheme.onSurface,
                      faint: theme.colorScheme.outlineVariant),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Center(
              child: Text(data.summary,
                  key: const ValueKey('rotation-summary'),
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
            ),
            const SizedBox(height: 4),
            Center(
              child: Text(
                'Wedge length: each heading\'s strongest signal over the '
                'rotation\'s strongest. Orange: unconfirmed pulses only.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
