// The Google Earth export: a KMZ written the way python/kmzwrite.py writes
// one (styles declared once and referenced by styleUrl, the marker icon
// inside the archive, the surface as a GroundOverlay raster, contour lines
// off by default, color-coded pulses, markers), followed by what the app
// adds: the flight path, the on-board bearings and the position estimate.
// test/analysis/kmz_python_test.dart compares the KML with the Python's.
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'contours.dart';
import 'png.dart';
import 'turbo.dart';

const nPointBins = 64;
const nLineBins = 16;

String _escape(Object text) => '$text'
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');

String _hex2(int v, {bool upper = true}) {
  final s = v.toRadixString(16).padLeft(2, '0');
  return upper ? s.toUpperCase() : s;
}

/// Python's round(): half to even.
int _pyRound(double x) {
  final f = x.floorToDouble();
  final d = x - f;
  if (d > 0.5) return f.toInt() + 1;
  if (d < 0.5) return f.toInt();
  return f.toInt().isEven ? f.toInt() : f.toInt() + 1;
}

/// KML colours are aabbggrr.
String _kmlColor(List<double> rgb, [int alpha = 255]) {
  int ch(double c) => _pyRound(255 * c.clamp(0.0, 1.0));
  return '${_hex2(alpha)}${_hex2(ch(rgb[2]))}${_hex2(ch(rgb[1]))}${_hex2(ch(rgb[0]))}';
}

/// matplotlib Colormap.__call__ on a value in 0..1: the LUT entry.
List<double> turbo(double x) {
  if (x.isNaN) return const [0, 0, 0];
  var i = (x * 256);
  if (i == 256) i = 255;
  final k = i < 0 ? 0 : (i >= 256 ? 255 : i.floor());
  return turboLut[k];
}

/// colormaps["turbo"].resampled(n)(k).
List<double> _resampled(int n, int k) => turbo(n == 1 ? 0 : k / (n - 1));

/// Python's "%.Ng".
String pyG(double v, int precision) {
  if (v.isNaN) return 'nan';
  if (v.isInfinite) return v > 0 ? 'inf' : '-inf';
  if (v == 0) return v.isNegative ? '-0' : '0';
  final e = v.toStringAsExponential(precision - 1);
  final m = RegExp(r'^(-?)(\d)(?:\.(\d+))?e([+-])(\d+)$').firstMatch(e)!;
  final exp = int.parse(m[5]!) * (m[4] == '-' ? -1 : 1);
  if (exp < -4 || exp >= precision) {
    var mant = m[3] == null ? m[2]! : '${m[2]}.${m[3]}';
    if (mant.contains('.')) mant = mant.replaceFirst(RegExp(r'\.?0+$'), '');
    final es = exp.abs().toString().padLeft(2, '0');
    return '${m[1]}${mant}e${exp < 0 ? '-' : '+'}$es';
  }
  var s = v.toStringAsFixed(math.max(0, precision - 1 - exp));
  if (s.contains('.')) s = s.replaceFirst(RegExp(r'\.?0+$'), '');
  return s;
}

/// Python's "%.Nf".
String _f(double v, int digits) => v.toStringAsFixed(digits);

/// The white disc with a soft edge that every point style tints.
Uint8List dotPng() {
  const m = 64;
  final rgba = Uint8List(m * m * 4);
  // numpy.linspace(-1, 1, 64): i * step - 1, the last exactly 1.
  double lin(int i) => i == m - 1 ? 1.0 : i * (2.0 / (m - 1)) + -1.0;
  for (var r = 0; r < m; r++) {
    final yy = lin(r);
    for (var c = 0; c < m; c++) {
      final xx = lin(c);
      final rad = math.sqrt(xx * xx + yy * yy);
      final a = ((0.90 - rad) * (m / 6.0)).clamp(0.0, 1.0);
      final o = (r * m + c) * 4;
      rgba[o] = rgba[o + 1] = rgba[o + 2] = 255;
      rgba[o + 3] = (a * 255).floor();
    }
  }
  return encodePngRgba(m, m, rgba);
}

