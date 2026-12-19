// The Google Earth export against python/kmzwrite.py, on the made-up logs
// in test/fixtures/surface (tool/export_kmz_fixtures.py wrote what the
// Python produced). Every KML line but the contour lines must be the same
// text; the contour lines must cross the grid at the same points (to the
// 8 decimals written, 1e-8 degrees, ~1 mm) at every level; the pictures'
// pixels must match to within 1 of 255 in each channel (colour where
// opaque, alpha everywhere).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:uavrt_field_review/features/analysis/kmz.dart';
import 'package:uavrt_field_review/features/analysis/kmz_export.dart';
import 'package:uavrt_field_review/features/analysis/surface.dart';
import 'package:uavrt_field_review/features/logs/pulse_log_reader.dart';

bool _isContour(String line) =>
    line.startsWith('<Placemark><name>') && line.contains('<styleUrl>#l');

/// level name -> every vertex of that level's lines.
Map<String, Set<(double, double)>> _contourVertices(String kml) {
  final out = <String, Set<(double, double)>>{};
  for (final line in kml.split('\n').where(_isContour)) {
    final name = RegExp(r'<name>([^<]*)</name>').firstMatch(line)![1]!;
    final coords = RegExp(r'<coordinates>([^<]*)</coordinates>').firstMatch(line)![1]!;
    final set = out.putIfAbsent(name, () => {});
    for (final p in coords.split(' ')) {
      final f = p.split(',');
      set.add((double.parse(f[0]), double.parse(f[1])));
    }
  }
  return out;
}

Future<Uint8List> _rgba(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  final img = (await codec.getNextFrame()).image;
  return (await img.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!
      .buffer
      .asUint8List();
}

void _samePixels(Uint8List got, Map<String, Object?> want, String what) {
  final w = base64.decode(want['rgba']! as String);
  expect(got.length, w.length, reason: what);
  // Flutter decodes through premultiplied alpha, so colour is compared
  // only where a pixel is opaque; alpha everywhere.
  var worst = 0;
  for (var i = 0; i < w.length; i += 4) {
    final channels = w[i + 3] == 255 ? [0, 1, 2, 3] : [3];
    for (final c in channels) {
      final d = (got[i + c] - w[i + c]).abs();
      if (d > worst) worst = d;
    }
  }
  expect(worst, lessThanOrEqualTo(1), reason: '$what: largest channel difference $worst');
}

void main() {
  final dir = Directory('test/fixtures/kmz');
  final cases = dir
      .listSync()
      .map((f) => f.path)
      .where((p) => p.endsWith('.expected.json'))
      .toList()
    ..sort();

  test('there are cases', () => expect(cases.length, 4));

  for (final path in cases) {
    final name = path.split('/').last.replaceAll('.expected.json', '');
    test('matches kmzwrite.py on $name', () async {
      final e = jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
      final log = e['log']! as String;
      final read = PulseLogReader.readBytes(
          File('test/fixtures/surface/$log').readAsBytesSync());
      final tag = e['tag']! as int;
      final map = buildSignalMap(read.pythonRecords, PulseSelection(tagId: tag.toDouble()));
      final content = signalMapKmzContent(
        name: log.replaceAll('.csv', ''),
        tag: tag,
        records: read.pythonRecords,
        map: map,
        floorDb: (e['floor_db'] as num?)?.toDouble(),
        takeoffElevation: (e['takeoff_m'] as num?)?.toDouble(),
      );
      final (kml, files) = buildKml(content);
      final want = e['kml']! as String;

      final gotLines = kml.split('\n').where((l) => !_isContour(l)).toList();
      final wantLines = want.split('\n').where((l) => !_isContour(l)).toList();
      expect(gotLines.length, wantLines.length);
      for (var i = 0; i < wantLines.length; i++) {
        expect(gotLines[i], wantLines[i], reason: 'KML line $i');
      }

      final gc = _contourVertices(kml), wc = _contourVertices(want);
      expect(gc.keys.toSet(), wc.keys.toSet(), reason: 'contour levels');
      for (final level in wc.keys) {
        final g = gc[level]!, w = wc[level]!;
        expect(g.length, w.length, reason: 'level $level vertex count');
        for (final p in w) {
          final near = g.any((q) =>
              (q.$1 - p.$1).abs() <= 1.01e-8 && (q.$2 - p.$2).abs() <= 1.01e-8);
          expect(near, isTrue, reason: 'level $level: no vertex near $p');
        }
      }

      expect([...files.keys, 'doc.kml']..sort(), e['names']);
      _samePixels(await _rgba(files['files/surface.png']!),
          e['surface']! as Map<String, Object?>, 'surface');
      _samePixels(await _rgba(files['files/dot.png']!),
          e['dot']! as Map<String, Object?>, 'dot');
    });
  }

  test('the archive unzips and its KML parses (python3)', () async {
    final read = PulseLogReader.readBytes(
        File('test/fixtures/surface/one_lobe.csv').readAsBytesSync());
    final map = buildSignalMap(read.pythonRecords, const PulseSelection(tagId: 42));
    final kmz = buildKmz(signalMapKmzContent(
      name: 'one_lobe',
      tag: 42,
      records: read.pythonRecords,
      map: map,
      floorDb: 10,
      track: [for (final r in read.records) (r.lat, r.lon)],
      bearings: [
        KmlLine('Bearing 1', [(35.18, -111.653), (35.19, -111.643)]),
      ],
      estimate: (35.1799, -111.6512),
      slopeBearing: true,
    ));
    final tmp = Directory.systemTemp.createTempSync('uavrt_kmz_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final f = File('${tmp.path}/t.kmz')..writeAsBytesSync(kmz);
    final r = await Process.run('python3', [
      '-c',
      'import sys,zipfile,xml.etree.ElementTree as E\n'
          'z=zipfile.ZipFile(sys.argv[1]);assert z.testzip() is None\n'
          'k=E.fromstring(z.read("doc.kml"))\n'
          'n="{http://www.opengis.net/kml/2.2}"\n'
          'print(len(k.findall(".//"+n+"Placemark")), sorted(z.namelist()))',
      f.path,
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    expect(r.stdout as String, contains("'doc.kml', 'files/dot.png', 'files/surface.png'"));
    expect(String.fromCharCodes(kmz), contains('Surface-slope bearing (experimental)'));
  });
}
