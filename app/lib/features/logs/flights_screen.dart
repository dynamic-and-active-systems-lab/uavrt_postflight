import 'dart:io';

import 'package:flutter/material.dart';

import 'flight_folder.dart';
import 'log_sources.dart';
import 'pulse_log_reader.dart';

/// The flight a person opened: one pulse log of one copied folder.
class OpenedFlight {
  const OpenedFlight({required this.folder, required this.log});

  final FlightFolder folder;
  final PulseLogSummary log;

  PulseLogRead get read => log.read!;
}

/// **Flights**: the folders of logs copied into the app, each pulse log a
/// row, and the ways to bring more in. Laid out as TriTrack's list screens
/// are (its Offline Maps list): a title bar with the round back button, rows
/// of `ListTile`s, and the screen's one main action as a full-width green
/// button at the bottom.
class FlightsScreen extends StatefulWidget {
  const FlightsScreen({super.key, this.library, this.sources});

  /// Replaced only by tests.
  final FlightLibrary? library;
  final LogSources? sources;

  @override
  State<FlightsScreen> createState() => _FlightsScreenState();
}

class _FlightsScreenState extends State<FlightsScreen> {
  late final FlightLibrary _library = widget.library ?? FlightLibrary();
  late final LogSources _sources = widget.sources ?? LogSources.instance;

  List<(FlightFolder, List<PulseLogSummary>)>? _flights;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final folders = await _library.list();
    final out = [
      for (final f in folders)
        (f, [for (final log in f.pulseLogs) PulseLogSummary.of(log)]),
    ];
    if (mounted) setState(() => _flights = out);
  }

  Future<void> _copyIn(List<Directory> found, {required String from}) async {
    if (found.isEmpty) {
      _say('No TagTracker logs in $from: no Pulse- or Rotation- files in it '
          'or in the folders directly inside it.');
      return;
    }
    setState(() => _busy = true);
    try {
      for (final d in found) {
        await _library.import(d);
      }
      _say(found.length == 1
          ? 'Copied ${_name(found.single)} into the app.'
          : 'Copied ${found.length} folders into the app.');
    } on FileSystemException catch (e) {
      _say('Could not copy the logs: ${e.message} (${e.path ?? ''}).');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _load();
  }

  Future<void> _openFolder() async {
    final Directory? picked;
    try {
      picked = await _sources.pickFolder();
    } on PickedFolderException catch (e) {
      _say(e.message);
      return;
    }
    if (picked == null) return; // Cancelled.
    final List<Directory> found;
    try {
      found = FlightLibrary.findLogFolders(picked);
    } on FileSystemException catch (e) {
      _say('Could not read ${_name(picked)}: ${e.message}.');
      return;
    }
    await _copyIn(found, from: _name(picked));
    await _sources.donePicking(picked);
  }

  Future<void> _fromRemovableDrive() async {
    if (!await _sources.allFilesAccess(ask: true)) {
      _say('The app needs "All files access" to read TagTracker\'s folder on '
          'the removable drive. Without it, use Open a folder.');
      return;
    }
    final logs = await _sources.removableDriveLogs();
    if (logs == null) {
      _say('No TagTracker/Logs folder on a removable drive. TagTracker saves '
          'there only when a drive was in when it started.');
      return;
    }
    await _copyIn(FlightLibrary.findLogFolders(logs), from: 'TagTracker/Logs');
  }

  Future<void> _delete(FlightFolder folder) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove "${folder.name}"?'),
        content: const Text('This removes the app\'s copy of these logs. The '
            'original folder is not touched.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _library.delete(folder);
    await _load();
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  static String _name(Directory d) =>
      d.path.split(RegExp(r'[/\\]')).where((p) => p.isNotEmpty).last;

  @override
  Widget build(BuildContext context) {
    final flights = _flights;
    return Scaffold(
      appBar: AppBar(title: const Text('Flights')),
      body: flights == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              key: const ValueKey('flights-list'),
              children: [
                if (Platform.isAndroid)
                  ListTile(
                    key: const ValueKey('flights-removable-drive'),
                    leading: const Icon(Icons.sd_card_outlined),
                    title: const Text('Copy from the removable drive'),
                    subtitle: const Text('TagTracker/Logs on the first '
                        'removable drive, as TagTracker saves them'),
                    onTap: _busy ? null : _fromRemovableDrive,
                  ),
                if (flights.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(20),
                    child: Text('No flights yet. Open a folder of TagTracker '
                        'logs: a TagTracker-Session folder, a folder of them, '
                        'or any folder holding Pulse- files.'),
                  ),
                for (final (folder, logs) in flights) ...[
                  _FolderHeader(
                    folder: folder,
                    onDelete: _busy ? null : () => _delete(folder),
                  ),
                  if (logs.isEmpty)
                    const ListTile(
                      dense: true,
                      title: Text('Rotation logs only; no pulse log.'),
                    ),
                  for (final log in logs)
                    _LogRow(
                      log: log,
                      onTap: log.read == null || log.read!.records.isEmpty
                          ? null
                          : () => Navigator.of(context).pop(
                              OpenedFlight(folder: folder, log: log)),
                    ),
                ],
              ],
            ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: SizedBox(
          height: 50,
          child: FilledButton.icon(
            key: const ValueKey('flights-open-folder'),
            onPressed: _busy ? null : _openFolder,
            icon: _busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.folder_open_outlined),
            label: const Text('Open a folder'),
          ),
        ),
      ),
    );
  }
}

