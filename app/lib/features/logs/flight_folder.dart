import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'pulse_log_reader.dart';

/// One folder of TagTracker logs, as TagTracker writes it.
///
/// Since TagTracker's commit 6cdec8e58 (2026-11-28) that is
/// `TagTracker/Logs/TagTracker-Session-<yyyy-MM-dd-hh-mm-ss-zzz>/` holding
/// `Pulse-<timestamp>.csv` with a `.json` sidecar beside each, numbered
/// `Rotation-<N>.csv` files, and the connection's `.tlog`. Older folders
/// (the SIYI bench tests of 2026-10, the Herelink's daily folders) are the
/// same files without the folder name or the sidecars, often many flights in
/// one flat folder. Both are read the same way: any `Pulse-*.csv` is a pulse
/// log and any `Rotation-*.csv` a rotation log, the same format.
class FlightFolder {
  FlightFolder(this.directory);

  final Directory directory;

  String get name => _basename(directory.path);

  /// The folder's own local time, from a `TagTracker-Session-` name or a
  /// bare timestamp name; null for any other name.
  DateTime? get folderTime => parseTagTrackerTimestamp(
      name.startsWith(sessionPrefix) ? name.substring(sessionPrefix.length) : name);

  static const sessionPrefix = 'TagTracker-Session-';

  List<File> get _csvFiles => directory.existsSync()
      ? (directory
          .listSync()
          .whereType<File>()
          .where((f) => f.path.toLowerCase().endsWith('.csv'))
          .toList()
        ..sort((a, b) => _basename(a.path).compareTo(_basename(b.path))))
      : const [];

  List<File> get pulseLogs =>
      [for (final f in _csvFiles) if (_basename(f.path).startsWith('Pulse-')) f];

  List<File> get rotationLogs => [
        for (final f in _csvFiles)
          if (_basename(f.path).startsWith('Rotation-')) f,
      ];

  /// Whether [dir] holds logs of its own (not only in folders inside it).
  static bool holdsLogs(Directory dir) {
    if (!dir.existsSync()) return false;
    return dir.listSync().whereType<File>().any((f) {
      final n = _basename(f.path);
      return n.toLowerCase().endsWith('.csv') &&
          (n.startsWith('Pulse-') || n.startsWith('Rotation-'));
    });
  }

  /// The time in a pulse log's name (`Pulse-2025-11-21-11-08-41-149.csv`),
  /// the controller's local time; null when the name holds none.
  static DateTime? logTime(File log) {
    final n = _basename(log.path);
    final m = RegExp(r'^Pulse-(\d{4}-\d\d-\d\d-\d\d-\d\d-\d\d-\d{3})')
        .firstMatch(n);
    return m == null ? null : parseTagTrackerTimestamp(m.group(1)!);
  }

  /// The sidecar beside [log] (`Pulse-<timestamp>.json`), read; null when
  /// there is none or it cannot be read.
  static Map<String, Object?>? sidecarOf(File log) {
    final path = log.path.replaceFirst(RegExp(r'\.csv$', caseSensitive: false), '.json');
    final f = File(path);
    if (path == log.path || !f.existsSync()) return null;
    try {
      final v = jsonDecode(f.readAsStringSync());
      return v is Map<String, Object?> ? v : null;
    } catch (_) {
      return null;
    }
  }
}

/// TagTracker's `yyyy-MM-dd-hh-mm-ss-zzz`, as a local time; null otherwise.
DateTime? parseTagTrackerTimestamp(String s) {
  final m = RegExp(r'^(\d{4})-(\d\d)-(\d\d)-(\d\d)-(\d\d)-(\d\d)-(\d{3})$')
      .firstMatch(s);
  if (m == null) return null;
  final v = [for (var i = 1; i <= 7; i++) int.parse(m.group(i)!)];
  return DateTime(v[0], v[1], v[2], v[3], v[4], v[5], v[6]);
}

String _basename(String path) {
  final parts = path.split(RegExp(r'[/\\]')).where((p) => p.isNotEmpty);
  return parts.isEmpty ? path : parts.last;
}

/// What one pulse log holds, for the list of flights.
class PulseLogSummary {
  PulseLogSummary._({
    required this.file,
    required this.read,
    required this.error,
  });

  factory PulseLogSummary.of(File file) {
    try {
      return PulseLogSummary._(
        file: file,
        read: PulseLogReader.readBytes(file.readAsBytesSync()),
        error: null,
      );
    } on PulseLogException catch (e) {
      return PulseLogSummary._(file: file, read: null, error: e.message);
    } on FileSystemException catch (e) {
      return PulseLogSummary._(
          file: file, read: null, error: 'Could not read the file: ${e.message}');
    }
  }