/// The surface raster: turbo over the finite cells' range, clear where
/// NaN, north up. [z] is row-major with row 0 at the south edge.
Uint8List surfacePngTurbo(int nx, int ny, List<double> z) {
  var lo = double.infinity, hi = -double.infinity;
  for (final v in z) {
    if (v.isFinite) {
      lo = math.min(lo, v);
      hi = math.max(hi, v);
    }
  }
  if (hi <= lo) hi = lo + 1;
  final rgba = Uint8List(nx * ny * 4);
  for (var r = 0; r < ny; r++) {
    final row = ny - 1 - r;
    for (var c = 0; c < nx; c++) {
      final v = z[r * nx + c];
      final ok = v.isFinite;
      final norm = ok ? ((v - lo) / (hi - lo)).clamp(0.0, 1.0) : 0.0;
      final col = turbo(norm);
      final o = (row * nx + c) * 4;
      rgba[o] = (col[0] * 255).floor();
      rgba[o + 1] = (col[1] * 255).floor();
      rgba[o + 2] = (col[2] * 255).floor();
      rgba[o + 3] = ok ? 255 : 0;
    }
  }
  return encodePngRgba(nx, ny, rgba);
}

/// One straight line for the KMZ, such as an on-board bearing.
class KmlLine {
  const KmlLine(this.name, this.points, {this.description = ''});
  final String name;
  final List<(double lat, double lon)> points;
  final String description;
}

/// Everything a KMZ can hold. Every part is optional.
class KmzContent {
  KmzContent({
    required this.name,
    this.description = '',
    this.valueName = 'Value',
    this.gridLats,
    this.gridLons,
    this.gridValues,
    this.surfaceOpacity = 0.8,
    this.contourLevelCount = 10,
    this.pointLat = const [],
    this.pointLon = const [],
    this.pointAlt,
    this.pointValue,
    this.pointAltitudeMode = 'clampToGround',
    this.markerLat = const [],
    this.markerLon = const [],
    this.markerNames = const [],
    this.pointFolderName = 'Points',
    this.markerFolderName = 'Markers',
    this.track = const [],
    this.trackAlt,
    this.trackAltitudeMode = 'clampToGround',
    this.trackName = 'Flight path',
    this.bearings = const [],
    this.estimate,
    this.estimateName = 'Position estimate',
    this.slopeBearing,
    this.knownTag,
  });

  final String name, description, valueName;

  /// Latitude of each grid row and longitude of each column, and the
  /// values row-major (row 0 south). Null for no surface.
  final List<double>? gridLats, gridLons, gridValues;
  final double surfaceOpacity;
  final int contourLevelCount;
  final List<double> pointLat, pointLon;
  final List<double>? pointAlt, pointValue;
  final String pointAltitudeMode;
  final List<double> markerLat, markerLon;
  final List<String> markerNames;
  final String pointFolderName, markerFolderName;

  // The app's additions.
  final List<(double lat, double lon)> track;

  /// Altitude along [track] (metres) for [trackAltitudeMode]; null pins
  /// it to the ground.
  final List<double>? trackAlt;
  final String trackAltitudeMode;
  final String trackName;
  final List<KmlLine> bearings;
  final (double lat, double lon)? estimate;
  final String estimateName;

  /// The surface-slope bearing (experimental), when it is on the map.
  final KmlLine? slopeBearing;

  /// The known tag position (testing), when one is set.
  final (double lat, double lon)? knownTag;
}

