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

  /// A latitude in decimal degrees, -90 to 90; null if it is not one.
  static double? latitude(String text) {
    final v = double.tryParse(text.trim());
    return v == null || !v.isFinite || v.abs() > 90 ? null : v;
  }

  /// A longitude in decimal degrees, -180 to 180; null if it is not one.
  static double? longitude(String text) {
    final v = double.tryParse(text.trim());
    return v == null || !v.isFinite || v.abs() > 180 ? null : v;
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
        {LatLng? strongest,
        LatLng? estimate,
        required VoidCallback onClose,
        required VoidCallback onEdit,
        required VoidCallback onDelete}) =>
    InfoCard(
      key: const ValueKey('known-tag-card'),
      title: 'Known tag position · tag $tag',
      lines: [
        '${p.latitude.toStringAsFixed(6)}, ${p.longitude.toStringAsFixed(6)}',
        if (strongest != null) 'From the strongest signal: ${offsetTo(strongest, p)}',
        if (estimate != null) 'From the position estimate: ${offsetTo(estimate, p)}',
      ],
      copyText: '${p.latitude.toStringAsFixed(6)}, ${p.longitude.toStringAsFixed(6)}',
      onClose: onClose,
      actions: [
        TextButton(
          key: const ValueKey('known-tag-delete'),
          onPressed: onDelete,
          child: const Text('Delete'),
        ),
        TextButton(
          key: const ValueKey('known-tag-edit'),
          onPressed: onEdit,
          child: const Text('Edit'),
        ),
      ],
    );

/// Asks for a known tag position, starting from [initial]: Latitude and
/// Longitude fields in decimal degrees, Save only while both are valid.
/// Pasting "lat, lon" into either field fills both. Returns the position on
/// Save, null on Cancel (Michael, 2026-12-20: saving must be deliberate,
/// and typed in when it is known better than a click).
Future<LatLng?> showKnownTagDialog(BuildContext context, LatLng initial, int tag,
    {String title = 'Save as known tag position'}) {
  final lat = TextEditingController(text: initial.latitude.toStringAsFixed(6));
  final lon = TextEditingController(text: initial.longitude.toStringAsFixed(6));
  return showDialog<LatLng>(
    context: context,
    builder: (context) => StatefulBuilder(builder: (context, setDialog) {
      void pasted(String v) {
        final both = KnownTag.parse(v);
        if (both != null) {
          lat.text = both.latitude.toString();
          lon.text = both.longitude.toString();
        }
        setDialog(() {});
      }

      final la = KnownTag.latitude(lat.text), lo = KnownTag.longitude(lon.text);
      const kb = TextInputType.numberWithOptions(signed: true, decimal: true);
      return AlertDialog(
        key: const ValueKey('known-tag-dialog'),
        title: Text('$title · tag $tag'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const ValueKey('known-tag-lat'),
              controller: lat,
              keyboardType: kb,
              decoration: InputDecoration(
                labelText: 'Latitude',
                helperText: 'Decimal degrees, -90 to 90',
                errorText: la == null ? 'Not a latitude' : null,
              ),
              onChanged: pasted,
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('known-tag-lon'),
              controller: lon,
              keyboardType: kb,
              decoration: InputDecoration(
                labelText: 'Longitude',
                helperText: 'Decimal degrees, -180 to 180',
                errorText: lo == null ? 'Not a longitude' : null,
              ),
              onChanged: pasted,
            ),
          ],
        ),
        actions: [
          TextButton(
            key: const ValueKey('known-tag-cancel'),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('known-tag-save'),
            onPressed: la == null || lo == null
                ? null
                : () => Navigator.of(context).pop(LatLng(la, lo)),
            child: const Text('Save'),
          ),
        ],
      );
    }),
  );
}

/// Asks once before deleting the known tag position.
Future<bool> confirmDeleteKnownTag(BuildContext context, int tag) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('known-tag-delete-dialog'),
        title: Text('Delete the known tag position for tag $tag?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('known-tag-delete-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    ) ??
    false;
