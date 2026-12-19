// The known tag position (testing): parsing, storage per flight and tag,
// and the distance and direction it reports.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:uavrt_field_review/features/logs/flight_folder.dart';
import 'package:uavrt_field_review/features/logs/known_tag.dart';

void main() {
  test('parses lat, lon in decimal degrees, and nothing else', () {
    expect(KnownTag.parse('35.181741, -111.656720'), const LatLng(35.181741, -111.656720));
    expect(KnownTag.parse(' 35.1 -111.6 '), const LatLng(35.1, -111.6));
    expect(KnownTag.parse('35.1'), isNull);
    expect(KnownTag.parse('95, 10'), isNull);
    expect(KnownTag.parse('north, east'), isNull);
  });

  test('kept per flight folder and tag', () {
    final d = Directory.systemTemp.createTempSync('uavrt_known_');
    addTearDown(() => d.deleteSync(recursive: true));
    final f = FlightFolder(d);
    expect(KnownTag.load(f, 2), isNull);
    KnownTag.save(f, 2, const LatLng(35.18, -111.65));
    KnownTag.save(f, 7, const LatLng(35.17, -111.64));
    expect(KnownTag.load(f, 2), const LatLng(35.18, -111.65));
    expect(KnownTag.load(FlightFolder(d), 7), const LatLng(35.17, -111.64));
    KnownTag.save(f, 2, null);
    expect(KnownTag.load(f, 2), isNull);
    expect(KnownTag.load(f, 7), isNotNull);
  });

  test('says how far and which way the tag is', () {
    const from = LatLng(35.178148, -111.656720);
    // 400 m north (the simulator's fixed transmitter).
    expect(offsetTo(from, const LatLng(35.181741, -111.656720)), '400 m N (0°)');
    expect(offsetTo(from, const LatLng(35.178148, -111.652324)), startsWith('400 m E (90°)'));
  });
}
