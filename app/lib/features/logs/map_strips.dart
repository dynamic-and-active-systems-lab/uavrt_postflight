// Over the map (2026-12-20 file-selection redesign): top left, the one log
// being looked at, with < > through its folder; top right, a chip for the
// bearings ticked in Flights, with Clear. In TriTrack's glass, and no
// bigger than they need to be.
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

/// The ticked bearings being combined on the map: how many, any that can
/// no longer be found, a tap to Flights to change them, and Clear.
class TicksChip extends StatelessWidget {
  const TicksChip({
    super.key,
    required this.ticked,
    required this.missing,
    required this.onOpen,
    required this.onClear,
  });

  final int ticked, missing;
  final VoidCallback onOpen, onClear;

  @override
  Widget build(BuildContext context) {
    return MapGlassPill(
      key: const ValueKey('ticks-chip'),
      padding: const EdgeInsets.fromLTRB(4, 2, 2, 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: TextButton.icon(
            key: const ValueKey('ticks-chip-open'),
            onPressed: onOpen,
            style: TextButton.styleFrom(minimumSize: const Size(44, 40)),
            icon: const Icon(Icons.call_split, size: 16),
            label: Text(
              '$ticked bearing${ticked == 1 ? '' : 's'} ticked'
              '${missing == 0 ? '' : ' · $missing ticked bearing${missing == 1 ? '' : 's'} missing'}',
              key: const ValueKey('ticks-chip-text'),
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: NewLook.mapReadoutTextSize),
            ),
          ),
          ),
          TextButton(
            key: const ValueKey('ticks-chip-clear'),
            onPressed: onClear,
            style: TextButton.styleFrom(minimumSize: const Size(44, 40)),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
  }
}
