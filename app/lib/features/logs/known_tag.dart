// The known tag position, for testing: where a tag really was, when it is
// known (a test transmitter, a tag found on the ground). Stored per flight
// folder and tag in the folder's own known_tag.json, drawn as its own
// marker, and compared with the strongest signal and the position estimate.
// It is never real animal data in the repository: the app keeps it with the
// copied logs on the device.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../localization/coordinate_projection.dart';
import 'bearing_layers.dart' show InfoCard;
import 'flight_folder.dart';

class KnownTag {
  static File _file(FlightFolder f) => File('${f.directory.path}/known_tag.json');

  static Map<String, Object?> _all(FlightFolder f) {
    try {
      return (jsonDecode(_file(f).readAsStringSync()) as Map).cast<String, Object?>();
    } catch (_) {
      return {};
    }
  }

  static LatLng? load(FlightFolder f, int tag) {
    final v = _all(f)['$tag'];
    if (v is! List || v.length != 2) return null;
    return LatLng((v[0] as num).toDouble(), (v[1] as num).toDouble());
  }

  static void save(FlightFolder f, int tag, LatLng? p) {
    final all = _all(f);
    if (p == null) {
      all.remove('$tag');
    } else {
      all['$tag'] = [p.latitude, p.longitude];
    }
    _file(f).writeAsStringSync(jsonEncode(all));
  }

  /// "lat, lon" (or separated by spaces) in decimal degrees; null if it
  /// is not that.
  static LatLng? parse(String text) {
    final parts = text.trim().split(RegExp(r'[\s,;]+'));
    if (parts.length != 2) return null;
    final lat = double.tryParse(parts[0]), lon = double.tryParse(parts[1]);
    if (lat == null || lon == null || lat.abs() > 90 || lon.abs() > 180) return null;
    return LatLng(lat, lon);
  }
}

const knownTagColor = Color(0xFF111827);

const _compass = [
  'N', 'NNE', 'NE', 'ENE', 'E', 'ESE', 'SE', 'SSE',
  'S', 'SSW', 'SW', 'WSW', 'W', 'WNW', 'NW', 'NNW',
];

/// How far and which way the known tag is from [from]: "124 m ESE (112°)".
String offsetTo(LatLng from, LatLng tag) {
  final p = LocalTangentProjection(GeoPoint(from.latitude, from.longitude))
      .forward(GeoPoint(tag.latitude, tag.longitude));
  final d = math.sqrt(p.east * p.east + p.north * p.north);
  final b = (math.atan2(p.east, p.north) * 180 / math.pi + 360) % 360;
  return '${d.round()} m ${_compass[(b / 22.5).round() % 16]} (${b.round()}°)';
}

List<Widget> knownTagLayers(LatLng p, {required VoidCallback onTap}) => [
      MarkerLayer(
        key: const ValueKey('known-tag'),
        markers: [
          Marker(
            point: p,
            width: 30,
            height: 30,
            child: GestureDetector(
              onTap: onTap,
              child: Transform.rotate(
                angle: math.pi / 4,
                child: Container(
                  margin: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: knownTagColor,
                    border: Border.all(color: Colors.white, width: 2.5),
                    boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 4)],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ];

InfoCard knownTagCard(LatLng p, int tag,
        {LatLng? strongest, LatLng? estimate, required VoidCallback onClose}) =>
    InfoCard(
      key: const ValueKey('known-tag-card'),
      title: 'Known tag position (testing) · tag $tag',
      lines: [
        '${p.latitude.toStringAsFixed(6)}, ${p.longitude.toStringAsFixed(6)}',
        if (strongest != null) 'From the strongest signal: ${offsetTo(strongest, p)}',
        if (estimate != null) 'From the position estimate: ${offsetTo(estimate, p)}',
        if (strongest == null && estimate == null)
          'Show the signal map or estimate a position to compare.',
      ],
      note: 'For testing: where the tag really was, entered by hand.',
      copyText: '${p.latitude.toStringAsFixed(6)}, ${p.longitude.toStringAsFixed(6)}',
      onClose: onClose,
    );
