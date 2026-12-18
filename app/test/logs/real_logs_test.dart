// Opt-in: the Dart reader against the Python one on every real log on this
// machine, read where it is. Nothing is copied into the repository (no real
// animal or tag data goes there; Michael, 2026-12-18).
//
//   UAVRT_REAL_LOGS=1 flutter test test/logs/real_logs_test.dart
//
// Logs are found under $UAVRT_FLIGHT_DATA (else the OneDrive
// FLIGHT_TESTING_DATA folder) and ~/Developer/TAGTRACKER_LOGS; every
// Pulse-*.csv and Rotation-*.csv in them. The Python answers come from
// tool/export_reader_fixtures.py --read-many, which runs
// python/readpulsetable.py unchanged. Skipped unless UAVRT_REAL_LOGS is set
// and at least one of the folders is there.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uavrt_field_review/features/logs/pulse_log_reader.dart';

List<File> _realLogs() {
  final home = Platform.environment['HOME'] ?? '';
  final roots = [
    Platform.environment['UAVRT_FLIGHT_DATA'] ??
        '$home/Library/CloudStorage/OneDrive-NorthernArizonaUniversity/'
            'FLIGHT_TESTING_DATA',
    '$home/Developer/TAGTRACKER_LOGS',
  ];
  final out = <File>[];
  for (final r in roots) {
    final d = Directory(r);
    if (!d.existsSync()) continue;
    for (final e in d.listSync(recursive: true, followLinks: false)) {
      if (e is! File) continue;
      final n = e.uri.pathSegments.last;
      if (n.toLowerCase().endsWith('.csv') &&
          (n.startsWith('Pulse-') || n.startsWith('Rotation-'))) {
        out.add(e);
      }
    }
  }
  return out..sort((a, b) => a.path.compareTo(b.path));
}

bool _same(double a, double b) =>
    (a.isNaN && b.isNaN) || (a == b && a.isNegative == b.isNegative);

void main() {
  final optIn = Platform.environment['UAVRT_REAL_LOGS'] == '1';
  final logs = optIn ? _realLogs() : const <File>[];

  test('every real log reads as the Python reads it', () async {
    final python = await Process.start(
        'python3', ['tool/export_reader_fixtures.py', '--read-many']);
    // Read the answers while the paths are still being written, or both
    // sides fill their pipes and wait on each other.
    final answersFuture = python.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .toList();
    python.stderr.drain<void>();
    python.stdin.writeln(logs.map((f) => f.path).join('\n'));
    await python.stdin.close();
    final answers = await answersFuture;
    expect(await python.exitCode, 0);
    expect(answers.length, logs.length);
    var rows = 0, rejected = 0, heartbeats = 0, nonFinite = 0;
    for (var i = 0; i < logs.length; i++) {
      final want = jsonDecode(answers[i]) as Map<String, Object?>;
      final where = logs[i].path;
      if (want['error'] != null) {
        rejected++;
        expect(() => PulseLogReader.readBytes(logs[i].readAsBytesSync()),
            throwsA(isA<PulseLogException>()
                .having((e) => e.message, 'message', want['error'])),
            reason: where);
        continue;
      }
      final read = PulseLogReader.readBytes(logs[i].readAsBytesSync());
      expect(read.pythonWarning, want['warning'], reason: where);
      final wantRows = (want['rows']! as List).cast<List<Object?>>();
      expect(read.pythonRecords.length, wantRows.length, reason: where);
      for (var r = 0; r < wantRows.length; r++) {
        for (var c = 0; c < PulseLogReader.nKeep; c++) {
          final w = PulseLogReader.pyFloat(wantRows[r][c]! as String)!;
          if (!_same(read.pythonRecords[r].values[c], w)) {
            fail('$where row $r ${PulseLogReader.columns[c]}: Dart '
                '${read.pythonRecords[r].values[c]}, Python ${wantRows[r][c]}');
          }
        }
      }
      rows += wantRows.length;
      heartbeats += read.heartbeatsDropped;
      nonFinite += read.nonFiniteSnrDropped;
    }
    // ignore: avoid_print
    print('REAL LOGS ${logs.length} files: ${logs.length - rejected} read, '
        '$rejected rejected by both, $rows rows matched, $heartbeats '
        'heartbeat rows, $nonFinite non-finite signal strengths');
  },
      skip: !optIn
          ? 'Set UAVRT_REAL_LOGS=1 to compare with the real logs.'
          : logs.isEmpty
              ? 'No real logs on this machine.'
              : false,
      timeout: const Timeout(Duration(minutes: 20)));
}
