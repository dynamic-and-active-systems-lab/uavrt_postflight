// What the app puts in a Google Earth export for an open flight: the
// signal map as shown (the floor applied), the selected pulses, the
// strongest signal and lobes, and, when they are on the map, the flight
// path, the on-board bearings and the position estimate.
import '../logs/pulse_log_reader.dart';
import 'kmz.dart';
import 'surface.dart';

KmzContent signalMapKmzContent({
  required String name,
  required int tag,
  required List<PulseRecord> records,
  required SignalMap map,
  double? floorDb,
  List<(double, double)> track = const [],
  List<KmlLine> bearings = const [],
  (double, double)? estimate,
}) {
  final g = map.grid;
  List<double>? lats, lons, values;
  if (g != null) {
    final mask = signalFloor(g, floorDb).mask;
    lats = [for (final y in g.ys) map.frame.lat(y)];
    lons = [for (final x in g.xs) map.frame.lon(x)];
    values = [
      for (var i = 0; i < g.values.length; i++)
        mask[i] == 1 ? g.values[i] : double.nan,
    ];
  }
  final pts = [
    for (final i in map.selected)
      if (records[i].snr.isFinite) records[i],
  ];
  return KmzContent(
    name: name,
    description: 'Tag $tag, signal strength',
    valueName: 'SNR (dB)',
    gridLats: lats,
    gridLons: lons,
    gridValues: values,
    pointLat: [for (final p in pts) p.lat],
    pointLon: [for (final p in pts) p.lon],
    pointValue: [for (final p in pts) p.snr],
    pointFolderName: 'Pulses (tag $tag)',
    markerLat: [for (final p in map.peaks) p.lat],
    markerLon: [for (final p in map.peaks) p.lon],
    markerNames: [
      for (final p in map.peaks)
        p.rank == 0 ? 'Strongest signal (not the tag position)' : 'Lobe ${p.rank + 1}',
    ],
    markerFolderName: 'Signal peaks',
    track: track,
    bearings: bearings,
    estimate: estimate,
  );
}