/// The KML text and the files that go beside it in the archive.
(String, Map<String, Uint8List>) buildKml(KmzContent k) {
  final haveGrid = k.gridValues != null &&
      k.gridLats != null &&
      k.gridLons != null &&
      k.gridValues!.any((v) => v.isFinite);
  final nPts = k.pointLat.length;
  final pAlt = k.pointAlt ?? List<double>.filled(nPts, 0);
  final pVal = k.pointValue;

  final b = StringBuffer()
    ..write('<?xml version="1.0" encoding="UTF-8"?>\n')
    ..write('<kml xmlns="http://www.opengis.net/kml/2.2">\n<Document>\n')
    ..write('<name>${_escape(k.name)}</name>\n');
  if (k.description.isNotEmpty) {
    b.write('<description>${_escape(k.description)}</description>\n');
  }

  // ---- shared styles
  for (var i = 0; i < nPointBins; i++) {
    b.write('<Style id="p${i.toString().padLeft(2, '0')}"><IconStyle><color>'
        '${_kmlColor(_resampled(nPointBins, i))}</color><scale>0.5</scale>'
        '<Icon><href>files/dot.png</href></Icon></IconStyle>'
        '<LabelStyle><scale>0</scale></LabelStyle></Style>\n');
  }
  for (var i = 0; i < nLineBins; i++) {
    b.write('<Style id="l${i.toString().padLeft(2, '0')}"><LineStyle><color>'
        '${_kmlColor(_resampled(nLineBins, i))}</color><width>2</width>'
        '</LineStyle></Style>\n');
  }
  b.write('<Style id="marker"><IconStyle><color>FF000000</color>'
      '<scale>1.4</scale><Icon><href>files/dot.png</href></Icon>'
      '</IconStyle></Style>\n');
  // The app's styles, only when used.
  if (k.track.length >= 2) {
    b.write('<Style id="track"><LineStyle><color>FFF8BD38</color>'
        '<width>3</width></LineStyle></Style>\n');
  }
  if (k.bearings.isNotEmpty) {
    b.write('<Style id="bearing"><LineStyle><color>FF1673F9</color>'
        '<width>3</width></LineStyle></Style>\n');
  }
  if (k.knownTag != null) {
    b.write('<Style id="known"><IconStyle><color>FF271811</color>'
        '<scale>1.6</scale><Icon><href>files/dot.png</href></Icon>'
        '</IconStyle></Style>\n');
  }
  if (k.slopeBearing != null) {
    b.write('<Style id="slope"><LineStyle><color>FFA6B814</color>'
        '<width>3</width></LineStyle></Style>\n');
  }
  if (k.estimate != null) {
    b.write('<Style id="estimate"><IconStyle><color>FFED3A7C</color>'
        '<scale>1.4</scale><Icon><href>files/dot.png</href></Icon>'
        '</IconStyle></Style>\n');
  }

  final files = <String, Uint8List>{'files/dot.png': dotPng()};

  // ---- ground overlay
  if (haveGrid) {
    final lats = k.gridLats!, lons = k.gridLons!, z = k.gridValues!;
    final nx = lons.length, ny = lats.length;
    files['files/surface.png'] = surfacePngTurbo(nx, ny, z);
    final halfLat = ny > 1 ? (lats[1] - lats[0]).abs() / 2 : 0.0;
    final halfLon = nx > 1 ? (lons[1] - lons[0]).abs() / 2 : 0.0;
    final alpha = _hex2(_pyRound(255 * k.surfaceOpacity.clamp(0.0, 1.0)), upper: false);
    final latMax = lats.reduce(math.max), latMin = lats.reduce(math.min);
    final lonMax = lons.reduce(math.max), lonMin = lons.reduce(math.min);
    final vn = _escape(k.valueName);
    b.write('<Folder><name>$vn surface</name>\n<GroundOverlay><name>$vn</name>'
        '<color>${alpha}ffffff</color>\n'
        '<Icon><href>files/surface.png</href></Icon>\n'
        '<LatLonBox><north>${_f(latMax + halfLat, 10)}</north>'
        '<south>${_f(latMin - halfLat, 10)}</south>'
        '<east>${_f(lonMax + halfLon, 10)}</east>'
        '<west>${_f(lonMin - halfLon, 10)}</west></LatLonBox>\n'
        '</GroundOverlay></Folder>\n');
  }

  // ---- contour lines, off by default
  if (haveGrid && k.contourLevelCount > 0) {
    final z = k.gridValues!;
    var gLo = double.infinity, gHi = -double.infinity;
    for (final v in z) {
      if (v.isFinite) {
        gLo = math.min(gLo, v);
        gHi = math.max(gHi, v);
      }
    }
    if (gHi <= gLo) gHi = gLo + 1;
    final levels = contourLevels(z, k.contourLevelCount);
    final segs = StringBuffer();
    for (final (level, lines) in contourPolylines(k.gridLons!, k.gridLats!, z, levels)) {
      final ci = _pyRound((level - gLo) / (gHi - gLo) * (nLineBins - 1))
          .clamp(0, nLineBins - 1);
      for (final line in lines) {
        final coords = line.map((p) => '${_f(p.$1, 8)},${_f(p.$2, 8)},0').join(' ');
        segs.write('<Placemark><name>${pyG(level, 4)}</name>'
            '<styleUrl>#l${ci.toString().padLeft(2, '0')}</styleUrl>'
            '<LineString><tessellate>1</tessellate>'
            '<altitudeMode>clampToGround</altitudeMode>'
            '<coordinates>$coords</coordinates></LineString></Placemark>\n');
      }
    }
    if (segs.isNotEmpty) {
      b.write('<Folder><name>Contour lines</name><visibility>0</visibility>\n');
      b.write(segs);
      b.write('</Folder>\n');
    }
  }

  // ---- points
  if (nPts > 0) {
    final bins = List<int>.filled(nPts, nPointBins - 1);
    if (pVal != null) {
      final finite = pVal.where((v) => v.isFinite).toList();
      if (finite.isNotEmpty && finite.toSet().length > 1) {
        final lo = finite.reduce(math.min), hi = finite.reduce(math.max);
        for (var i = 0; i < nPts; i++) {
          final x = (pVal[i] - lo) / (hi - lo) * (nPointBins - 1);
          // numpy round is half to even, like Python's.
          final idx = x.isFinite ? _pyRound(x) : 0;
          bins[i] = idx.clamp(0, nPointBins - 1);
        }
      }
    }
    final label = _escape(k.valueName);
    final mode = _escape(k.pointAltitudeMode);
    b.write('<Folder><name>${_escape(k.pointFolderName)}</name>\n');
    for (var i = 0; i < nPts; i++) {
      final desc = pVal == null ? '' : '<description>$label = ${pyG(pVal[i], 4)}</description>';
      b.write('<Placemark><styleUrl>#p${bins[i].toString().padLeft(2, '0')}</styleUrl>$desc'
          '<Point><altitudeMode>$mode</altitudeMode>'
          '<coordinates>${_f(k.pointLon[i], 8)},${_f(k.pointLat[i], 8)},${_f(pAlt[i], 2)}'
          '</coordinates></Point></Placemark>\n');
    }
    b.write('</Folder>\n');
  }

  // ---- markers
  if (k.markerLat.isNotEmpty) {
    b.write('<Folder><name>${_escape(k.markerFolderName)}</name>\n');
    for (var i = 0; i < k.markerLat.length; i++) {
      b.write('<Placemark><name>${_escape(k.markerNames[i])}</name>'
          '<styleUrl>#marker</styleUrl>'
          '<Point><altitudeMode>clampToGround</altitudeMode>'
          '<coordinates>${_f(k.markerLon[i], 8)},${_f(k.markerLat[i], 8)},0'
          '</coordinates></Point></Placemark>\n');
    }
    b.write('</Folder>\n');
  }

  // ---- the app's additions
  if (k.track.length >= 2) {
    final alts = k.trackAlt;
    final coords = [
      for (var i = 0; i < k.track.length; i++)
        '${_f(k.track[i].$2, 8)},${_f(k.track[i].$1, 8)},'
            '${alts == null || !alts[i].isFinite ? '0' : _f(alts[i], 2)}',
    ].join(' ');
    final mode = alts == null ? 'clampToGround' : _escape(k.trackAltitudeMode);
    b.write('<Folder><name>${_escape(k.trackName)}</name>\n'
        '<Placemark><name>${_escape(k.trackName)}</name><styleUrl>#track</styleUrl>'
        '<LineString><tessellate>1</tessellate><altitudeMode>$mode</altitudeMode>'
        '<coordinates>$coords</coordinates></LineString></Placemark>\n</Folder>\n');
  }
  if (k.bearings.isNotEmpty) {
    b.write('<Folder><name>On-board bearings</name>\n');
    for (final l in k.bearings) {
      final coords = l.points.map((p) => '${_f(p.$2, 8)},${_f(p.$1, 8)},0').join(' ');
      b.write('<Placemark><name>${_escape(l.name)}</name>'
          '${l.description.isEmpty ? '' : '<description>${_escape(l.description)}</description>'}'
          '<styleUrl>#bearing</styleUrl><LineString><tessellate>1</tessellate>'
          '<altitudeMode>clampToGround</altitudeMode>'
          '<coordinates>$coords</coordinates></LineString></Placemark>\n');
    }
    b.write('</Folder>\n');
  }
  if (k.slopeBearing != null) {
    final l = k.slopeBearing!;
    final coords = l.points.map((p) => '${_f(p.$2, 8)},${_f(p.$1, 8)},0').join(' ');
    b.write('<Folder><name>${_escape(l.name)}</name>\n'
        '<Placemark><name>${_escape(l.name)}</name>'
        '${l.description.isEmpty ? '' : '<description>${_escape(l.description)}</description>'}'
        '<styleUrl>#slope</styleUrl><LineString><tessellate>1</tessellate>'
        '<altitudeMode>clampToGround</altitudeMode>'
        '<coordinates>$coords</coordinates></LineString></Placemark>\n</Folder>\n');
  }
  if (k.estimate != null) {
    final e = k.estimate!;
    b.write('<Folder><name>${_escape(k.estimateName)}</name>\n'
        '<Placemark><name>${_escape(k.estimateName)}</name><styleUrl>#estimate</styleUrl>'
        '<Point><altitudeMode>clampToGround</altitudeMode>'
        '<coordinates>${_f(e.$2, 8)},${_f(e.$1, 8)},0</coordinates></Point>'
        '</Placemark>\n</Folder>\n');
  }

  if (k.knownTag != null) {
    final t = k.knownTag!;
    b.write('<Folder><name>Known tag position (testing)</name>\n'
        '<Placemark><name>Known tag (testing)</name><styleUrl>#known</styleUrl>'
        '<Point><altitudeMode>clampToGround</altitudeMode>'
        '<coordinates>${_f(t.$2, 8)},${_f(t.$1, 8)},0</coordinates></Point>'
        '</Placemark>\n</Folder>\n');
  }

  b.write('</Document>\n</kml>\n');
  return (b.toString(), files);
}

