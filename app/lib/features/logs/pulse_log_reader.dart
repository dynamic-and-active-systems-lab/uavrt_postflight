import 'dart:convert';
import 'dart:typed_data';

/// Reader for TagTracker / MavlinkTagController2 pulse logs: a port of
/// `uavrt_postflight/python/readpulsetable.py`, which is the reference. The
/// app's tests read real logs with both and compare every row
/// (`test/logs/pulse_log_reader_test.dart`, fixtures written by
/// `tool/export_reader_fixtures.py`).
///
/// What the Python does, and so what this does: it reads every header
/// variant positionally (the first 16 fields of a pulse record are in the
/// same order in all of them, latitude, longitude and altitude being fields
/// 14 to 16); it treats a line that starts with `#` or holds `tag_id` as a
/// header; it reads each line's fields as numbers up to the first that is
/// not one, and keeps lines with at least 16; it keeps only the most common
/// record type (which drops the 4-field rotation markers); it drops records
/// with no time, no tag or no plausible fix; it sets a missing altitude to
/// 0; and it sorts by start time, keeping the file's order among equal
/// times.
///
/// **Two things it does that the Python does not**, both asked for in the
/// handoff (`docs/HANDOFF_field_review_app.md` section 5), and counted so the
/// screen can say what was left out:
/// - heartbeat rows (frequency 0), which logs from before tunnel protocol 7
///   record like pulses, are dropped;
/// - rows whose signal strength is not finite (`-inf` in some 2023 and 2024
///   logs) are dropped, or the strongest signal and the floor would be
///   infinite.
///
/// It does not care which file it is given: a `Pulse-*.csv` and a
/// `Rotation-*.csv` are the same format.
///
/// **Two pulse record types, both kept** (the Python's bug fix of
/// 2026-12-18): type 7 from uavrt_detection (Survey Detection) and type 20
/// from the Python detector (TagTracker's rotation modes, its default). A
/// type-20 row has 23 fields in its own order and is read by its own
/// positions into the same 16 columns ([pythonPulseFields]); the four it
/// has no counterpart for (stft_score, group_seq_counter, group_ind,
/// group_snr) are NaN. A log with neither type keeps its most common record
/// type, as before. Every row's whole field list is kept too
/// ([PulseRecord.raw]), for the heading and the slice a rotation needs.
class PulseLogReader {
  PulseLogReader._();

  static const int nKeep = 16;

  /// The pulse record types.
  static const double pulse = 7;
  static const double pythonPulse = 20;

  /// Where a type-20 row keeps each of the 16 columns; null when it has none.
  static const List<int?> pythonPulseFields = [
    0, 3, 4, 6, 7, 8, null, null, null, null, 11, 12, 13, 16, 17, 18,
  ];
  static const int _pythonPulseMin = 19; // through altitude_rel

  /// The 16 columns kept, in order (the Python's `COLUMNS`).
  static const columns = [
    'command_id', 'tag_id', 'frequency_hz', 'start_time_seconds',
    'predict_next_start_seconds', 'snr', 'stft_score', 'group_seq_counter',
    'group_ind', 'group_snr', 'noise_psd', 'detection_status',
    'confirmed_status', 'lat', 'lon', 'alt_rel',
  ];

  /// Reads a pulse log from its bytes. Throws [PulseLogException] with the
  /// Python's own words when nothing usable is in it.
  static PulseLogRead readBytes(Uint8List bytes) =>
      readText(utf8.decode(bytes, allowMalformed: true));

  static PulseLogRead readText(String text) {
    final python = _readLikePython(text);
    final kept = <PulseRecord>[];
    var heartbeats = 0;
    var nonFiniteSnr = 0;
    for (final r in python.rows) {
      if (r.frequencyHz == 0) {
        heartbeats++;
      } else if (!r.snr.isFinite) {
        nonFiniteSnr++;
      } else {
        kept.add(r);
      }
    }
    return PulseLogRead(
      records: kept,
      pythonRecords: python.rows,
      pythonWarning: python.warning,
      heartbeatsDropped: heartbeats,
      nonFiniteSnrDropped: nonFiniteSnr,
    );
  }

