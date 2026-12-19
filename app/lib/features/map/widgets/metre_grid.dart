// The local x, y metres view (Michael, 2026-12-19, the old plotter's
// "x, y" axes): no basemap, a grid in metres east (x) and north (y) of the
// takeoff point, the log's first position, which is the origin
// python/fieldreview.py and the signal map use (geodesy.geo2enu). Every
// layer of the flight stays drawn on it. The map's own projection is kept;
// over a survey's few kilometres the grid's squares stay square to well
// under 1%, and the grid lines themselves are placed exactly by the same
// flat-earth frame as the Python.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../analysis/surface.dart' show LocalFrame;

/// A grid spacing of 1, 2 or 5 times a power of ten, about [span] / [lines].
double niceStep(double span, {int lines = 6}) {
  if (!(span > 0)) return 10;
  final raw = span / lines;
  final p = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
  for (final m in [1.0, 2.0, 5.0, 10.0]) {
    if (m * p >= raw) return m * p;
  }
  return 10 * p;
}

class MetreGridLayer extends StatelessWidget {
  const MetreGridLayer({super.key, required this.frame});

  final LocalFrame frame;

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    final b = camera.visibleBounds;
    final x0 = frame.east(b.west), x1 = frame.east(b.east);
    final y0 = frame.north(b.south), y1 = frame.north(b.north);
    final step = niceStep(math.max(x1 - x0, y1 - y0));
    final lines = <Polyline>[];
    final labels = <Marker>[];
    const ink = Color(0xFF64748B);
    String m(double v) => '${v.round()} m';
    for (var x = (x0 / step).ceil() * step; x <= x1; x += step) {
      final lon = frame.lon(x);
      final axis = x.abs() < step / 2;
      lines.add(Polyline(
        points: [LatLng(b.south, lon), LatLng(b.north, lon)],
        color: axis ? Colors.black87 : ink.withValues(alpha: 0.45),
        strokeWidth: axis ? 1.6 : 0.8,
      ));
      labels.add(Marker(
        point: LatLng(frame.lat(y0 + (y1 - y0) * 0.06), lon),
        width: 70,
        height: 16,
        child: Center(
          child: Text(m(x), style: const TextStyle(fontSize: 11, color: Colors.black87)),
        ),
      ));
    }
    for (var y = (y0 / step).ceil() * step; y <= y1; y += step) {
      final lat = frame.lat(y);
      final axis = y.abs() < step / 2;
      lines.add(Polyline(
        points: [LatLng(lat, b.west), LatLng(lat, b.east)],
        color: axis ? Colors.black87 : ink.withValues(alpha: 0.45),
        strokeWidth: axis ? 1.6 : 0.8,
      ));
      labels.add(Marker(
        point: LatLng(lat, frame.lon(x0 + (x1 - x0) * 0.035)),
        width: 70,
        height: 16,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(m(y), style: const TextStyle(fontSize: 11, color: Colors.black87)),
        ),
      ));
    }
    return IgnorePointer(
      child: Stack(
        key: const ValueKey('metre-grid'),
        children: [
          const ColoredBox(color: Color(0xFFF4F4F2), child: SizedBox.expand()),
          PolylineLayer(polylines: lines),
          MarkerLayer(markers: labels),
        ],
      ),
    );
  }
}