class _FolderHeader extends StatelessWidget {
  const _FolderHeader({required this.folder, required this.onDelete});

  final FlightFolder folder;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final t = folder.folderTime;
    final rotations = folder.rotationLogs.length;
    return ListTile(
      key: ValueKey('flights-folder-${folder.name}'),
      leading: const Icon(Icons.folder_outlined),
      title: Text(t == null ? folder.name : formatLocal(t)),
      subtitle: Text([
        if (t != null) folder.name,
        '${folder.pulseLogs.length} pulse log${folder.pulseLogs.length == 1 ? '' : 's'}'
            '${rotations == 0 ? '' : ', $rotations rotation log${rotations == 1 ? '' : 's'}'}',
      ].join(' · ')),
      trailing: IconButton(
        icon: const Icon(Icons.delete_outline),
        tooltip: 'Remove this folder from the app',
        visualDensity: VisualDensity.compact,
        onPressed: onDelete,
      ),
    );
  }
}

class _LogRow extends StatelessWidget {
  const _LogRow({required this.log, required this.onTap});

  final PulseLogSummary log;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final time = FlightFolder.logTime(log.file);
    final read = log.read;
    final muted = TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant);
    final lines = <Widget>[];
    if (read == null) {
      lines.add(Text(log.error ?? 'Could not be read.', style: muted));
    } else {
      final tags = log.perTag;
      final all = read.records.length;
      final confirmed = read.records.where((r) => r.confirmed).length;
      lines.add(Text('Tag${tags.length == 1 ? '' : 's'} '
          '${tags.keys.join(', ')} · $all pulses, $confirmed confirmed'));
      if (read.note != null) lines.add(Text(read.note!, style: muted));
    }
    return ListTile(
      key: ValueKey('flights-log-${log.name}'),
      contentPadding: const EdgeInsets.only(left: 56, right: 16),
      title: Text(time == null ? log.name : 'Pulse log ${formatClock(time)}'),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: lines,
      ),
      trailing: onTap == null ? null : const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}

String _two(int n) => n.toString().padLeft(2, '0');

/// "2025-11-21 11:08", the controller's local time as TagTracker wrote it.
String formatLocal(DateTime t) =>
    '${t.year}-${_two(t.month)}-${_two(t.day)} ${_two(t.hour)}:${_two(t.minute)}';

/// "11:08:41".
String formatClock(DateTime t) =>
    '${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}';
