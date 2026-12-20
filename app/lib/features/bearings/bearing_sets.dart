// Bearing sets: which on-board bearings are combined into a position
// estimate, chosen apart from which pulse log is open (Michael,
// 2026-12-20: bearings may be taken several to a flight, or across flights
// and sessions, "flight with bearing, land, drive or hike to another
// location, another bearing flight").
//
// The catalog is every BEARING_RESULT in the telemetry logs of the copied
// session folders, for every tag. A set names bearings by a stable key
// (session folder, tag, time of the bearing) so it survives restarts and
// log-folder refreshes; a bearing a set names that is no longer in the
// catalog is reported missing, never dropped.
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
  CatalogBearing({required this.folder, required this.bearing, this.rotationFile});

  /// The session folder's name (FlightFolder.name).
  final String folder;
  final TlogBearing bearing;

  /// The Rotation-N.csv whose collection id is this bearing's, when the
  /// folder holds it.
  final String? rotationFile;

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
      final rotations = <int, String>{};
      for (final r in f.rotationLogs) {
        try {
          final read = PulseLogReader.readBytes(r.readAsBytesSync());
          final c = read.records.isEmpty ? double.nan : read.records.first.collectionId;
          if (c.isFinite) rotations[c.round()] = r.uri.pathSegments.last;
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
            rotationFile: rotations[b.collectionId],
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

/// A named group of bearings for one tag.
class BearingSet {
  BearingSet({required this.id, required this.name, required this.tag, required this.keys});

  final String id;
  String name;
  final int tag;

  /// Bearing keys ([BearingKey.id]), in the order they were added.
  final List<String> keys;

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'tag': tag, 'keys': keys};

  static BearingSet? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], name = j['name'], tag = j['tag'], keys = j['keys'];
    if (id is! String || name is! String || tag is! int || keys is! List) return null;
    return BearingSet(id: id, name: name, tag: tag, keys: [for (final k in keys) '$k']);
  }

  /// The catalog's bearings this set names, and the keys it names that the
  /// catalog no longer has.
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
    return (found: found, missing: missing);
  }

  /// How many session folders this set's keys come from.
  int get sessions => {for (final k in keys) BearingKey.parse(k)?.folder}.length;
}

/// The sets, the active one, and the bearings already offered for the
/// active set (so a bearing is asked about once).
class BearingSetState {
  BearingSetState({List<BearingSet>? sets, this.activeId, Set<String>? seen})
      : sets = sets ?? [],
        seen = seen ?? {};

  final List<BearingSet> sets;
  String? activeId;
  final Set<String> seen;

  BearingSet? get active {
    for (final s in sets) {
      if (s.id == activeId) return s;
    }
    return null;
  }

  Map<String, Object?> toJson() => {
        'version': 1,
        'active': activeId,
        'sets': [for (final s in sets) s.toJson()],
        'seen': seen.toList(),
      };

  static BearingSetState fromJson(Object? j) {
    if (j is! Map) return BearingSetState();
    return BearingSetState(
      sets: [
        for (final s in (j['sets'] as List? ?? const [])) ?BearingSet.fromJson(s),
      ],
      activeId: j['active'] as String?,
      seen: {for (final k in (j['seen'] as List? ?? const [])) '$k'},
    );
  }

  /// A new set's id: unique among [sets].
  String newId() {
    var n = sets.length + 1;
    while (sets.any((s) => s.id == 'set-$n')) {
      n++;
    }
    return 'set-$n';
  }

  /// The bearings to ask about for the active set: its tag's bearings in
  /// [catalog] that it does not hold and that were not offered before.
  List<CatalogBearing> unasked(List<CatalogBearing> catalog) {
    final set = active;
    if (set == null) return const [];
    final held = set.keys.toSet();
    return [
      for (final b in catalog)
        if (b.tag == set.tag &&
            b.bearing.hasBearing &&
            !held.contains(b.key.id) &&
            !seen.contains(b.key.id))
          b,
    ];
  }
}

/// The sets on disk: bearing_sets.json in the app's support folder.
class BearingSetStore {
  BearingSetStore({this.baseDirectory});

  /// Replaced in tests.
  final Directory? baseDirectory;

  static BearingSetStore instance = BearingSetStore();

  Future<File> _file() async {
    final base = baseDirectory ?? FlightLibrary.defaultBase ?? await getApplicationSupportDirectory();
    base.createSync(recursive: true);
    return File('${base.path}/bearing_sets.json');
  }

  Future<BearingSetState> load() async {
    try {
      final f = await _file();
      if (!f.existsSync()) return BearingSetState();
      return BearingSetState.fromJson(jsonDecode(f.readAsStringSync()));
    } catch (_) {
      return BearingSetState();
    }
  }

  Future<void> save(BearingSetState s) async {
    final f = await _file();
    f.writeAsStringSync(const JsonEncoder.withIndent(' ').convert(s.toJson()));
  }
}