  static ({List<PulseRecord> rows, String warning}) _readLikePython(
    String text,
  ) {
    var warn = '';
    // Python's universal newlines, then `line.strip()`, then blank lines out.
    final raw = [
      for (final line in text.split(RegExp(r'\r\n|\r|\n')))
        if (pyStrip(line).isNotEmpty) pyStrip(line),
    ];
    if (raw.isEmpty) throw const PulseLogException('The file contains no data.');

    bool isHeader(String l) => l.startsWith('#') || l.contains('tag_id');
    final header = raw.where(isHeader).toList();
    final body = raw.where((l) => !isHeader(l)).toList();
    if (body.isEmpty) {
      throw const PulseLogException('The file contains no pulse records.');
    }

    if (header.isNotEmpty) {
      final tokens = [
        for (final t in _lstripHash(header.first).split(',')) pyStrip(t),
      ];
      if (tokens.length >= nKeep) {
        final latName = tokens[13].toLowerCase();
        if (!latName.contains('latitude') && !latName.contains('position_x')) {
          warn = 'Unrecognised pulse log header. Column 14 is "${tokens[13]}", '
              'expected "latitude" or "position_x". Positions may be wrong.';
        }
      }
    }

    var rows = <List<double>>[];
    final rawOf = Expando<List<double>>();
    for (final line in body) {
      final values = <double>[];
      for (final field in line.split(',')) {
        final v = pyFloat(field);
        if (v == null) break;
        values.add(v);
      }
      List<double>? row;
      if (values.isNotEmpty &&
          values[0] == pythonPulse &&
          values.length >= _pythonPulseMin) {
        row = [
          for (final i in pythonPulseFields) i == null ? double.nan : values[i],
        ];
      } else if (values.length >= nKeep) {
        row = values.sublist(0, nKeep);
      }
      if (row != null) {
        rawOf[row] = List.unmodifiable(values);
        rows.add(row);
      }
    }
    if (rows.isEmpty) {
      throw const PulseLogException(
          'No complete pulse records found (rotation markers only?).');
    }

    // Keep the pulses: every type-7 and type-20 row, which a log can mix.
    final pulses = [
      for (final r in rows)
        if (r[0] == pulse || r[0] == pythonPulse) r,
    ];
    // A log with neither keeps its most common record type: numpy's unique +
    // argmax, so the smallest id wins a tie, and NaN ids count as one id,
    // sorted last.
    final counts = <double, int>{};
    var nanCount = 0;
    for (final r in rows) {
      if (r[0].isNaN) {
        nanCount++;
      } else {
        counts[r[0]] = (counts[r[0]] ?? 0) + 1;
      }
    }
    final ids = counts.keys.toList()..sort();
    double? best;
    var bestCount = -1;
    for (final id in ids) {
      if (counts[id]! > bestCount) {
        best = id;
        bestCount = counts[id]!;
      }
    }
    if (pulses.isNotEmpty) {
      rows = pulses;
    } else if (nanCount > bestCount) {
      rows = []; // NaN never equals itself, so numpy keeps nothing.
    } else {
      rows = [for (final r in rows) if (r[0] == best) r];
    }

    final ok = <List<double>>[];
    var dropped = 0;
    for (final r in rows) {
      final lat = r[13], lon = r[14];
      final good = r[3].isFinite &&
          r[1].isFinite &&
          lat.isFinite &&
          lon.isFinite &&
          lat.abs() <= 90.0 &&
          lon.abs() <= 180.0 &&
          !(lat == 0.0 && lon == 0.0);
      if (good) {
        ok.add(r);
      } else {
        dropped++;
      }
    }
    if (ok.isEmpty) {
      throw const PulseLogException(
          'No pulse records with a valid time and position.');
    }
    if (dropped > 0) {
      final note = '$dropped record(s) dropped for a missing time or position.';
      warn = warn.isNotEmpty ? pyStrip('$warn\n$note') : note;
    }

    for (final r in ok) {
      if (!r[15].isFinite) r[15] = 0.0;
    }

    // A stable sort by start time, as numpy's argsort(kind="stable").
    final indexed = [for (var i = 0; i < ok.length; i++) (i, ok[i])];
    indexed.sort((a, b) {
      final c = a.$2[3].compareTo(b.$2[3]);
      return c != 0 ? c : a.$1.compareTo(b.$1);
    });
    return (
      rows: [for (final e in indexed) PulseRecord(e.$2, raw: rawOf[e.$2])],
      warning: warn,
    );
  }

  static String _lstripHash(String s) {
    var i = 0;
    while (i < s.length && s[i] == '#') {
      i++;
    }
    return s.substring(i);
  }

  /// The characters Python's `str.strip()` removes: `str.isspace()`.
  static final _pySpace = RegExp(
      '[\\t\\n\\x0b\\x0c\\r\\x1c-\\x1f \\x85\\xa0\\u1680\\u2000-\\u200a'
      '\\u2028\\u2029\\u202f\\u205f\\u3000]');

  static String pyStrip(String s) {
    var a = 0, b = s.length;
    while (a < b && _pySpace.hasMatch(s[a])) {
      a++;
    }
    while (b > a && _pySpace.hasMatch(s[b - 1])) {
      b--;
    }
    return s.substring(a, b);
  }

