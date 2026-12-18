// Copied from TriTrack (github not public)
// lib/core/format/distance_units.dart at commit 90967b6 on 2026-12-17;
// changes: none.

/// **The one Units setting's vocabulary** (task 11.394 item 1): meters or
/// feet, chosen once in Layers & Filters and read by everything a person sees
/// as a length — the measure tool, the scale bar, contour lines and their
/// labels, heights on the elevation profile, and the distances and precisions
/// on the Log, truth points, Position and Record.
///
/// **A display preference, not data.** Every stored length is meters whatever
/// this says, and every export stays metric: an export is data, and a column
/// that changed its unit with a person's preference could not be compared with
/// a teammate's. Feet exist only on the way out to the screen and on the way
/// in from a field a person types a length into.
///
/// Pure Dart (no Flutter): the contour worker's isolate imports this too.
library;

/// Meters in one foot (exact, by definition).
const double metersPerFoot = 0.3048;

/// Meters in one international mile (exact: 5,280 feet).
const double metersPerMile = 5280 * metersPerFoot;

enum DistanceUnits {
  meters,
  feet;

  /// `m` or `ft`: the short word beside a whole-number length.
  String get suffix => switch (this) {
        DistanceUnits.meters => 'm',
        DistanceUnits.feet => 'ft',
      };

  /// *Meters* or *feet*, for a sentence ("Radius in meters").
  String get word => switch (this) {
        DistanceUnits.meters => 'meters',
        DistanceUnits.feet => 'feet',
      };

  /// [meters] as a number of this unit.
  double fromMeters(double meters) =>
      this == DistanceUnits.feet ? meters / metersPerFoot : meters;

  /// A number a person typed, in this unit, as meters.
  double toMeters(double value) =>
      this == DistanceUnits.feet ? value * metersPerFoot : value;
}

/// **A distance between two places**, as the measure tool, the navigation
/// line, the compass and the Log print it. Meters: *850 m* below a kilometer,
/// *1.23 km* from there. Feet: *2790 ft* below a mile, *1.23 mi* from there
/// (a foot count in the tens of thousands reads as a mistake).
///
/// [bigDecimals] is the decimals of the large unit (km or mi): two on the
/// measure tool and the compass, one on the Log's rows.
String formatDistance(
  double meters,
  DistanceUnits units, {
  int bigDecimals = 2,
}) {
  switch (units) {
    case DistanceUnits.meters:
      return meters >= 1000
          ? '${(meters / 1000).toStringAsFixed(bigDecimals)} km'
          : '${meters.toStringAsFixed(0)} m';
    case DistanceUnits.feet:
      return meters >= metersPerMile
          ? '${(meters / metersPerMile).toStringAsFixed(bigDecimals)} mi'
          : '${(meters / metersPerFoot).round()} ft';
  }
}

/// **A short length in whole units** — a precision, a height, a GPS accuracy:
/// *±12 m* becomes *±39 ft*. No kilometers or miles; a height of a mountain
/// is *3851 m*, not *3.85 km*.
String formatLength(double meters, DistanceUnits units) =>
    '${units.fromMeters(meters).round()} ${units.suffix}';

/// A precision a person typed, like *7.5*: whole when it is whole, and one
/// decimal otherwise, in [units]. Meters keep the value exactly as typed.
String formatPrecision(double meters, DistanceUnits units) {
  final value = units.fromMeters(meters);
  final rounded = units == DistanceUnits.meters
      ? value
      : (value * 10).round() / 10;
  final text = rounded.toString();
  return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
}
