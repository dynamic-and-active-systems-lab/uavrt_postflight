// A session TagTracker wrote on 2026-12-18 while flying the simulated
// aircraft (PX4 SITL and MavlinkTagController2 --simulator) near NAU,
// Flagstaff: two rotations, about 390 m apart, at a simulated tag. Every
// position in it is simulated. The .tlog is cut down to the position
// messages inside the two pulse logs' windows and the two BEARING_RESULTs.
//
// The simulator places its transmitter 4 km at 135 degrees from wherever
// the drone is when detection starts, and detection was started once per
// rotation, so each rotation's bearing points at a different transmitter.
// Both read 134.75 degrees: parallel, and the estimate is rightly refused.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uavrt_field_review/features/logs/bearing_layers.dart';
import 'package:uavrt_field_review/features/logs/pulse_log_reader.dart';
import 'package:uavrt_field_review/features/logs/tlog_reader.dart';
import 'package:uavrt_field_review/localization/coordinate_projection.dart';
import 'package:uavrt_field_review/localization/localization_types.dart';

const _dir = 'test/fixtures/sim_session';

PulseLogRead _read(String name) =>
    PulseLogReader.readBytes(File('$_dir/$name').readAsBytesSync());

void main() {
  test('each log TagTracker wrote holds one rotation of type-20 pulses', () {
    for (final name in [
      'Pulse-2026-12-18-20-49-31-251.csv',
      'Pulse-2026-12-18-20-58-19-116.csv',
      'Rotation-1.csv',
      'Rotation-2.csv',
    ]) {
      final r = _read(name);
      expect(r.records.length, 8, reason: name);
      expect(r.records.every((p) => p.isPythonPulse), isTrue, reason: name);
      expect({for (final p in r.records) p.tagId}, {2}, reason: name);
      expect({for (final p in r.records) p.sliceId}.length, 8, reason: name);
      // Yaw steps through the rotation, 45 degrees a slice.
      final steps = {
        for (final p in r.records) ((p.yawDeg / 45).round() % 8 + 8) % 8
      };
      expect(steps.length, 8, reason: name);
    }
  });

  test('the on-board bearings are in the telemetry log', () {
    final t = TlogReader.parse(
        File('$_dir/2026-12-18 20-38-18.tlog').readAsBytesSync(),
        now: DateTime.utc(2027));
    expect(t.tunnelCommands[18], 2);
    final b = drawableBearings(t.bearings, 2);
    expect(b.length, 2);
    for (final x in b) {
      expect(x.bearingDeg, closeTo(134.75, 1e-3));
      expect(x.validSlices, 8);
      expect(x.confirmed, isTrue);
    }
    // Where the drone hovered for each rotation (the controller's own
    // bearing_result.log gives 35.17868188, -111.65568735 and
    // 35.17838393, -111.65144774).
    expect(b[0].position!.lat, closeTo(35.17868, 2e-5));
    expect(b[0].position!.lon, closeTo(-111.65569, 2e-5));
    expect(b[1].position!.lat, closeTo(35.17838, 2e-5));
    expect(b[1].position!.lon, closeTo(-111.65145, 2e-5));

    final e = BearingEstimate.of(2, b);
    expect(e.position, isNull);
    expect(e.result.warnings, contains(GeometryWarning.nearParallel));
  });

  test('a pulse rose for each rotation peaks toward 135 degrees', () {
    for (final name in ['Rotation-1.csv', 'Rotation-2.csv']) {
      final rose = PulseRose.of(_read(name).records)!;
      final snr = rose.sectorMaxSnr.whereType<double>().toList();
      final best = rose.sectorMaxSnr.indexOf(snr.reduce((a, b) => a > b ? a : b));
      expect(best * 45, 135, reason: name);
    }
  });

  // A second session, flown with the simulator's transmitter fixed at
  // 35.181741, -111.656720 (400 m north of the rig's home): one rotation at
  // home, one about 440 m east. The bearings cross at the transmitter.
  group('fixed transmitter', () {
    const dir = 'test/fixtures/sim_session_fixed_tx';
    final tx = GeoPoint(35.181741, -111.656720);
    List<TlogBearing> bearings() => drawableBearings(
        TlogReader.parse(
                File('$dir/2026-12-18 21-23-12.tlog').readAsBytesSync(),
                now: DateTime.utc(2027))
            .bearings,
        2);

    test('the two bearings point at the transmitter', () {
      final b = bearings();
      expect(b.length, 2);
      expect(b[0].bearingDeg, closeTo(0.25, 1e-3));
      expect(b[1].bearingDeg, closeTo(311.75, 1e-3));
      for (final p in [
        for (final f in ['Rotation-1.csv', 'Rotation-2.csv'])
          PulseLogReader.readBytes(File('$dir/$f').readAsBytesSync())
      ]) {
        expect(p.records.length, 8);
      }
    });

    test('the estimate lands on the transmitter, and the card says why '
        'there is no ellipse', () {
      final e = BearingEstimate.of(2, bearings());
      final p = e.position!;
      final d = LocalTangentProjection(tx).forward(GeoPoint(p.latitude, p.longitude));
      expect(d.east * d.east + d.north * d.north, lessThan(5.0 * 5.0));
      expect(e.intersections.length, 1);
      expect(e.hasEllipse, isFalse);
      final text = estimateCard(e, onClose: () {}).lines.join('\n');
      expect(text, contains('No ellipse'));
    });
  });
}
