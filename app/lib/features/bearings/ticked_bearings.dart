// Ticked bearings: which on-board bearings are combined into a position
// estimate, chosen apart from which pulse log is open (Michael,
// 2026-12-20: bearings may be taken several to a flight, or across flights
// and sessions). They are picked by ticking rotation files in Flights.
//
// The catalog is every BEARING_RESULT in the telemetry logs of the copied
// session folders, for every tag, each with its Rotation-N.csv. A tick
// names a bearing by a stable key (session folder, tag, time of the
// bearing) so it survives restarts and log-folder refreshes; a ticked
// bearing that is no longer in the catalog is reported missing, never
// dropped.
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../logs/flight_folder.dart';
import '../logs/pulse_log_reader.dart';
import '../logs/tlog_reader.dart';

/// A bearing's stable name: its session folder, its tag, and the time the
/// drone sent it, to the millisecond.
class BearingKey {
  const BearingKey(this.folder, this.tag, this.utcMs);

  final String folder;
  final int tag;
  final int utcMs;

  String get id => '$folder|$tag|$utcMs';

  static BearingKey? parse(String id) {
    final i = id.lastIndexOf('|');
    if (i < 0) return null;
    final j = id.lastIndexOf('|', i - 1);
    if (j < 0) return null;
    final tag = int.tryParse(id.substring(j + 1, i));
    final ms = int.tryParse(id.substring(i + 1));
    if (tag == null || ms == null) return null;
    return BearingKey(id.substring(0, j), tag, ms);
  }

  @override
  bool operator ==(Object other) => other is BearingKey && other.id == id;
  @override
  int get hashCode => id.hashCode;
  @override
  String toString() => id;
}

/// One on-board bearing in the catalog, with where it came from.
class CatalogBearing {
  CatalogBearing({required this.folder, required this.bearing, this.rotationFile, this.rotationPath});

  /// The session folder's name (FlightFolder.name).
  final String folder;
  final TlogBearing bearing;

  /// The Rotation-N.csv whose collection id is this bearing's, when the
  /// folder holds it.
  final String? rotationFile;

  /// That file's full path, to draw its pulse rose from any session.
  final String? rotationPath;

  BearingKey get key => BearingKey(folder, bearing.tagId, bearing.utc.millisecondsSinceEpoch);
  int get tag => bearing.tagId;
}

/// Every on-board bearing in [folders], newest session first, bearings in
/// time order within each. Telemetry logs are read off the UI thread and
/// remembered by path, size and modification time.
abstract final class BearingCatalog {
  static final Map<String, (int, int, List<TlogBearing>)> _cache = {};

  static Future<List<CatalogBearing>> load(List<FlightFolder> folders) async {
    final out = <CatalogBearing>[];
    for (final f in folders) {
      if (!f.directory.existsSync()) continue;
      final tlogs = [
        for (final e in f.directory.listSync().whereType<File>())
          if (e.path.toLowerCase().endsWith('.tlog')) e,
      ];
      if (tlogs.isEmpty) continue;
      final rotations = <int, File>{};
      for (final r in f.rotationLogs) {
        try {
          final read = PulseLogReader.readBytes(r.readAsBytesSync());
          final c = read.records.isEmpty ? double.nan : read.records.first.collectionId;
          if (c.isFinite) rotations[c.round()] = r;
        } catch (_) {
          // Not readable: no rotation named for its bearing.
        }
      }
      final seen = <int>{};
      for (final t in tlogs) {
        for (final b in await _bearingsOf(t)) {
          // The same message twice (a log copied twice) counts once.
          if (!seen.add(b.utc.millisecondsSinceEpoch * 1000 + b.tagId)) continue;
          out.add(CatalogBearing(
            folder: f.name,
            bearing: b,
            rotationFile: rotations[b.collectionId]?.uri.pathSegments.last,
            rotationPath: rotations[b.collectionId]?.path,
          ));
        }
      }
    }
    out.sort((a, b) {
      final c = a.folder.compareTo(b.folder);
      return c != 0 ? -c : a.bearing.utc.compareTo(b.bearing.utc);
    });
    return out;
  }

  static Future<List<TlogBearing>> _bearingsOf(File t) async {
    final st = t.statSync();
    final hit = _cache[t.path];
    if (hit != null && hit.$1 == st.size && hit.$2 == st.modified.millisecondsSinceEpoch) {
      return hit.$3;
    }
    List<TlogBearing> bearings;
    try {
      bearings = (await TlogReader.readFile(t)).bearings;
    } catch (_) {
      bearings = const [];
    }
    _cache[t.path] = (st.size, st.modified.millisecondsSinceEpoch, bearings);
    return bearings;
  }

  /// [all] grouped by session folder, in [all]'s order.
  static Map<String, List<CatalogBearing>> byFolder(Iterable<CatalogBearing> all) {
    final out = <String, List<CatalogBearing>>{};
    for (final b in all) {
      out.putIfAbsent(b.folder, () => []).add(b);
    }
    return out;
  }
}

/// The bearings ticked in Flights (Michael, 2026-12-20: tick the
/// rotation files whose bearings to combine, no named sets), by key.
class TickedBearings {
  TickedBearings([Iterable<String>? keys]) : keys = {...?keys};

  final Set<String> keys;

  bool has(CatalogBearing b) => keys.contains(b.key.id);

  void set(CatalogBearing b, bool on) => on ? keys.add(b.key.id) : keys.remove(b.key.id);

  /// The catalog's ticked bearings, and the ticked keys it no longer has.
  ({List<CatalogBearing> found, List<String> missing}) resolve(List<CatalogBearing> catalog) {
    final byKey = {for (final b in catalog) b.key.id: b};
    final found = <CatalogBearing>[], missing = <String>[];
    for (final k in keys) {
      final b = byKey[k];
      if (b == null) {
        missing.add(k);
      } else {
        found.add(b);
      }
    }
    found.sort((a, b) => a.bearing.utc.compareTo(b.bearing.utc));
    return (found: found, missing: missing);
  }

  Map<String, Object?> toJson() => {'version': 1, 'ticked': (keys.toList()..sort())};

  static TickedBearings fromJson(Object? j) => j is Map && j['ticked'] is List
      ? TickedBearings([for (final k in j['ticked'] as List) '$k'])
      : TickedBearings();
}

/// The ticks on disk: ticked_bearings.json in the app's support folder.
class TickedBearingsStore {
  TickedBearingsStore({this.baseDirectory});

  /// Replaced in tests.
  final Directory? baseDirectory;

  static TickedBearingsStore instance = TickedBearingsStore();

  Future<File> _file() async {
    final base = baseDirectory ?? FlightLibrary.defaultBase ?? await getApplicationSupportDirectory();
    base.createSync(recursive: true);
    return File('${base.path}/ticked_bearings.json');
  }

  Future<TickedBearings> load() async {
    try {
      final f = await _file();
      if (!f.existsSync()) return TickedBearings();
      return TickedBearings.fromJson(jsonDecode(f.readAsStringSync()));
    } catch (_) {
      return TickedBearings();
    }
  }

  Future<void> save(TickedBearings t) async {
    final f = await _file();
    f.writeAsStringSync(jsonEncode(t.toJson()));
  }
}
