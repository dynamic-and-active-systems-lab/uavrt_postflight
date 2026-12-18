// The telemetry log reader and the drone's flight path, on made-up .tlog
// files built here (no real telemetry goes in the repository). Positions
// are near NAU, Flagstaff.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uavrt_field_review/features/logs/flight_folder.dart';
import 'package:uavrt_field_review/features/logs/flight_layers.dart';
import 'package:uavrt_field_review/features/logs/flights_screen.dart';
import 'package:uavrt_field_review/features/logs/tlog_reader.dart';

final t0 = DateTime.utc(2026, 12, 18, 17, 0, 0);

/// One GLOBAL_POSITION_INT packet, MAVLink 1 or 2.
List<int> positionPacket({
  required double lat,
  required double lon,
  double relAlt = 30,
  int sys = 1,
  bool v2 = false,
  bool badCrc = false,
}) {
  final payload = ByteData(28)
    ..setUint32(0, 1000, Endian.little)
    ..setInt32(4, (lat * 1e7).round(), Endian.little)
    ..setInt32(8, (lon * 1e7).round(), Endian.little)
    ..setInt32(12, 2100000, Endian.little)
    ..setInt32(16, (relAlt * 1000).round(), Endian.little);
  var body = payload.buffer.asUint8List().toList();
  final List<int> head;
  if (v2) {
    while (body.isNotEmpty && body.last == 0) {
      body.removeLast(); // MAVLink 2 trims trailing zeros
    }
    head = [0xFD, body.length, 0, 0, 7, sys, 1, 33, 0, 0];
  } else {
    head = [0xFE, body.length, 7, sys, 1, 33];
  }
  var crc = TlogReader.checksum([...head.sublist(1), ...body], 104);
  if (badCrc) crc ^= 0x5555;
  return [...head, ...body, crc & 0xFF, crc >> 8];
}

/// A HEARTBEAT (message 0) in MAVLink 2, which the reader skips.
List<int> heartbeat() {
  final body = [0, 0, 0, 0, 2, 3, 81, 4, 3];
  final head = [0xFD, body.length, 0, 0, 1, 1, 1, 0, 0, 0];
  final crc = TlogReader.checksum([...head.sublist(1), ...body], 50);
  return [...head, ...body, crc & 0xFF, crc >> 8];
}

List<int> record(DateTime at, List<int> packet, {bool littleEndian = false}) {
  final t = ByteData(8)
    ..setUint64(0, at.microsecondsSinceEpoch,
        littleEndian ? Endian.little : Endian.big);
  return [...t.buffer.asUint8List(), ...packet];
}

/// A made-up flight: 60 positions, one a second, heading north from NAU.
Uint8List makeTlog() {
  final out = <int>[];
  for (var i = 0; i < 60; i++) {
    final at = t0.add(Duration(seconds: i));
    out.addAll(record(at, heartbeat()));
    out.addAll(record(at,
        positionPacket(lat: 35.1790 + i * 1e-4, lon: -111.6540, v2: i.isOdd)));
  }
  return Uint8List.fromList(out);
}

