import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

/// Reader for QGroundControl telemetry logs (`.tlog`): the drone's own
/// position, for drawing its flight path.
///
/// A `.tlog` is records back to back, each an 8-byte big-endian time in
/// microseconds since 1970 (UTC, the controller's clock) followed by one
/// MAVLink packet, version 1 (starts 0xFE) or 2 (starts 0xFD). Only
/// GLOBAL_POSITION_INT (message 33) is read: latitude, longitude and
/// altitude above home. Each one is checked against its checksum, so a
/// damaged or cut-off packet is skipped, never drawn; after one the reader
/// steps forward a byte at a time until records line up again.
///
/// A time that is larger than now when read big-endian is byte-swapped, the
/// rule TagTracker's own telemetry pairing uses (`TelemetryPairing.cc`).
///
/// **Display only.** The pulses carry their own positions; nothing here
/// touches them or any analysis.
class TlogReader {
  TlogReader._();

  static const int globalPositionInt = 33;
  static const int _crcExtra33 = 104;
  static const int _payload33 = 28;

  /// Reads [file] off the main isolate, so a multi-hour log does not stall
  /// the screen.
  static Future<TlogTrack> readFile(File file, {int? vehicleId}) {
    final path = file.path;
    return Isolate.run(
        () => parse(File(path).readAsBytesSync(), vehicleId: vehicleId));
  }

  /// The positions in [bytes]. [vehicleId] is the MAVLink system id to keep
  /// (a sidecar's `vehicle_id`); without one, the system that sent the most
  /// positions. Positions at 0, 0 (no fix yet) are left out.
  static TlogTrack parse(Uint8List bytes, {int? vehicleId, DateTime? now}) {
    final data = ByteData.sublistView(bytes);
    final nowUs = (now ?? DateTime.now()).microsecondsSinceEpoch;
    final bySystem = <int, List<TlogPoint>>{};
    var p = 0;
    var damaged = 0;
    var packets = 0;
    while (p + 8 + 8 <= bytes.length) {
      final stx = bytes[p + 8];
      final at = p + 8;
      int? total; // packet length in bytes, when it is a whole packet
      if (stx == 0xFE) {
        final len = bytes[at + 1];
        total = 8 + len;
      } else if (stx == 0xFD && at + 3 < bytes.length) {
        final len = bytes[at + 1];
        final signed = (bytes[at + 2] & 0x01) != 0;
        total = 12 + len + (signed ? 13 : 0);
      }
      if (total == null || at + total > bytes.length) {
        p++;
        continue;
      }
      final v2 = stx == 0xFD;
      final len = bytes[at + 1];
      final msgId = v2
          ? bytes[at + 7] | (bytes[at + 8] << 8) | (bytes[at + 9] << 16)
          : bytes[at + 5];
      if (msgId != globalPositionInt) {
        packets++;
        p = at + total;
        continue;
      }
      // Checksum over everything after the start byte, then CRC_EXTRA.
      final head = v2 ? 10 : 6;
      var crc = 0xFFFF;
      for (var i = at + 1; i < at + head + len; i++) {
        crc = _crcStep(crc, bytes[i]);
      }
      crc = _crcStep(crc, _crcExtra33);
      final sent = bytes[at + head + len] | (bytes[at + head + len + 1] << 8);
      if (crc != sent || (!v2 && len != _payload33)) {
        damaged++;
        p++;
        continue;
      }
      packets++;
      // MAVLink 2 trims trailing zero bytes from a payload; put them back.
      final payload = Uint8List(_payload33)
        ..setRange(0, len > _payload33 ? _payload33 : len,
            bytes, at + head);
      final pd = ByteData.sublistView(payload);
      final lat = pd.getInt32(4, Endian.little) / 1e7;
      final lon = pd.getInt32(8, Endian.little) / 1e7;
      final relAlt = pd.getInt32(16, Endian.little) / 1000.0;
      var us = data.getUint64(p, Endian.big);
      if (us > nowUs) us = data.getUint64(p, Endian.little);
      final sys = bytes[at + (v2 ? 5 : 3)];
      if (!(lat == 0 && lon == 0) && lat.abs() <= 90 && lon.abs() <= 180) {
        (bySystem[sys] ??= []).add(TlogPoint(
          utc: DateTime.fromMicrosecondsSinceEpoch(us, isUtc: true),
          lat: lat,
          lon: lon,
          relAltM: relAlt,
        ));
      }
      p = at + total;
    }
    int? sys = vehicleId;
    if (sys == null || !bySystem.containsKey(sys)) {
      sys = null;
      for (final e in bySystem.entries) {
        if (sys == null || e.value.length > bySystem[sys]!.length) sys = e.key;
      }
    }
    return TlogTrack(
      points: sys == null ? const [] : bySystem[sys]!,
      systemId: sys,
      packets: packets,
      damaged: damaged,
    );
  }

  static int _crcStep(int crc, int b) {
    var tmp = b ^ (crc & 0xFF);
    tmp = (tmp ^ (tmp << 4)) & 0xFF;
    return ((crc >> 8) ^ (tmp << 8) ^ (tmp << 3) ^ (tmp >> 4)) & 0xFFFF;
  }

  /// MAVLink's checksum of [bytes] then [extra], for tests that build
  /// packets.
  static int checksum(List<int> bytes, int extra) {
    var crc = 0xFFFF;
    for (final b in bytes) {
      crc = _crcStep(crc, b);
    }
    return _crcStep(crc, extra);
  }
}

class TlogPoint {
  const TlogPoint({
    required this.utc,
    required this.lat,
    required this.lon,
    required this.relAltM,
  });
  final DateTime utc;
  final double lat;
  final double lon;
  final double relAltM;
}

class TlogTrack {
  const TlogTrack({
    required this.points,
    required this.systemId,
    required this.packets,
    required this.damaged,
  });

  /// The vehicle's positions, in the order they were logged.
  final List<TlogPoint> points;
  final int? systemId;

  /// Whole packets read, and position packets that failed their checksum.
  final int packets;
  final int damaged;

  /// The points from [start] to [stop] (either open), thinned to one every
  /// [minGap] for drawing: a 5 Hz log of three hours is 54,000 positions,
  /// more than a map needs. The last point is always kept.
  List<TlogPoint> window({
    DateTime? start,
    DateTime? stop,
    Duration minGap = const Duration(milliseconds: 500),
  }) {
    final out = <TlogPoint>[];
    TlogPoint? last;
    for (final pt in points) {
      if (start != null && pt.utc.isBefore(start)) continue;
      if (stop != null && pt.utc.isAfter(stop)) continue;
      if (out.isEmpty || pt.utc.difference(out.last.utc) >= minGap) {
        out.add(pt);
      }
      last = pt;
    }
    if (last != null && out.isNotEmpty && !identical(out.last, last)) {
      out.add(last);
    }
    return out;
  }
}
