// Copied from TriTrack (github not public)
// lib/features/map/services/us_outline.dart at commit 90967b6 on 2026-12-17;
// changes: none.

import 'package:latlong2/latlong.dart';

part 'us_outline_data.dart';

/// **Whether a place is in the United States, for choosing the online map**
/// (task 11.349).
///
/// Inside the United States the online map is USGS's The National Map by
/// default, with a switch to Esri's; everywhere else it is Esri's. The map
/// asks this about its center as it moves.
///
/// **Decided against a bundled outline, not a service**, so it answers with
/// no connection and costs nothing: Natural Earth's 1:50 million "United
/// States of America" (public domain), the fifty states and the District of
/// Columbia, simplified to about a kilometer. How it is made, and what is
/// left out on purpose (Puerto Rico and the other territories), is in
/// `scripts/us_outline/build.sh`. Close to a border the answer may be wrong
/// for up to about a kilometer, which only changes whose map is drawn there.
abstract final class UsOutline {
  /// Whether [point] is inside the outline.
  static bool contains(LatLng point) {
    final lon = point.longitude;
    final lat = point.latitude;
    for (var r = 0; r < _usRings.length; r++) {
      final b = _bounds[r];
      if (lon < b[0] || lon > b[2] || lat < b[1] || lat > b[3]) continue;
      if (_inRing(_usRings[r], lon, lat)) return true;
    }
    return false;
  }

  /// Each ring's west, south, east, north, so most rings are passed over
  /// with four comparisons.
  static final List<List<double>> _bounds = [
    for (final ring in _usRings) _ringBounds(ring),
  ];

  static List<double> _ringBounds(List<double> ring) {
    var west = double.infinity, south = double.infinity;
    var east = double.negativeInfinity, north = double.negativeInfinity;
    for (var i = 0; i < ring.length; i += 2) {
      final x = ring[i], y = ring[i + 1];
      if (x < west) west = x;
      if (x > east) east = x;
      if (y < south) south = y;
      if (y > north) north = y;
    }
    return [west, south, east, north];
  }

  /// Even-odd ray casting over one ring of longitude, latitude pairs.
  static bool _inRing(List<double> ring, double x, double y) {
    var inside = false;
    final n = ring.length ~/ 2;
    for (var i = 0, j = n - 1; i < n; j = i++) {
      final xi = ring[2 * i], yi = ring[2 * i + 1];
      final xj = ring[2 * j], yj = ring[2 * j + 1];
      if ((yi > y) != (yj > y) &&
          x < (xj - xi) * (y - yi) / (yj - yi) + xi) {
        inside = !inside;
      }
    }
    return inside;
  }
}
