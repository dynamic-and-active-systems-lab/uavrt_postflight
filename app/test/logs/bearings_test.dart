// The drone's on-board bearings from a session .tlog, the position estimate
// from them, and the pulse roses. Every .tlog here is built in the test, with
// made-up positions near NAU, Flagstaff; a BEARING_RESULT is laid out as
// BearingResult_t in TunnelProtocol.h (protocol version 11).
import 'dart:convert';
import 'dart:math' as math;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uavrt_field_review/features/logs/bearing_layers.dart';
import 'package:uavrt_field_review/features/logs/log_sources.dart';
import 'package:uavrt_field_review/features/logs/pulse_log_reader.dart';
import 'package:uavrt_field_review/features/logs/tlog_reader.dart';
import 'package:uavrt_field_review/localization/coordinate_projection.dart';
import 'package:uavrt_field_review/main.dart';

import 'flights_test.dart' show FakeSources;
import 'telemetry_test.dart' show positionPacket, record, heartbeat;

final t0 = DateTime.utc(2026, 12, 18, 17, 0, 0);

/// A TUNNEL message (385) in MAVLink 2 carrying a BEARING_RESULT.
List<int> bearingPacket({
  required int tag,
  required double bearing,
  double r2 = 0.8,
  int slices = 6,
  double bestSnr = 25,
  bool confirmed = true,
  int collection = 1,
  bool badCrc = false,
}) {
  final result = ByteData(36)
    ..setUint32(0, 18, Endian.little) // header.command
    ..setUint32(4, 0, Endian.little) // header.request_id
    ..setUint32(8, collection, Endian.little)
    ..setUint32(12, tag, Endian.little)
    ..setFloat32(16, bearing, Endian.little)
    ..setFloat32(20, r2, Endian.little)
    ..setUint32(24, slices, Endian.little)
    ..setFloat32(28, bestSnr, Endian.little)
    ..setUint32(32, confirmed ? 1 : 0, Endian.little);
  final payload = Uint8List(133)
    ..[4] = 36 // payload_length
    ..setRange(5, 41, result.buffer.asUint8List());
  var body = payload.toList();
  while (body.isNotEmpty && body.last == 0) {
    body.removeLast();
  }
  final head = [0xFD, body.length, 0, 0, 3, 1, 191, 0x81, 0x01, 0x00];
  var crc = TlogReader.checksum([...head.sublist(1), ...body], 147);
  if (badCrc) crc ^= 0x1234;
  return [...head, ...body, crc & 0xFF, crc >> 8];
}

/// Three rotation sites around a made-up tag near NAU, each sending its
/// bearing to the tag after hovering there.
final tag = GeoPoint(35.1830, -111.6500);
final sites = [
  GeoPoint(35.1790, -111.6560),
  GeoPoint(35.1800, -111.6440),
  GeoPoint(35.1870, -111.6520),
];

/// Meters between two points, in the local tangent plane.
double distanceMeters(GeoPoint a, GeoPoint b) {
  final p = LocalTangentProjection(a).forward(b);
  return math.sqrt(p.east * p.east + p.north * p.north);
}

/// The compass bearing from [from] to [to], in the local tangent plane.
double bearingTo(GeoPoint from, GeoPoint to) {
  final p = LocalTangentProjection(from).forward(to);
  final deg = 90 - math.atan2(p.north, p.east) * 180 / math.pi;
  return (deg % 360 + 360) % 360;
}

