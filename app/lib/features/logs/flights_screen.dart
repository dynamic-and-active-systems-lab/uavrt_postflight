import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../bearings/ticked_bearings.dart';
import 'flight_folder.dart';
import 'log_root.dart';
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
  const FlightsScreen({
    super.key,
    this.library,
    this.sources,
    this.sync,
    this.current,
  });

  /// The file open on the map, highlighted in the list.
  final String? current;

  /// Replaced only by tests.
  final FlightLibrary? library;
  final LogSources? sources;
  final LogRootSync? sync;

  /// How often the log folder is checked while this list is open.
  static Duration pollEvery = const Duration(seconds: 10);

  @override
  State<FlightsScreen> createState() => _FlightsScreenState();
}

/// How the Flights list is ordered (Michael, 2026-12-19: newest first by
/// default, the newest flight at the top).
enum FlightSort {
  newest('Newest first'),
  oldest('Oldest first'),
  byName('By name'),
  pulses('Most pulses');

  const FlightSort(this.label);
  final String label;

  static const _key = 'flights_sort';

  static Future<FlightSort> load() async {
    try {
      final v = (await SharedPreferences.getInstance()).getString(_key);
      return FlightSort.values.firstWhere((s) => s.name == v, orElse: () => newest);
    } catch (_) {
      return newest;
    }
  }

  Future<void> save() async {
    try {
      await (await SharedPreferences.getInstance()).setString(_key, name);
    } catch (_) {}
  }

  /// [flights] in this order. Folders without a time from their name go
  /// last in either time order.
  List<(FlightFolder, List<PulseLogSummary>)> apply(
      List<(FlightFolder, List<PulseLogSummary>)> flights) {
    int pulseCount((FlightFolder, List<PulseLogSummary>) f) => f.$2
        .where((l) => l.name.startsWith('Pulse-'))
        .fold(0, (a, l) => a + (l.read?.records.length ?? 0));
    int byTime(FlightFolder a, FlightFolder b, int sign) {
      final ta = a.folderTime, tb = b.folderTime;
      if (ta != null && tb != null) return sign * ta.compareTo(tb);
      if (ta != null) return -1;
      if (tb != null) return 1;
      return a.name.compareTo(b.name);
    }

    final out = [...flights];
    switch (this) {
      case newest:
        out.sort((a, b) => byTime(a.$1, b.$1, -1));
      case oldest:
        out.sort((a, b) => byTime(a.$1, b.$1, 1));
      case byName:
        out.sort((a, b) => a.$1.name.compareTo(b.$1.name));
      case pulses:
        out.sort((a, b) {
          final c = pulseCount(b).compareTo(pulseCount(a));
          return c != 0 ? c : byTime(a.$1, b.$1, -1);
        });
    }
    return out;
  }
}

class _FlightsScreenState extends State<FlightsScreen> with WidgetsBindingObserver {
  late final FlightLibrary _library = widget.library ?? FlightLibrary();
  late final LogSources _sources = widget.sources ?? LogSources.instance;
  late final LogRootSync _sync = widget.sync ?? LogRootSync.instance;

  List<(FlightFolder, List<PulseLogSummary>)>? _flights;
  bool _busy = false;
  FlightSort _sort = FlightSort.newest;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sync.addListener(_synced);
    FlightSort.load().then((s) {
      if (mounted) setState(() => _sort = s);
    });
    _loadExpanded();
    _loadTicks();
    _load();
    _refresh();
    _startPolling();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _sync.removeListener(_synced);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Checks the log folder while the list is open and the app in front.
  void _startPolling() {
    _poll?.cancel();
    _poll = Timer.periodic(FlightsScreen.pollEvery, (_) => _refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refresh();
      _startPolling();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _poll?.cancel();
    }
  }

  var _lastSyncedAt = DateTime(0);
  void _synced() {
    if (!mounted) return;
    final t = _sync.lastChecked;
    if (t != null && t.isAfter(_lastSyncedAt)) {
      _lastSyncedAt = t;
      _load();
    } else {
      setState(() {});
    }
  }

  Future<void> _refresh() async {
    if (_sync.root == null && _sync.loaded) return;
    await _sync.sync();
  }

  Future<void> _load() async {
    final folders = await _library.list();
    final out = [
      for (final f in folders)
        (f, [
          for (final log in f.pulseLogs) PulseLogSummary.of(log),
          for (final log in f.rotationLogs) PulseLogSummary.of(log),
        ]),
    ];
    if (mounted) setState(() => _flights = out);
    // The on-board bearings, for the folder counts and the rotation rows.
    final catalog = await BearingCatalog.load(folders);
    if (mounted) setState(() => _bearings = BearingCatalog.byFolder(catalog));
  }

