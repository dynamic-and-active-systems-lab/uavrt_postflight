// Opt-in: the telemetry log reader on every real .tlog on this machine,
// read where it is; nothing real is copied into the repository.
//
//   UAVRT_REAL_LOGS=1 flutter test test/logs/real_tlogs_test.dart
//
// For each log it reports the positions read, the packets that failed their
// checksum and the time taken. Where a folder holds both a telemetry log
// and pulse logs with real positions, it also measures how far each pulse
// position is from the telemetry track: both are the drone's position, from
// two different recorders, so they should agree within a few meters.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:uavrt_field_review/features/logs/pulse_log_reader.dart';
import 'package:uavrt_field_review/features/logs/tlog_reader.dart';

List<File> _find(String suffix) {
  final home = Platform.environment['HOME'] ?? '';
  final roots = [
    Platform.environment['UAVRT_FLIGHT_DATA'] ??
        '$home/Library/CloudStorage/OneDrive-NorthernArizonaUniversity/'
            'FLIGHT_TESTING_DATA',
    '$home/Developer/TAGTRACKER_LOGS',
  ];
  return [
    for (final r in roots)
      if (Directory(r).existsSync())
        for (final e in Directory(r).listSync(recursive: true))
          if (e is File && e.path.toLowerCase().endsWith(suffix)) e,
  ]..sort((a, b) => a.path.compareTo(b.path));
}

double _meters(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371000.0;
  final dLat = (lat2 - lat1) * math.pi / 180;
  final dLon = (lon2 - lon1) * math.pi / 180 * math.cos(lat1 * math.pi / 180);
  return r * math.sqrt(dLat * dLat + dLon * dLon);
}

void main() {
  final optIn = Platform.environment['UAVRT_REAL_LOGS'] == '1';
  final tlogs = optIn ? _find('.tlog') : const <File>[];

  test('every real telemetry log reads', () {
    var withPositions = 0, damaged = 0, points = 0;
    final tunnel = <int, int>{};
    var bearings = 0;
    final watch = Stopwatch();
    var biggest = 0, biggestMs = 0;
    final tracks = <String, List<List<TlogPoint>>>{}; // folder -> tracks
    for (final f in tlogs) {
      final bytes = f.readAsBytesSync();
      watch
        ..reset()
        ..start();
      final t = TlogReader.parse(bytes);
      watch.stop();
      if (bytes.length > biggest) {
        biggest = bytes.length;
        biggestMs = watch.elapsedMilliseconds;
      }
      damaged += t.damaged;
      points += t.points.length;
      t.tunnelCommands.forEach((k, v) => tunnel[k] = (tunnel[k] ?? 0) + v);
      bearings += t.bearings.length;
      if (t.points.isEmpty) continue;
      withPositions++;
      (tracks[f.parent.path] ??= []).add(t.window(minGap: Duration.zero));
    }
    // Each pulse log beside telemetry logs: the median distance from its
    // pulses to the nearest position of the telemetry log that fits it best.
    // A folder often holds several flights, so the best fit is the one
    // flown at the same time.
    final medians = <double>[];
    for (final e in tracks.entries) {
      for (final log in Directory(e.key).listSync().whereType<File>().where(
          (f) =>
              f.uri.pathSegments.last.startsWith('Pulse-') &&
              f.path.endsWith('.csv'))) {
        final List<PulseRecord> pulses;
        try {
          pulses = PulseLogReader.readBytes(log.readAsBytesSync())
              .records
              .take(100)
              .toList();
        } on PulseLogException {
          continue;
        }
        var best = double.infinity;
        for (final track in e.value) {
          final d = [
            for (final r in pulses)
              track.fold<double>(double.infinity,
                  (m, pt) => math.min(m, _meters(r.lat, r.lon, pt.lat, pt.lon))),
          ]..sort();
          if (d.isNotEmpty) best = math.min(best, d[d.length ~/ 2]);
        }
        if (best.isFinite) medians.add(best);
      }
    }
    medians.sort();
    String q(double f) => medians.isEmpty
        ? '-'
        : medians[(f * (medians.length - 1)).round()].toStringAsFixed(1);
    final within10 = medians.where((m) => m <= 10).length;
    // ignore: avoid_print
    print('REAL TLOGS ${tlogs.length} files, $withPositions with positions, '
        '$points positions, $damaged damaged position packets; largest '
        '${(biggest / 1e6).toStringAsFixed(1)} MB read in $biggestMs ms. '
        '${medians.length} pulse logs beside telemetry: median distance to '
        'the best-fitting track ${q(0.5)} m (quartiles ${q(0.25)}, '
        '${q(0.75)}); $within10 within 10 m. Tunnel messages by TagTracker '
        'command: ${(tunnel.keys.toList()..sort()).map((k) => '$k:${tunnel[k]}').join(' ')}; '
        'on-board bearings $bearings');
  },
      skip: !optIn
          ? 'Set UAVRT_REAL_LOGS=1 to read the real telemetry logs.'
          : tlogs.isEmpty
              ? 'No real telemetry logs on this machine.'
              : false,
      timeout: const Timeout(Duration(minutes: 30)));
}