  final File file;
  final PulseLogRead? read;

  /// The reader's reason when the log holds nothing usable.
  final String? error;

  String get name => _basename(file.path);

  /// Pulses per tag, and how many of them are confirmed.
  Map<int, ({int all, int confirmed})> get perTag {
    final out = <int, ({int all, int confirmed})>{};
    for (final r in read?.records ?? const <PulseRecord>[]) {
      final t = r.tagId.round();
      final c = out[t] ?? (all: 0, confirmed: 0);
      out[t] = (all: c.all + 1, confirmed: c.confirmed + (r.confirmed ? 1 : 0));
    }
    return Map.fromEntries(
        out.entries.toList()..sort((a, b) => a.key.compareTo(b.key)));
  }
}

/// The flights copied into the app's own storage, so a review survives the
/// drive being pulled and works offline (handoff section 4).
///
/// Each copied folder keeps its name, under `<app support>/flights/`, with a
/// `.source.json` beside its files naming where it was copied from and when.
/// Only the logs are copied: `.csv`, `.json` and `.tlog` files. Anything else
/// in the folder (KMZ exports, spreadsheets) is left where it was.
class FlightLibrary {
  FlightLibrary({this.baseDirectory});

  /// Replaced only by tests.
  final Directory? baseDirectory;

  static const _copied = ['.csv', '.json', '.tlog'];
  static const sourceFile = '.source.json';

  Future<Directory> root() async {
    final base = baseDirectory ?? await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/flights');
    await dir.create(recursive: true);
    return dir;
  }

  /// The copied folders, newest first by folder time, then by name.
  Future<List<FlightFolder>> list() async {
    final r = await root();
    final folders = [
      for (final d in r.listSync().whereType<Directory>()) FlightFolder(d),
    ];
    folders.sort((a, b) {
      final ta = a.folderTime, tb = b.folderTime;
      if (ta != null && tb != null) return tb.compareTo(ta);
      if (ta != null) return -1;
      if (tb != null) return 1;
      return a.name.compareTo(b.name);
    });
    return folders;
  }

  /// The folders of logs in or under [picked]: [picked] itself when it holds
  /// logs, otherwise each folder directly inside it that does (so picking
  /// `TagTracker/Logs` finds every session in it).
  static List<Directory> findLogFolders(Directory picked) {
    if (FlightFolder.holdsLogs(picked)) return [picked];
    if (!picked.existsSync()) return const [];
    final inside = [
      for (final d in picked.listSync().whereType<Directory>())
        if (FlightFolder.holdsLogs(d)) d,
    ]..sort((a, b) => a.path.compareTo(b.path));
    return inside;
  }

  /// Copies [source] in. A folder copied before from the same place is
  /// copied over (new files added, changed ones replaced); a different
  /// folder with the same name gets a number after its name.
  Future<FlightFolder> import(Directory source) async {
    final r = await root();
    final name = _basename(source.path);
    var dest = Directory('${r.path}/$name');
    var n = 2;
    while (dest.existsSync() && _sourceOf(dest) != source.absolute.path) {
      dest = Directory('${r.path}/$name ($n)');
      n++;
    }
    await dest.create(recursive: true);
    for (final f in source.listSync().whereType<File>()) {
      final lower = f.path.toLowerCase();
      if (!_copied.any(lower.endsWith)) continue;
      await f.copy('${dest.path}/${_basename(f.path)}');
    }
    await File('${dest.path}/$sourceFile').writeAsString(jsonEncode({
      'source_path': source.absolute.path,
      'copied_at': DateTime.now().toUtc().toIso8601String(),
    }));
    return FlightFolder(dest);
  }

  static String? _sourceOf(Directory dest) {
    final f = File('${dest.path}/$sourceFile');
    if (!f.existsSync()) return null;
    try {
      return (jsonDecode(f.readAsStringSync()) as Map)['source_path'] as String?;
    } catch (_) {
      return null;
    }
  }

  /// Removes a copied folder from the app. The original is not touched.
  Future<void> delete(FlightFolder folder) async {
    final r = await root();
    if (!folder.directory.absolute.path.startsWith(r.absolute.path)) {
      throw ArgumentError('Not a folder in the app\'s flights: ${folder.name}');
    }
    await folder.directory.delete(recursive: true);
  }
}