Uint8List makeSessionTlog({bool corruptOne = false}) {
  final out = <int>[];
  for (var i = 0; i < sites.length; i++) {
    final at = t0.add(Duration(minutes: i * 5));
    for (var s = 0; s < 10; s++) {
      out.addAll(record(at.add(Duration(seconds: s)),
          positionPacket(lat: sites[i].latitude, lon: sites[i].longitude)));
      out.addAll(record(at.add(Duration(seconds: s)), heartbeat()));
    }
    out.addAll(record(
        at.add(const Duration(seconds: 9)),
        bearingPacket(
          tag: 7,
          bearing: bearingTo(sites[i], tag),
          badCrc: corruptOne && i == 1,
        )));
  }
  // A heard-but-no-bearing result, and another tag's bearing.
  out.addAll(record(t0.add(const Duration(minutes: 1)),
      bearingPacket(tag: 7, bearing: double.nan, confirmed: false)));
  out.addAll(record(t0.add(const Duration(minutes: 2)),
      bearingPacket(tag: 9, bearing: 10)));
  return Uint8List.fromList(out);
}

void main() {
  group('on-board bearings from the telemetry log', () {
    test('every BEARING_RESULT is read, with the drone position then', () {
      final t = TlogReader.parse(makeSessionTlog(), now: DateTime.utc(2027));
      expect(t.tunnelCommands[18], 5);
      expect(t.bearings.length, 5);
      final first = t.bearings.first;
      expect(first.tagId, 7);
      expect(first.bearingDeg, closeTo(bearingTo(sites[0], tag), 1e-4));
      expect(first.rSquared, closeTo(0.8, 1e-6));
      expect(first.validSlices, 6);
      expect(first.bestSnr, closeTo(25, 1e-6));
      expect(first.confirmed, isTrue);
      expect(first.collectionId, 1);
      expect(first.position!.lat, closeTo(sites[0].latitude, 1e-7));
      final drawable = drawableBearings(t.bearings, 7);
      expect(drawable.length, 3); // no-bearing result and tag 9 left out
    });

    test('a damaged bearing message is skipped', () {
      final t = TlogReader.parse(makeSessionTlog(corruptOne: true),
          now: DateTime.utc(2027));
      expect(drawableBearings(t.bearings, 7).length, 2);
      expect(t.damaged, 1);
    });
  });

  group('position estimate (TriTrack\'s Lenth estimate)', () {
    test('three bearings at a made-up tag find it', () {
      final t = TlogReader.parse(makeSessionTlog(), now: DateTime.utc(2027));
      final e = BearingEstimate.of(7, drawableBearings(t.bearings, 7));
      expect(e.position, isNotNull);
      final miss = distanceMeters(
          GeoPoint(e.position!.latitude, e.position!.longitude), tag);
      expect(miss, lessThan(1.0));
      expect(e.intersections.length, 3);
      // With three exact bearings the crossings meet at the tag.
      for (final p in e.intersections) {
        expect(distanceMeters(GeoPoint(p.latitude, p.longitude), tag),
            lessThan(1.0));
      }
    });
  });

  test('parallel bearings are refused, and the card says why in words', () {
    // Two rotations about 390 m apart that both report 134.75 degrees, as a
    // simulator does when it re-places its transmitter at each start.
    TlogBearing at(double lat, double lon, int minute) => TlogBearing(
          utc: t0.add(Duration(minutes: minute)),
          collectionId: minute,
          tagId: 2,
          bearingDeg: 134.75,
          rSquared: 0.99,
          validSlices: 8,
          bestSnr: 46,
          confirmed: true,
          position: TlogPoint(
              utc: t0.add(Duration(minutes: minute)),
              lat: lat,
              lon: lon,
              relAltM: 100),
        );
    final e = BearingEstimate.of(
        2, [at(35.1787, -111.6557, 0), at(35.1784, -111.6514, 9)]);
    expect(e.position, isNull);
    final card = estimateCard(e, onClose: () {});
    final text = card.lines.join('\n');
    expect(text, isNot(contains('nearParallel')));
    expect(text, isNot(contains('refused')));
    expect(text, contains('nearly parallel'));
  });

  test('a pulse rose puts the strongest petal toward the made-up tag', () {
    final read = PulseLogReader.readBytes(File(
            'test/fixtures/pulse_logs/python_pulse_20_rotation.csv')
        .readAsBytesSync());
    final rose = PulseRose.of(read.records)!;
    final best = rose.sectorMaxSnr
        .indexOf(rose.sectorMaxSnr.whereType<double>().reduce((a, b) => a > b ? a : b));
    expect(best * 45, 135); // the fixture's signal peaks at 135 degrees
    expect(rose.petals().length, 8);
  });

  testWidgets('bearings on the map: tap one, then estimate the position',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final tmp = Directory.systemTemp.createTempSync('uavrt_bearings_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final d = Directory('${tmp.path}/TagTracker-Session-2026-12-18-10-00-00-000')
      ..createSync();
    File('test/fixtures/pulse_logs/python_pulse_20_rotation.csv')
        .copySync('${d.path}/Pulse-2026-12-18-10-00-00-000.csv');
    File('test/fixtures/pulse_logs/python_pulse_20_rotation.csv')
        .copySync('${d.path}/Rotation-1.csv');
    File('${d.path}/2026-12-18 09-59-00.tlog')
        .writeAsBytesSync(makeSessionTlog());
    File('${d.path}/Pulse-2026-12-18-10-00-00-000.json').writeAsStringSync(
        jsonEncode({
      'sidecar_version': 1,
      'start_utc': '2026-12-18T17:00:00.000Z',
      // The log covers only the first hover (as a rotation's log does),
      // so its flight path is one spot; the bearings span the session.
      'stop_utc': '2026-12-18T17:00:10.000Z',
      'vehicle_id': 1,
      'telemetry_file': '2026-12-18 09-59-00.tlog',
    }));
    final before = LogSources.instance;
    LogSources.instance = FakeSources(d);
    addTearDown(() => LogSources.instance = before);
    Future<void> settle() => tester.runAsync(() async {
          for (var i = 0; i < 25; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
            await tester.pump();
          }
        });

    await tester.pumpWidget(const FieldReviewApp());
    await tester.pump();
    await tester.tap(find.byTooltip('Flights'));
    await settle();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('flights-open-folder')));
    await settle();
    await tester.tap(find.text('Pulse-2026-12-18-10-00-00-000.csv'));
    await tester.pumpAndSettle();
    await settle();
    expect(find.byKey(const ValueKey('bearing-rays')), findsOneWidget);
    expect(find.byKey(const ValueKey('bearing-wedges')), findsOneWidget);
    expect(find.byKey(const ValueKey('pulse-roses')), findsOneWidget);
    // The map opens wide enough to show every bearing's origin, not only
    // the pulses (which all sit at one hover).
    final camera = MapCamera.of(
        tester.element(find.byKey(const ValueKey('bearing-rays'))));
    for (final s in sites) {
      expect(camera.visibleBounds.contains(LatLng(s.latitude, s.longitude)),
          isTrue,
          reason: 'site $s is off the map');
    }

    // The Layers sheet: wedges off, then estimate.
    await tester.tap(find.byTooltip('Layers'));
    await tester.pumpAndSettle();
    expect(find.text('3 on-board bearings for tag 7.'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('layer-wedges')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('layer-wedges')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('estimate-position')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('estimate-position')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bearing-wedges')), findsNothing);
    expect(find.byKey(const ValueKey('estimate-card')), findsOneWidget);
    expect(find.byKey(const ValueKey('estimate-point')), findsOneWidget);
    expect(find.byKey(const ValueKey('bearing-intersections')), findsOneWidget);
    expect(find.textContaining('3 on-board bearings · 3 intersections'),
        findsOneWidget);

    // Tap a bearing's origin: its card.
    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    final dot = find.descendant(
        of: find.byKey(const ValueKey('bearing-origins')),
        matching: find.byType(GestureDetector));
    await tester.tap(dot.first, warnIfMissed: false);
    await tester.pump();
    expect(find.byKey(const ValueKey('bearing-card')), findsOneWidget);
    expect(find.textContaining('On-board bearing · tag 7'), findsOneWidget);
  });
}
