// The Dart pulse log reader against the Python one.
//
// Each fixture in test/fixtures/pulse_logs is a made-up log in one of the
// layouts TagTracker has written (no real animal or tag data goes in the
// repository), with the answer python/readpulsetable.py gave for exactly
// that file, both written by tool/export_reader_fixtures.py. Real logs are
// compared in place by the opt-in test real_logs_test.dart. The Dart
// reader must give the same rows, bit for bit, the same warning and the same
// error; and the rows the app keeps must be those rows less heartbeats and
// rows with no finite signal strength, counted exactly.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uavrt_field_review/features/logs/pulse_log_reader.dart';

double _py(String repr) => PulseLogReader.pyFloat(repr)!;

bool _same(double a, double b) =>
    (a.isNaN && b.isNaN) || (a == b && a.isNegative == b.isNegative);

void main() {
  final dir = Directory('test/fixtures/pulse_logs');
  final names = dir
      .listSync()
      .whereType<File>()
      .map((f) => f.path)
      .where((p) => p.endsWith('.expected.json'))
      .map((p) => p.split(Platform.pathSeparator).last.replaceAll('.expected.json', ''))
      .toList()
    ..sort();

  test('there are fixtures for every header variant', () {
    expect(names.length, greaterThanOrEqualTo(15));
  });

  for (final name in names) {
    test('matches Python on $name', () {
      final expected = jsonDecode(
              File('${dir.path}/$name.expected.json').readAsStringSync())
          as Map<String, Object?>;
      final bytes = File('${dir.path}/$name.csv').readAsBytesSync();
      final error = expected['error'] as String?;
      if (error != null) {
        expect(
          () => PulseLogReader.readBytes(bytes),
          throwsA(isA<PulseLogException>()
              .having((e) => e.message, 'message', error)),
        );
        return;
      }
      final read = PulseLogReader.readBytes(bytes);
      expect(read.pythonWarning, expected['warning']);
      final rows = (expected['rows']! as List).cast<List<Object?>>();
      expect(read.pythonRecords.length, rows.length);
      for (var i = 0; i < rows.length; i++) {
        final want = [for (final v in rows[i]) _py(v! as String)];
        final got = read.pythonRecords[i].values;
        for (var c = 0; c < PulseLogReader.nKeep; c++) {
          expect(_same(got[c], want[c]), isTrue,
              reason: '$name row $i ${PulseLogReader.columns[c]}: '
                  'Dart ${got[c]}, Python ${rows[i][c]}');
        }
      }
      // The rows the app keeps: Python's, less heartbeats and non-finite snr.
      final heartbeat = [for (final r in rows) _py(r[2]! as String) == 0];
      final nonFinite = [
        for (var i = 0; i < rows.length; i++)
          !heartbeat[i] && !_py(rows[i][5]! as String).isFinite,
      ];
      expect(read.heartbeatsDropped, heartbeat.where((b) => b).length);
      expect(read.nonFiniteSnrDropped, nonFinite.where((b) => b).length);
      final keptPython = [
        for (var i = 0; i < rows.length; i++)
          if (!heartbeat[i] && !nonFinite[i]) i,
      ];
      expect(read.records.length, keptPython.length);
      for (var k = 0; k < keptPython.length; k++) {
        expect(identical(read.records[k], read.pythonRecords[keptPython[k]]),
            isTrue);
      }
    });
  }

  test('-inf signal strengths are left out and said', () {
    final read = PulseLogReader.readBytes(
        File('${dir.path}/headerless_20_collapsed_times.csv').readAsBytesSync());
    expect(read.nonFiniteSnrDropped, greaterThan(0));
    expect(read.note, contains('no finite signal strength'));
  });

  test('heartbeat rows are left out and said', () {
    final read = PulseLogReader.readBytes(
        File('${dir.path}/heartbeat_rows.csv').readAsBytesSync());
    expect(read.heartbeatsDropped, 3);
    expect(read.note, contains('3 heartbeat row(s)'));
  });

  group('heartbeat rows', () {
    const header = '# 7, tag_id, frequency_hz, start_time_seconds, '
        'predict_next_start_seconds, snr, stft_score, group_seq_counter, '
        'group_ind, group_snr, noise_psd, detection_status, confirmed_status, '
        'latitude, longitude, altitude_rel, roll_deg, pitch_deg, yaw_deg, '
        'antenna_offset';
    String row(int freq, double t, String snr) =>
        '7, 3, $freq, $t, ${t + 1}, $snr, 0.1, 1, 1, 20, 1e-9, 1, 1, '
        '35.1, -111.6, 30, 0, 0, 0, 0';

    test('are left out and counted', () {
      final read = PulseLogReader.readText([
        header,
        row(150000000, 10, '20.5'),
        row(0, 11, '0'),
        row(150000000, 12, '-inf'),
        row(150000000, 13, '22.0'),
      ].join('\n'));
      expect(read.pythonRecords.length, 4);
      expect(read.records.map((r) => r.startTimeSeconds), [10, 13]);
      expect(read.heartbeatsDropped, 1);
      expect(read.nonFiniteSnrDropped, 1);
      expect(read.note, contains('1 heartbeat row(s)'));
      expect(read.tags, [3]);
    });
  });

  group('numbers read as Python float() reads them', () {
    // Answers from Python 3, `repr(float(s))`, or null where it raises.
    const cases = <(String, String?)>[
      (' 1.5 ', '1.5'), ('1.', '1.0'), ('-.5', '-0.5'), ('+3', '3.0'),
      ('1e5', '100000.0'), ('1E-3', '0.001'), ('1_000.5', '1000.5'),
      ('inf', 'inf'), ('-Infinity', '-inf'), ('NaN', 'nan'), ('+nan', 'nan'),
      (' -inf\t', '-inf'), ('', null), ('abc', null), ('1.5.2', null),
      ('0x10', null), ('1e', null), ('_1', null), ('1__0', null),
      ('1.69232e+09', '1692320000.0'), ('\u00a01.0\u00a0', '1.0'),
    ];
    for (final (s, want) in cases) {
      test('"$s"', () {
        final got = PulseLogReader.pyFloat(s);
        if (want == null) {
          expect(got, isNull);
        } else {
          expect(_same(got!, _py(want)), isTrue, reason: '$got');
        }
      });
    }
  });
}