  static final _decimal = RegExp(
      r'^[+-]?(?:\d(?:_?\d)*(?:\.(?:\d(?:_?\d)*)?)?|\.\d(?:_?\d)*)'
      r'(?:[eE][+-]?\d(?:_?\d)*)?$');
  static final _special =
      RegExp(r'^([+-]?)(inf|infinity|nan)$', caseSensitive: false);

  /// What Python's `float(field)` returns, or null where it raises.
  static double? pyFloat(String field) {
    final s = pyStrip(field);
    final special = _special.firstMatch(s);
    if (special != null) {
      final negative = special.group(1) == '-';
      if (special.group(2)!.toLowerCase() == 'nan') return double.nan;
      return negative ? double.negativeInfinity : double.infinity;
    }
    if (!_decimal.hasMatch(s)) return null;
    var t = s.replaceAll('_', '');
    // Dart wants a digit on both sides of the point.
    t = t.replaceAllMapped(RegExp(r'^([+-]?)\.'), (m) => '${m[1]}0.');
    t = t.replaceAllMapped(RegExp(r'\.([eE]|$)'), (m) => '.0${m[1]}');
    return double.parse(t);
  }
}

/// One pulse record: the 16 kept fields.
class PulseRecord {
  PulseRecord(List<double> values, {List<double>? raw})
      : values = List.unmodifiable(values),
        raw = raw ?? List.unmodifiable(values),
        assert(values.length == PulseLogReader.nKeep);

  /// The 16 columns, as the Python reader returns them.
  final List<double> values;

  /// Every field of the row as written, in its own type's order.
  final List<double> raw;

  bool get isPythonPulse => commandId == PulseLogReader.pythonPulse;

  double _rawAt(int i) => i < raw.length ? raw[i] : double.nan;

  /// The drone's attitude and the antenna offset when the pulse arrived:
  /// fields 17 to 20 of a type-7 row, 20 to 23 of a type-20 row; NaN in a
  /// layout that has none.
  double get rollDeg => _rawAt(isPythonPulse ? 19 : 16);
  double get pitchDeg => _rawAt(isPythonPulse ? 20 : 17);
  double get yawDeg => _rawAt(isPythonPulse ? 21 : 18);
  double get antennaOffsetDeg => _rawAt(isPythonPulse ? 22 : 19);

  /// Type 20 only (NaN otherwise): the rotation and heading slice it is from.
  double get collectionId => isPythonPulse ? _rawAt(1) : double.nan;
  double get sliceId => isPythonPulse ? _rawAt(2) : double.nan;

  double get commandId => values[0];
  double get tagId => values[1];
  double get frequencyHz => values[2];
  double get startTimeSeconds => values[3];
  double get snr => values[5];

  /// The detection score: stft_score of a type-7 row, score_ratio (field
  /// 10) of a type-20 row, which the Python reader leaves NaN.
  double get score => isPythonPulse ? _rawAt(9) : values[6];
  double get detectionStatus => values[11];
  double get confirmedStatus => values[12];
  double get lat => values[13];
  double get lon => values[14];
  double get altRel => values[15];

  bool get confirmed => confirmedStatus != 0;
}

/// What reading one log gave.
class PulseLogRead {
  const PulseLogRead({
    required this.records,
    required this.pythonRecords,
    required this.pythonWarning,
    required this.heartbeatsDropped,
    required this.nonFiniteSnrDropped,
  });

  /// The pulses the app uses: the Python's rows less heartbeats and rows
  /// with no finite signal strength.
  final List<PulseRecord> records;

  /// Every row the Python reader returns for the same file, in its order.
  final List<PulseRecord> pythonRecords;

  /// The Python reader's warning, word for word; empty when nothing was odd.
  final String pythonWarning;

  final int heartbeatsDropped;
  final int nonFiniteSnrDropped;

  /// What the screen says about the log, or null when there is nothing.
  String? get note {
    final parts = <String>[
      if (pythonWarning.isNotEmpty) pythonWarning,
      if (heartbeatsDropped > 0)
        '$heartbeatsDropped heartbeat row(s) (frequency 0) left out.',
      if (nonFiniteSnrDropped > 0)
        '$nonFiniteSnrDropped row(s) with no finite signal strength left out.',
    ];
    return parts.isEmpty ? null : parts.join('\n');
  }

  /// The tags in the log, ascending.
  List<int> get tags =>
      ({for (final r in records) r.tagId.round()}.toList()..sort());
}

class PulseLogException implements Exception {
  const PulseLogException(this.message);
  final String message;
  @override
  String toString() => message;
}