  /// Each folder's on-board bearings, once the telemetry logs are read.
  Map<String, List<CatalogBearing>> _bearings = const {};

  /// The ticked bearings: the rotations whose bearings the map combines.
  TickedBearings _ticks = TickedBearings();

  Future<void> _loadTicks() async {
    final t = await TickedBearingsStore.instance.load();
    if (mounted) setState(() => _ticks = t);
  }

  void _tick(CatalogBearing b, bool on) {
    setState(() => _ticks.set(b, on));
    TickedBearingsStore.instance.save(_ticks).catchError((_) {});
  }

  /// The bearing whose rotation is [file] in [folder], if any.
  CatalogBearing? _bearingFor(FlightFolder folder, File file) {
    final name = file.uri.pathSegments.last;
    for (final b in _bearings[folder.name] ?? const <CatalogBearing>[]) {
      if (b.rotationFile == name) return b;
    }
    return null;
  }

  /// Opening a folder opens its newest pulse log.
  void _openNewestIn(FlightFolder folder, List<PulseLogSummary> logs) {
    final ok = [
      for (final l in logs)
        if (l.name.startsWith('Pulse-') && l.read != null && l.read!.records.isNotEmpty) l,
    ];
    if (ok.isEmpty) {
      _say('${folder.name} has no pulse log with pulses in it.');
      return;
    }
    Navigator.of(context).pop(OpenedFlight(folder: folder, log: ok.last));
  }

