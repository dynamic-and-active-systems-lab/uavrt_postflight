// What the app puts in a Google Earth export for an open flight: the
// signal map as shown (the floor applied), the selected pulses, the
// strongest signal and lobes, and, when they are on the map, the flight
// path, the on-board bearings and the position estimate.
import '../logs/pulse_log_reader.dart';
import 'kmz.dart';
import 'signal_map_layers.dart' show slopeDescription, slopeRay;
import 'surface.dart';

KmzContent signalMapKmzContent({
  required String name,
  required int tag,
  required List<PulseRecord> records,
  required SignalMap map,
  double? floorDb,
  List<(double, double)> track = const [],
  List<double>? trackAlts,
  double? takeoffElevation,
  List<KmlLine> bearings = const [],
  (double, double)? estimate,
  bool slopeBearing = false,
  (double, double)? knownTag,
}) {
  // Colored by another property, the map and the pulses carry it, as the
  // Python plotter exports its Property (time in seconds since the log's
  // first row); the floor is a signal strength level and is not applied.
  final p = map.property;
  final t0 = records.isEmpty ? 0.0 : records.first.startTimeSeconds;
  final g = map.displayGrid;
  List<double>? lats, lons, values;
  if (g != null) {
    final mask = signalFloor(g, p == PulseProperty.snr ? floorDb : null).mask;
    lats = [for (final y in g.ys) map.frame.lat(y)];
    lons = [for (final x in g.xs) map.frame.lon(x)];
    values = [
      for (var i = 0; i < g.values.length; i++)
        mask[i] == 1 ? g.values[i] : double.nan,
    ];
  }
  final pts = [
    for (final i in map.selected)
      if (p.of(records[i], t0).isFinite) records[i],
  ];
  final valueName = switch (p) {
    PulseProperty.snr => 'SNR (dB)',
    PulseProperty.score => 'Detection score',
    PulseProperty.time => 'Time (s)',
    PulseProperty.altitude => 'Altitude (m)',
  };
  return KmzContent(
    name: name,
    description: 'Tag $tag, ${p == PulseProperty.snr ? 'signal strength' : p.label.toLowerCase()}'
        '${takeoffElevation == null ? '; no saved terrain at takeoff, so the pulses are on the ground' : '; altitudes are ${takeoffElevation.toStringAsFixed(1)} m (terrain at takeoff) + height above launch'}',
    valueName: valueName,
    gridLats: lats,
    gridLons: lons,
    gridValues: values,
    pointLat: [for (final p in pts) p.lat],
    pointLon: [for (final p in pts) p.lon],
    pointValue: [for (final r in pts) p.of(r, t0)],
    pointFolderName: 'Pulses (tag $tag)',
    // As python/pulseplotter.py: alt_abs = alt_rel + the takeoff elevation,
    // absolute; without terrain, on the ground (kmzwrite's default).
    pointAlt: takeoffElevation == null
        ? null
        : [for (final r in pts) r.altRel + takeoffElevation],
    pointAltitudeMode: takeoffElevation == null ? 'clampToGround' : 'absolute',
    markerLat: [for (final p in map.peaks) p.lat],
    markerLon: [for (final p in map.peaks) p.lon],
    markerNames: [
      for (final p in map.peaks)
        p.rank == 0 ? 'Strongest signal (not the tag position)' : 'Lobe ${p.rank + 1}',
    ],
    markerFolderName: 'Signal peaks',
    track: track,
    trackAlt: takeoffElevation == null || trackAlts == null
        ? null
        : [for (final a in trackAlts) a + takeoffElevation],
    trackAltitudeMode: 'absolute',
    bearings: bearings,
    estimate: estimate,
    knownTag: knownTag,
    slopeBearing: !slopeBearing || slopeRay(map) == null
        ? null
        : KmlLine('Surface-slope bearing (experimental)', slopeRay(map)!,
            description: slopeDescription(map)),
  );
}