void main() {
  group('telemetry log reader', () {
    test('reads MAVLink 1 and 2 positions with their times', () {
      final t = TlogReader.parse(makeTlog(), now: DateTime.utc(2027));
      expect(t.points.length, 60);
      expect(t.damaged, 0);
      expect(t.systemId, 1);
      expect(t.points.first.utc, t0);
      expect(t.points[1].lat, closeTo(35.1791, 1e-7));
      expect(t.points[1].lon, closeTo(-111.6540, 1e-7));
      expect(t.points[1].relAltM, closeTo(30, 1e-3));
    });

    test('skips damaged, garbled and cut-off records, and no-fix positions',
        () {
      final bytes = <int>[
        ...record(t0, positionPacket(lat: 35.18, lon: -111.65)),
        ...[1, 2, 3, 0xFE, 9], // garbage between records
        ...record(t0, positionPacket(lat: 35.19, lon: -111.65, badCrc: true)),
        ...record(t0, positionPacket(lat: 0, lon: 0)),
        ...record(t0.add(const Duration(seconds: 1)),
            positionPacket(lat: 35.20, lon: -111.65, v2: true)),
        ...record(t0, positionPacket(lat: 35.21, lon: -111.65)).sublist(0, 20),
      ];
      final t = TlogReader.parse(Uint8List.fromList(bytes),
          now: DateTime.utc(2027));
      expect([for (final p in t.points) p.lat], [35.18, 35.20]);
      expect(t.damaged, 1);
    });

    test('a little-endian time is read as TagTracker reads it', () {
      final t = TlogReader.parse(
          Uint8List.fromList(record(t0, positionPacket(lat: 35.18, lon: -111.65),
              littleEndian: true)),
          now: DateTime.utc(2027));
      expect(t.points.single.utc, t0);
    });

    test('keeps the vehicle named, else the one that sent the most', () {
      final bytes = Uint8List.fromList([
        for (var i = 0; i < 3; i++)
          ...record(t0, positionPacket(lat: 35.18, lon: -111.65, sys: 1)),
        ...record(t0, positionPacket(lat: 35.30, lon: -111.65, sys: 2)),
      ]);
      expect(TlogReader.parse(bytes, now: DateTime.utc(2027)).systemId, 1);
      final two =
          TlogReader.parse(bytes, vehicleId: 2, now: DateTime.utc(2027));
      expect(two.points.single.lat, 35.30);
    });

    test('a window keeps the run\'s time and thins for drawing', () {
      final t = TlogReader.parse(makeTlog(), now: DateTime.utc(2027));
      final w = t.window(
        start: t0.add(const Duration(seconds: 10)),
        stop: t0.add(const Duration(seconds: 20)),
        minGap: const Duration(seconds: 3),
      );
      expect(w.first.utc, t0.add(const Duration(seconds: 10)));
      expect(w.last.utc, t0.add(const Duration(seconds: 20)));
      expect(w.length, 5); // 10, 13, 16, 19 and the last, 20
    });
  });

  group('the flight path', () {
    late Directory tmp;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('uavrt_tlog_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      SharedPreferences.setMockInitialValues({});
    });

    Directory session({Map<String, Object?>? sidecar, bool tlog = true}) {
      final d = Directory('${tmp.path}/TagTracker-Session-2026-12-18-10-00-00-000')
        ..createSync();
      File('test/fixtures/pulse_logs/position_x_21.csv')
          .copySync('${d.path}/Pulse-2026-12-18-10-00-00-000.csv');
      if (sidecar != null) {
        File('${d.path}/Pulse-2026-12-18-10-00-00-000.json')
            .writeAsStringSync(jsonEncode(sidecar));
      }
      if (tlog) {
        File('${d.path}/2026-12-18 09-59-00.tlog').writeAsBytesSync(makeTlog());
      }
      return d;
    }

    Map<String, Object?> sidecar({String? telemetry = '2026-12-18 09-59-00.tlog'}) =>
        {
          'sidecar_version': 1,
          'pulse_log': 'Pulse-2026-12-18-10-00-00-000.csv',
          'start_utc': '2026-12-18T17:00:10.000Z',
          'stop_utc': '2026-12-18T17:00:40.000Z',
          'vehicle_id': 1,
          'telemetry_file': telemetry,
        };

    Future<TelemetryPath> pathFor(Directory d) {
      final f = FlightFolder(d);
      return TelemetryPath.forLog(f, f.pulseLogs.single);
    }

    test('the sidecar\'s telemetry log, from its start to its stop', () async {
      final p = await pathFor(session(sidecar: sidecar()));
      expect(p.hasPath, isTrue);
      expect(p.file, '2026-12-18 09-59-00.tlog');
      // 17:00:10 to 17:00:40, thinned to one every half second: 31 points.
      expect(p.points.length, 31);
      expect(p.points.first.latitude, closeTo(35.1790 + 10e-4, 1e-7));
    });

    test('without a sidecar, a paired file or the file, it says why',
        () async {
      expect((await pathFor(session(tlog: false))).why,
          'no sidecar names a telemetry log');
    });

    test('a sidecar with no telemetry log yet', () async {
      expect((await pathFor(session(sidecar: sidecar(telemetry: null)))).why,
          'TagTracker had not paired a telemetry log');
    });

    test('a telemetry log named but not copied', () async {
      expect((await pathFor(session(sidecar: sidecar(), tlog: false))).why,
          '2026-12-18 09-59-00.tlog is not in the folder');
    });

    test('the view draws the telemetry path, or the pulses joined, or none',
        () async {
      final d = session(sidecar: sidecar());
      final f = FlightFolder(d);
      final opened =
          OpenedFlight(folder: f, log: PulseLogSummary.of(f.pulseLogs.single));
      final telemetry = await TelemetryPath.forLog(f, f.pulseLogs.single);
      var view = FlightView(flight: opened, tag: 7);
      expect(view.pathIsTelemetry, isFalse);
      expect(view.pathLabel, 'Flight path from the pulse positions');
      view = view.copyWith(telemetry: telemetry);
      expect(view.pathIsTelemetry, isTrue);
      expect(view.track, telemetry.points);
      expect(view.pathLabel, 'Flight path from 2026-12-18 09-59-00.tlog');
      Iterable<Key?> keys(FlightView v) => flightLayers(v).map((w) => w.key);
      expect(keys(view), contains(const ValueKey('flight-path-telemetry')));
      // Hidden: no path at all, and the pulses still drawn.
      final hidden = view.copyWith(showPath: false);
      expect(keys(hidden), isNot(contains(const ValueKey('flight-path-telemetry'))));
      expect(keys(hidden), isNot(contains(const ValueKey('flight-track'))));
      expect(keys(hidden), contains(const ValueKey('flight-pulses')));
      expect(hidden.pulses.length, view.pulses.length);
    });

    test('the switch is remembered', () async {
      expect(await FlightPathSetting.load(), isTrue);
      await FlightPathSetting.save(false);
      expect(await FlightPathSetting.load(), isFalse);
    });
  });
}
