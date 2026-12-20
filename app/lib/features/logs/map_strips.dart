// The two strips over the map (2026-12-20 file-selection redesign):
// top left, the one log being looked at, with < > through its folder;
// top right, the bearing set being combined, with Edit. In TriTrack's glass,
// and no bigger than they need to be.
import 'package:flutter/material.dart';

import '../../core/theme/new_look.dart';
import '../map/widgets/map_glass.dart';
import 'flight_layers.dart';
import 'flights_screen.dart' show formatLocal;

/// The open log: its file name, its session's time, its kind, pulses and
/// frequency, and its place among its folder's logs.
class LogStrip extends StatelessWidget {
  const LogStrip({
    super.key,
    required this.view,
    required this.index,
    required this.count,
    required this.onPrevious,
    required this.onNext,
  });

  final FlightView view;
  final int index, count;
  final VoidCallback? onPrevious, onNext;

  @override
  Widget build(BuildContext context) {
    final f = view.flight;
    final recs = f.read.records;
    final rotation = recs.any((r) => r.isPythonPulse);
    final freq = <double, int>{};
    for (final r in recs) {
      if (r.tagId.round() == view.tag) freq[r.frequencyHz] = (freq[r.frequencyHz] ?? 0) + 1;
    }
    final mhz = freq.isEmpty
        ? null
        : freq.entries.reduce((a, b) => b.value > a.value ? b : a).key / 1e6;
    final t = f.folder.folderTime;
    const small = TextStyle(fontSize: NewLook.mapReadoutTextSize);
    Widget step(IconData icon, String tip, VoidCallback? on, Key key) => SizedBox(
          width: 44,
          height: 44,
          child: IconButton(
            key: key,
            tooltip: tip,
            icon: Icon(icon),
            onPressed: on,
          ),
        );
    return MapGlassPill(
      key: const ValueKey('log-strip'),
      padding: const EdgeInsets.fromLTRB(4, 2, 12, 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          step(Icons.chevron_left, 'Previous log in this folder', onPrevious,
              const ValueKey('log-strip-previous')),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(f.log.name,
                    key: const ValueKey('log-strip-name'),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                Text(
                  [
                    if (t != null) formatLocal(t),
                    rotation ? 'rotation' : 'survey',
                    '${recs.length} pulses',
                    if (mhz != null) '${mhz.toStringAsFixed(3)} MHz',
                    '${index + 1} of $count',
                  ].join(' · '),
                  key: const ValueKey('log-strip-details'),
                  overflow: TextOverflow.ellipsis,
                  style: small,
                ),
              ],
            ),
          ),
          step(Icons.chevron_right, 'Next log in this folder', onNext,
              const ValueKey('log-strip-next')),
        ],
      ),
    );
  }
}

/// The bearing set being combined, or that there is none, with Edit.
class SetStrip extends StatelessWidget {
  const SetStrip({super.key, required this.summary, required this.onEdit});

  /// The active set's line, or null with no set.
  final String? summary;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    return MapGlassPill(
      key: const ValueKey('set-strip'),
      padding: const EdgeInsets.fromLTRB(12, 2, 2, 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.call_split, size: 16),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              summary == null ? 'No bearing set: this session\'s bearings' : 'Set: $summary',
              key: const ValueKey('set-strip-text'),
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: NewLook.mapReadoutTextSize),
            ),
          ),
          TextButton(
            key: const ValueKey('set-strip-edit'),
            onPressed: onEdit,
            style: TextButton.styleFrom(minimumSize: const Size(44, 40)),
            child: Text(summary == null ? 'Bearings' : 'Edit'),
          ),
        ],
      ),
    );
  }
}