/// The KMZ: doc.kml and its files, in a zip archive.
Uint8List buildKmz(KmzContent k) {
  final (kml, files) = buildKml(k);
  return zipStored({
    'doc.kml': Uint8List.fromList(utf8.encode(kml)),
    ...files,
  });
}

// ---------------------------------------------------------------------------
// A minimal zip writer: every entry stored (no compression), which any
// unzip, Google Earth included, reads.
// ---------------------------------------------------------------------------

final _crcTable = () {
  final t = Uint32List(256);
  for (var n = 0; n < 256; n++) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
    }
    t[n] = c;
  }
  return t;
}();

int crc32(List<int> bytes) {
  var c = 0xFFFFFFFF;
  for (final b in bytes) {
    c = _crcTable[(c ^ b) & 0xFF] ^ (c >> 8);
  }
  return c ^ 0xFFFFFFFF;
}

Uint8List zipStored(Map<String, Uint8List> entries) {
  final out = BytesBuilder(copy: false);
  final central = BytesBuilder(copy: false);
  void u16(BytesBuilder b, int v) => b.add([v & 0xFF, (v >> 8) & 0xFF]);
  void u32(BytesBuilder b, int v) =>
      b.add([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF]);
  var offset = 0;
  for (final e in entries.entries) {
    final name = utf8.encode(e.key);
    final data = e.value;
    final crc = crc32(data);
    final local = BytesBuilder(copy: false);
    u32(local, 0x04034b50);
    u16(local, 20); // version needed
    u16(local, 0x0800); // UTF-8 names
    u16(local, 0); // stored
    u16(local, 0); // time
    u16(local, 0x21); // date: 1980-01-01
    u32(local, crc);
    u32(local, data.length);
    u32(local, data.length);
    u16(local, name.length);
    u16(local, 0);
    local.add(name);
    final header = local.toBytes();
    out.add(header);
    out.add(data);

    u32(central, 0x02014b50);
    u16(central, 20); // made by
    u16(central, 20);
    u16(central, 0x0800);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0x21);
    u32(central, crc);
    u32(central, data.length);
    u32(central, data.length);
    u16(central, name.length);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0);
    u32(central, 0);
    u32(central, offset);
    central.add(name);
    offset += header.length + data.length;
  }
  final cd = central.toBytes();
  out.add(cd);
  final end = BytesBuilder();
  u32(end, 0x06054b50);
  u16(end, 0);
  u16(end, 0);
  u16(end, entries.length);
  u16(end, entries.length);
  u32(end, cd.length);
  u32(end, offset);
  u16(end, 0);
  out.add(end.toBytes());
  return out.toBytes();
}
