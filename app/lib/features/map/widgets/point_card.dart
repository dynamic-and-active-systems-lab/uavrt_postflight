// Adapted from TriTrack (github not public)
// lib/features/map/screens/map_screen.dart at commit 90967b6 on 2026-12-18:
// the long-pressed "Map point" card of _SelectionInfoPanel (its Material
// container, _header, _shareMenuButton, _copyCoordinates, _shareViaSheet,
// _openInMaps and _freePoint), cut loose from TriTrack's selections,
// projects and navigation. Changes: one card for a map point only; a Copy
// button in place of TriTrack's "Navigate here" (Michael, 2026-12-18: "a
// copy button so I can copy them"); Copy puts plain signed decimal degrees on
// the clipboard ("35.179000, -111.654000"), which every maps app and message
// reads, where TriTrack copies the project's display format; TriTrack's
// runGuardedWrite became a try/catch; "Copy for TriTrack" is left out.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/format/coordinate_formatter.dart';
import '../../../data/sharing/gpx_writer.dart';
import '../../../data/sharing/map_handoff.dart';

enum _ShareAction { copyCoordinates, share, openInMaps }

/// The card for a long-pressed map point: its coordinates, a Copy button,
/// and TriTrack's share menu (Copy coordinates, Share…, Open in Maps).
class PointCard extends StatelessWidget {
  const PointCard({
    super.key,
    required this.point,
    required this.onClose,
    this.coordinateFormat = CoordinateFormat.dd,
    this.onSetKnownTag,
  });

  final LatLng point;
  final VoidCallback onClose;

  /// With a flight open: asks whether to save this point as the flight's
  /// known tag position (it saves nothing itself). Null hides the button.
  final VoidCallback? onSetKnownTag;
  final CoordinateFormat coordinateFormat;

  /// What Copy puts on the clipboard: signed decimal degrees, latitude
  /// first, six places (about 10 cm), which pastes into a maps app, a GPS
  /// unit's entry or a text message without editing.
  static String clipboardText(LatLng p) =>
      '${p.latitude.toStringAsFixed(6)}, ${p.longitude.toStringAsFixed(6)}';

  @override
  Widget build(BuildContext context) {
    return Material(
      key: const ValueKey('point-card'),
      elevation: 6,
      borderRadius: BorderRadius.circular(12),
      color: Theme.of(context).colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 8, 8),
        child: OutlinedButtonTheme(
          data: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _header(context, 'Map point'),
              Padding(
                padding: const EdgeInsets.only(left: 4, right: 8, bottom: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText(
                      CoordinateFormatter.format(
                          point.latitude, point.longitude, coordinateFormat),
                      key: const ValueKey('point-card-coordinates'),
                      style: const TextStyle(fontSize: 13),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        if (onSetKnownTag != null)
                          TextButton(
                            key: const ValueKey('point-card-known-tag'),
                            onPressed: onSetKnownTag,
                            child: const Text('Save as known tag position…'),
                          ),
                        OutlinedButton.icon(
                          key: const ValueKey('point-card-copy'),
                          icon: const Icon(Icons.copy, size: 16),
                          label: const Text('Copy'),
                          onPressed: () => _copyCoordinates(context),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context, String title) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
          ),
        ),
        _shareMenuButton(context),
        const SizedBox(width: 4),
        IconButton(
          icon: const Icon(Icons.close, size: 20),
          tooltip: 'Close',
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            minimumSize: const Size(32, 32),
            padding: EdgeInsets.zero,
          ),
          onPressed: onClose,
        ),
      ],
    );
  }

  Widget _shareMenuButton(BuildContext context) {
    return SizedBox(
      width: 32,
      height: 32,
      child: PopupMenuButton<_ShareAction>(
        icon: const Icon(Icons.share_outlined, size: 20),
        tooltip: 'Share',
        padding: EdgeInsets.zero,
        itemBuilder: (context) => const [
          PopupMenuItem(
            value: _ShareAction.copyCoordinates,
            child: Text('Copy coordinates'),
          ),
          PopupMenuItem(value: _ShareAction.share, child: Text('Share…')),
          PopupMenuItem(
            value: _ShareAction.openInMaps,
            child: Text('Open in Maps'),
          ),
        ],
        onSelected: (action) {
          switch (action) {
            case _ShareAction.copyCoordinates:
              _copyCoordinates(context);
            case _ShareAction.share:
              _shareViaSheet(context);
            case _ShareAction.openInMaps:
              _openInMaps(context);
          }
        },
      ),
    );
  }

  Future<void> _copyCoordinates(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await Clipboard.setData(ClipboardData(text: clipboardText(point)));
    } catch (_) {
      messenger?.showSnackBar(const SnackBar(
          content: Text('Could not copy these coordinates. Try again.')));
      return;
    }
    messenger?.showSnackBar(SnackBar(
        content: Text('Copied ${clipboardText(point)}. Paste it into any app.')));
  }

  /// The platform share sheet: the coordinate text and a GPX waypoint file.
  Future<void> _shareViaSheet(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final box = context.findRenderObject() as RenderBox?;
    final origin =
        box != null ? (box.localToGlobal(Offset.zero) & box.size) : null;
    final text = [
      'Map point',
      CoordinateFormatter.format(point.latitude, point.longitude, coordinateFormat),
      clipboardText(point),
    ].join('\n');
    try {
      final gpx = GpxWaypointWriter.build(
        latitude: point.latitude,
        longitude: point.longitude,
        name: 'Map point',
      );
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/map_point.gpx');
      await file.writeAsString(gpx);
      await SharePlus.instance.share(ShareParams(
        text: text,
        files: [XFile(file.path)],
        sharePositionOrigin: origin,
      ));
    } catch (_) {
      messenger?.showSnackBar(const SnackBar(
          content: Text('Could not open the share sheet. Try again.')));
    }
  }

  /// Hands the point to the platform's own maps app, and says so when
  /// nothing answers.
  Future<void> _openInMaps(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final uri = MapHandoff.uriFor(point.latitude, point.longitude,
        isAndroid: Platform.isAndroid);
    var opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (!opened) {
      messenger?.showSnackBar(SnackBar(
          content: Text('No maps app opened. The point is '
              '${clipboardText(point)}.')));
    }
  }
}