  /// "Open single files…": loose Pulse- and Rotation- logs from anywhere,
  /// with their .json sidecars and .tlog when picked too.
  Future<void> _openFiles() async {
    final List<File> picked;
    try {
      picked = await _sources.pickFiles();
    } on PickedFolderException catch (e) {
      _say(e.message);
      return;
    }
    if (picked.isEmpty) return;
    final logs = picked.where((f) {
      final n = f.uri.pathSegments.last;
      return n.toLowerCase().endsWith('.csv') &&
          (n.startsWith('Pulse-') || n.startsWith('Rotation-'));
    }).length;
    if (logs == 0) {
      _say('Pick Pulse- or Rotation- logs (.csv); a .json sidecar and the '
          '.tlog beside them can come too.');
      return;
    }
    setState(() => _busy = true);
    try {
      final folder = await _library.importFiles(picked);
      _say('Copied $logs log${logs == 1 ? '' : 's'} into ${folder.name}.');
    } on FileSystemException catch (e) {
      _say('Could not copy the files: ${e.message}.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _load();
  }

  /// Which folders are open, as the person left them; with no choice
  /// made, the newest folder is open and the rest closed.
  Map<String, bool> _expanded = {};
  static const _expandedKey = 'flights_expanded';

  Future<void> _loadExpanded() async {
    try {
      final v = (await SharedPreferences.getInstance()).getString(_expandedKey);
      if (v == null) return;
      final m = (jsonDecode(v) as Map).map((k, v) => MapEntry('$k', v == true));
      if (mounted) setState(() => _expanded = m);
    } catch (_) {}
  }

  bool _isExpanded(FlightFolder f, List<(FlightFolder, List<PulseLogSummary>)> all) {
    final chosen = _expanded[f.name];
    if (chosen != null) return chosen;
    final newest = FlightSort.newest.apply(all);
    return newest.isNotEmpty && newest.first.$1.name == f.name;
  }

  void _toggle(FlightFolder f, List<(FlightFolder, List<PulseLogSummary>)> all) {
    setState(() => _expanded = {..._expanded, f.name: !_isExpanded(f, all)});
    SharedPreferences.getInstance()
        .then((p) => p.setString(_expandedKey, jsonEncode(_expanded)))
        .catchError((_) => true);
  }

  Future<void> _setLogFolder() async {
    final LogRoot? r;
    try {
      r = await LogRootAccess.instance.pick();
    } on PlatformException catch (e) {
      _say('The folder could not be kept: ${e.message ?? e.code}.');
      return;
    }
    if (r == null) return;
    await _sync.setRoot(r);
    await _load();
  }

  Future<void> _useRemovableDrive() async {
    if (!await _sources.allFilesAccess(ask: true)) {
      _say('The app needs "All files access" to read TagTracker\'s folder on '
          'the removable drive.');
      return;
    }
    final logs = await _sources.removableDriveLogs();
    if (logs == null) {
      _say('No TagTracker/Logs folder on a removable drive.');
      return;
    }
    await _sync.setRoot(LogRootAccess.instance.removableDrive(logs));
    await _load();
  }

  /// The newest flight's newest readable pulse log.
  OpenedFlight? get _newest {
    final all = FlightSort.newest.apply(_flights ?? const []);
    for (final (folder, logs) in all) {
      final ok = [
        for (final l in logs)
          if (l.name.startsWith('Pulse-') && l.read != null && l.read!.records.isNotEmpty) l,
      ];
      if (ok.isNotEmpty) return OpenedFlight(folder: folder, log: ok.last);
    }
    return null;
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
      appBar: AppBar(
        title: const Text('Flights'),
        actions: [
          PopupMenuButton<FlightSort>(
            key: const ValueKey('flights-sort'),
            tooltip: 'Sort',
            icon: const Icon(Icons.sort),
            initialValue: _sort,
            onSelected: (s) {
              setState(() => _sort = s);
              s.save();
            },
            itemBuilder: (context) => [
              for (final s in FlightSort.values)
                CheckedPopupMenuItem(
                  key: ValueKey('flights-sort-${s.name}'),
                  value: s,
                  checked: s == _sort,
                  child: Text(s.label),
                ),
            ],
          ),
        ],
      ),
      body: flights == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
              key: const ValueKey('flights-list'),
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                _LogFolderTile(
                  sync: _sync,
                  onChange: _busy ? null : _setLogFolder,
                  onRemovableDrive: Platform.isAndroid && !_busy ? _useRemovableDrive : null,
                ),
                if (_newest != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: SizedBox(
                      height: 46,
                      child: FilledButton.icon(
                        key: const ValueKey('flights-open-newest'),
                        icon: const Icon(Icons.flight_land),
                        label: Text('Open newest flight · '
                            '${_newest!.folder.folderTime == null ? _newest!.folder.name : formatLocal(_newest!.folder.folderTime!)}'),
                        onPressed: () => Navigator.of(context).pop(_newest),
                      ),
                    ),
                  ),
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
                for (final (folder, logs) in _sort.apply(flights)) ...[
                  _FolderHeader(
                    folder: folder,
                    isNew: _sync.fresh.contains(folder.name),
                    bearings: _bearings[folder.name]?.length,
                    ticked: (_bearings[folder.name] ?? const <CatalogBearing>[])
                        .where(_ticks.has)
                        .length,
                    expanded: _isExpanded(folder, flights),
                    onToggle: () => _toggle(folder, flights),
                    onOpen: () => _openNewestIn(folder, logs),
                    onDelete: _busy ? null : () => _delete(folder),
                  ),
                  if (_isExpanded(folder, flights))
                  for (final log in logs)
                    _LogRow(
                      log: log,
                      isOpen: widget.current == log.file.path,
                      bearing: log.name.startsWith('Rotation-')
                          ? _bearingFor(folder, log.file)
                          : null,
                      ticked: _ticks,
                      onTick: _tick,
                      onTap: log.read == null || log.read!.records.isEmpty
                          ? null
                          : () => Navigator.of(context).pop(
                              OpenedFlight(folder: folder, log: log)),
                    ),
                ],
              ],
            ),
            ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Row(
          children: [
            Expanded(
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
                  label: const Text('Open a session folder'),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SizedBox(
                height: 50,
                child: OutlinedButton.icon(
                  key: const ValueKey('flights-open-files'),
                  onPressed: _busy ? null : _openFiles,
                  icon: const Icon(Icons.note_add_outlined),
                  label: const Text('Open single files…'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LogFolderTile extends StatelessWidget {
  const _LogFolderTile({required this.sync, this.onChange, this.onRemovableDrive});

  final LogRootSync sync;
  final VoidCallback? onChange;
  final VoidCallback? onRemovableDrive;

  @override
  Widget build(BuildContext context) {
    final r = sync.root;
    final t = sync.lastChecked;
    final muted = TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant);
    return ListTile(
      key: const ValueKey('flights-log-folder'),
      leading: Icon(sync.problem == null ? Icons.folder_special_outlined : Icons.error_outline),
      title: Text(r == null ? 'No log folder set' : 'Log folder: ${r.label}'),
      subtitle: Text(
        (sync.rootPath == null ? '' : '${sync.rootPath}\n') +
        (r == null
            ? 'Set TagTracker\'s log folder once; new flights then come in by '
                'themselves when the app opens and while this list is open.'
            : sync.problem ??
                (sync.syncing
                    ? 'Checking for new flights…'
                    : t == null
                        ? 'New flights come in by themselves.'
                        : 'Checked ${formatClock(t)}; checks every '
                            '${FlightsScreen.pollEvery.inSeconds} s while open.')),
        style: sync.problem == null ? muted : TextStyle(color: Theme.of(context).colorScheme.error),
      ),
      trailing: Wrap(
        spacing: 4,
        children: [
          if (onRemovableDrive != null)
            IconButton(
              key: const ValueKey('flights-log-folder-drive'),
              tooltip: 'Use the removable drive\'s TagTracker/Logs',
              icon: const Icon(Icons.sd_card_outlined),
              onPressed: onRemovableDrive,
            ),
          TextButton(
            key: const ValueKey('flights-log-folder-change'),
            onPressed: onChange,
            child: Text(r == null ? 'Set' : 'Change'),
          ),
        ],
      ),
    );
  }
}

class _FolderHeader extends StatelessWidget {
  const _FolderHeader({
    required this.folder,
    required this.onDelete,
    required this.expanded,
    required this.onToggle,
    required this.onOpen,
    this.bearings,
    this.ticked = 0,
    this.isNew = false,
  });

  /// How many of its bearings are ticked.
  final int ticked;

  /// Opens the folder's newest pulse log.
  final VoidCallback onOpen;

  /// How many on-board bearings its telemetry logs hold; null until read.
  final int? bearings;

  final FlightFolder folder;
  final VoidCallback? onDelete;
  final bool expanded;
  final VoidCallback onToggle;
  final bool isNew;

  @override
  Widget build(BuildContext context) {
    final t = folder.folderTime;
    final pulses = folder.pulseLogs.length;
    final rotations = folder.rotationLogs.length;
    // The folder's own name first, as on disk; its time and contents after.
    return ListTile(
      key: ValueKey('flights-folder-${folder.name}'),
      onTap: onOpen,
      leading: IconButton(
        key: ValueKey('flights-caret-${folder.name}'),
        tooltip: expanded ? 'Collapse' : 'Expand',
        icon: Icon(expanded ? Icons.expand_more : Icons.chevron_right),
        onPressed: onToggle,
      ),
      title: Row(children: [
        Flexible(
          child: Text(folder.name,
              style: const TextStyle(fontWeight: FontWeight.w700),
              overflow: TextOverflow.ellipsis),
        ),
        if (isNew) ...[
          const SizedBox(width: 8),
          Container(
            key: ValueKey('flights-new-${folder.name}'),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primary,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text('NEW',
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: Theme.of(context).colorScheme.onPrimary)),
          ),
        ],
      ]),
      subtitle: Text([
        if (t != null) formatLocal(t),
        '$pulses pulse log${pulses == 1 ? '' : 's'}',
        if (rotations > 0) '$rotations rotation${rotations == 1 ? '' : 's'}',
        if (bearings != null && bearings! > 0)
          ticked > 0
              ? '$ticked of $bearings bearing${bearings == 1 ? '' : 's'} ticked'
              : '$bearings bearing${bearings == 1 ? '' : 's'}',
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
  const _LogRow({
    required this.log,
    required this.onTap,
    this.isOpen = false,
    this.bearing,
    this.ticked,
    this.onTick,
  });

  final bool isOpen;

  /// A rotation's on-board bearing, when its telemetry log holds one.
  final CatalogBearing? bearing;
  final TickedBearings? ticked;
  final void Function(CatalogBearing, bool)? onTick;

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
      lines.add(Text([
        if (time != null) formatClock(time),
        'Tag${tags.length == 1 ? '' : 's'} ${tags.keys.join(', ')}',
        '$all pulses, $confirmed confirmed',
      ].join(' · ')));
      if (read.note != null) lines.add(Text(read.note!, style: muted));
    }
    final b = bearing;
    if (b != null) {
      lines.add(Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(b.bearing.bearingDeg.isFinite
            ? 'Bearing ${b.bearing.bearingDeg.toStringAsFixed(1)}°'
                '${ticked?.has(b) == true ? ' · combined on the map' : ''}'
            : 'Heard, no bearing'),
      ));
    }
    return ListTile(
      // Keyed by folder and file: Rotation-1.csv is in many folders.
      key: ValueKey('flights-log-${log.file.parent.uri.pathSegments.where((p) => p.isNotEmpty).last}/${log.name}'),
      selected: isOpen,
      selectedTileColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.10),
      // A rotation with a bearing: a tick box to combine it on the map,
      // whatever log is open. Tapping the row still opens the file.
      leading: b != null && b.bearing.hasBearing && ticked != null
          ? SizedBox(
              width: 44,
              height: 44,
              child: Checkbox(
                key: ValueKey('flights-tick-${b.folder}/${log.name}'),
                value: ticked!.has(b),
                onChanged: (v) => onTick?.call(b, v ?? false),
              ),
            )
          : const Icon(Icons.description_outlined, size: 20),
      contentPadding: const EdgeInsets.only(left: 56, right: 16),
      // The file's own name, as on disk; its time and contents below.
      title: Text(log.name, style: const TextStyle(fontSize: 14)),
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
