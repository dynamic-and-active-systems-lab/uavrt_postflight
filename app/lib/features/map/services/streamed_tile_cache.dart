// Copied from TriTrack (github not public)
// lib/features/map/services/streamed_tile_cache.dart at commit 90967b6 on
// 2026-12-17; changes: none.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'tile_sources.dart';

/// When a kept tile stops being fresh (a connected map asks again) and when
/// it must be gone.
@immutable
class TileLifetime {
  const TileLifetime({required this.freshUntil, required this.keepUntil});

  final DateTime freshUntil;
  final DateTime keepUntil;

  /// **What the response's headers allow, for a provider whose rule is
  /// [keep]**, received at [now]; null when the tile may not be kept.
  ///
  /// Read as a private cache reads them (RFC 9111): `no-store` keeps
  /// nothing; `max-age` less `age` is how long the tile is fresh (`s-maxage`
  /// is for shared caches and is not this app's to use); with no `max-age`,
  /// `expires` less `date`. `no-cache` means fresh for no time at all. A
  /// response that says nothing about caching is fresh for no time.
  static TileLifetime? from(
    StreamedKeep keep,
    Map<String, String> headers,
    DateTime now,
  ) {
    if (keep == StreamedKeep.never) return null;
    final h = {for (final e in headers.entries) e.key.toLowerCase(): e.value};
    final directives = <String, String?>{};
    for (final part in (h['cache-control'] ?? '').split(',')) {
      final p = part.trim().toLowerCase();
      if (p.isEmpty) continue;
      final eq = p.indexOf('=');
      if (eq < 0) {
        directives[p] = null;
      } else {
        directives[p.substring(0, eq).trim()] =
            p.substring(eq + 1).trim().replaceAll('"', '');
      }
    }
    if (directives.containsKey('no-store')) return null;

    var fresh = Duration.zero;
    final maxAge = int.tryParse(directives['max-age'] ?? '');
    if (directives.containsKey('no-cache')) {
      fresh = Duration.zero;
    } else if (maxAge != null) {
      final age = int.tryParse(h['age'] ?? '') ?? 0;
      fresh = Duration(seconds: maxAge - age);
    } else if (h['expires'] != null) {
      try {
        final expires = HttpDate.parse(h['expires']!);
        final date = h['date'] == null ? now : HttpDate.parse(h['date']!);
        fresh = expires.difference(date);
      } on FormatException {
        // An unreadable date (RFC 9111: "already expired").
        fresh = Duration.zero;
      } on HttpException {
        fresh = Duration.zero;
      }
    }
    if (fresh.isNegative) fresh = Duration.zero;
    final freshUntil = now.add(fresh);

    switch (keep) {
      case StreamedKeep.never:
        return null;
      case StreamedKeep.byHeaders:
        if (fresh == Duration.zero) return null;
        return TileLifetime(freshUntil: freshUntil, keepUntil: freshUntil);
      case StreamedKeep.publicDomain:
        return TileLifetime(
          freshUntil: freshUntil,
          keepUntil: now.add(StreamedTileCache.publicDomainKeep),
        );
    }
  }
}

/// A tile read from [StreamedTileCache].
@immutable
class KeptTile {
  const KeptTile(this.bytes, {required this.fresh});

  final Uint8List bytes;

  /// Whether its headers still call it fresh, so a connected map draws it
  /// with no new request.
  final bool fresh;
}

/// **Online map tiles kept on the disk for a while** (task 11.355) — USGS's
/// and Esri's, each for as long as its provider allows ([StreamedKeep]).
///
/// **Not a saved area, and kept apart from them on purpose.** It lives in
/// the system's cache folder (`streamed_tiles/` under
/// `getApplicationCacheDirectory`), not with the saved maps under
/// `tiles/` ([TileCache]), so:
/// - the downloader never reads or writes it, and no saved area counts it;
/// - it is not in a device backup (iOS and macOS leave the cache folder out),
///   and nothing the app exports reaches it;
/// - the system may empty it when the device is short of space, which loses
///   nothing that matters.
///
/// What it does: a connected map draws a fresh kept tile with no request
/// (fewer requests to Esri), and a map with no connection draws a kept tile
/// that has not run out, outside saved areas too; where there is none, the
/// gray edge stays. **At most [maxBytes]; the oldest go first.** Expired
/// tiles are never drawn; they are deleted when next asked for, and at every
/// launch ([tidy]). Emptied by *Delete all tiles* on Offline Data.
///
/// Each file is the tile with a 20-byte head: `TTS1`, then when it stops
/// being fresh and when it must be gone, in milliseconds since 1970.
class StreamedTileCache {
  StreamedTileCache._();

  static final StreamedTileCache instance = StreamedTileCache._();

  /// The most the cache holds (the task's figure). About 15,000 tiles at
  /// the 20 KB a USGS or Esri imagery tile measured on 2026-12-06.
  static const int maxBytes = 300 * 1024 * 1024;

  /// How long a [StreamedKeep.publicDomain] tile may be kept.
  static const Duration publicDomainKeep = Duration(days: 30);

  /// **Off in every widget test** (`test/flutter_test_config.dart`), so the
  /// hundreds of screen tests draw their maps exactly as before. Tests of the
  /// cache turn it on.
  @visibleForTesting
  static bool debugDisabled = false;

  /// The clock, so a test can let a tile run out.
  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  /// The cap, so a test can fill it with a few tiles.
  @visibleForTesting
  int capBytes = maxBytes;

  static const _magic = [0x54, 0x54, 0x53, 0x31]; // "TTS1"
  static const _headBytes = 20;

  /// Bytes held, once known; kept up to date as tiles are written.
  int? _total;
  Future<void>? _trimming;

  /// Forget what was counted, after a test changes the folder underneath.
  @visibleForTesting
  void debugReset() {
    _total = null;
    _trimming = null;
    clock = DateTime.now;
    capBytes = maxBytes;
  }

  static Future<Directory> rootDir() async {
    final cache = await getApplicationCacheDirectory();
    return Directory('${cache.path}/streamed_tiles');
  }

  static Future<File> _file(String sourceId, int z, int x, int y) async {
    final root = await rootDir();
    return File('${root.path}/$sourceId/$z/$x/$y.tile');
  }

  /// The kept tile for [source] at ([z], [x], [y]), or null when there is
  /// none, it cannot be read, or it has run out (then it is deleted).
  Future<KeptTile?> read(TileSource source, int z, int x, int y) async {
    if (debugDisabled || source.keepOnDisk == StreamedKeep.never) return null;
    try {
      final file = await _file(source.id, z, x, y);
      if (!await file.exists()) return null;
      final all = await file.readAsBytes();
      final head = _readHead(all);
      final now = clock();
      if (head == null || !now.isBefore(head.keepUntil)) {
        await _delete(file);
        return null;
      }
      return KeptTile(
        Uint8List.sublistView(all, _headBytes),
        fresh: now.isBefore(head.freshUntil),
      );
    } on FileSystemException {
      return null;
    }
  }

  /// Keeps [bytes] for [source] at ([z], [x], [y]) as long as [headers]
  /// allow; keeps nothing when they allow nothing. Never throws: a tile that
  /// could not be kept is only a tile that will be asked for again.
  Future<void> write(
    TileSource source,
    int z,
    int x,
    int y,
    Uint8List bytes,
    Map<String, String> headers,
  ) async {
    if (debugDisabled) return;
    final lifetime = TileLifetime.from(source.keepOnDisk, headers, clock());
    if (lifetime == null) return;
    try {
      final file = await _file(source.id, z, x, y);
      await file.parent.create(recursive: true);
      final head = ByteData(_headBytes);
      for (var i = 0; i < 4; i++) {
        head.setUint8(i, _magic[i]);
      }
      head.setInt64(4, lifetime.freshUntil.millisecondsSinceEpoch);
      head.setInt64(12, lifetime.keepUntil.millisecondsSinceEpoch);
      final before = await file.exists() ? await file.length() : 0;
      // Written whole beside it, then moved into place, so a reader never
      // finds half a tile.
      final temp = File('${file.path}.part');
      await temp.writeAsBytes(
        [...head.buffer.asUint8List(), ...bytes],
        flush: true,
      );
      await temp.rename(file.path);
      _total ??= await _measure();
      _total = _total! + _headBytes + bytes.length - before;
      if (_total! > capBytes) await _trim();
    } on FileSystemException {
      // Out of space, or the folder went away under us: nothing kept.
    }
  }

  /// Bytes on the disk, every source or one.
  Future<int> sizeBytes({String? sourceId}) async {
    final root = await rootDir();
    final dir = sourceId == null ? root : Directory('${root.path}/$sourceId');
    return _sumFiles(dir);
  }

  /// Deletes every kept tile, or one source's.
  Future<void> clear({String? sourceId}) async {
    final root = await rootDir();
    final dir = sourceId == null ? root : Directory('${root.path}/$sourceId');
    if (await dir.exists()) await dir.delete(recursive: true);
    _total = null;
  }

  /// **At every launch:** deletes the tiles of any source the app may no
  /// longer keep (one whose [TileSource.keepOnDisk] is now
  /// [StreamedKeep.never], or that this build does not have), every tile that
  /// has run out, and the oldest past [capBytes].
  Future<void> tidy({List<TileSource> sources = TileSources.streamed}) async {
    if (debugDisabled) return;
    final root = await rootDir();
    if (!await root.exists()) return;
    final kept = {
      for (final s in sources)
        if (s.keepOnDisk != StreamedKeep.never) s.id,
    };
    await for (final entity in root.list(followLinks: false)) {
      final name = entity.uri.pathSegments.where((p) => p.isNotEmpty).last;
      if (!kept.contains(name)) await entity.delete(recursive: true);
    }
    _total = null;
    await _trim(dropExpiredOnly: true);
    if ((_total ?? 0) > capBytes) await _trim();
  }

  /// Deletes run-out tiles, then (unless [dropExpiredOnly]) the oldest
  /// until the cache is at nine tenths of its cap, so it is not trimmed
  /// again with the next tile.
  Future<void> _trim({bool dropExpiredOnly = false}) {
    return _trimming ??= () async {
      try {
        final root = await rootDir();
        if (!await root.exists()) {
          _total = 0;
          return;
        }
        final now = clock();
        final files = <({File file, int size, DateTime modified})>[];
        var total = 0;
        await for (final e in root.list(recursive: true, followLinks: false)) {
          if (e is! File) continue;
          final stat = await e.stat();
          if (e.path.endsWith('.tile')) {
            final head = await _readHeadOf(e);
            if (head == null || !now.isBefore(head.keepUntil)) {
              await _delete(e);
              continue;
            }
          }
          files.add((file: e, size: stat.size, modified: stat.modified));
          total += stat.size;
        }
        if (!dropExpiredOnly && total > capBytes) {
          files.sort((a, b) => a.modified.compareTo(b.modified));
          final target = capBytes * 9 ~/ 10;
          for (final f in files) {
            if (total <= target) break;
            await _delete(f.file);
            total -= f.size;
          }
        }
        _total = total;
      } on FileSystemException {
        _total = null;
      } finally {
        _trimming = null;
      }
    }();
  }

  Future<int> _measure() async => _sumFiles(await rootDir());

  static Future<int> _sumFiles(Directory dir) async {
    if (!await dir.exists()) return 0;
    var total = 0;
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is File) total += await e.length();
    }
    return total;
  }

  static Future<void> _delete(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      // Already gone.
    }
  }

  static Future<TileLifetime?> _readHeadOf(File file) async {
    try {
      final raf = await file.open();
      try {
        return _readHead(await raf.read(_headBytes));
      } finally {
        await raf.close();
      }
    } on FileSystemException {
      return null;
    }
  }

  static TileLifetime? _readHead(Uint8List bytes) {
    if (bytes.length < _headBytes) return null;
    for (var i = 0; i < 4; i++) {
      if (bytes[i] != _magic[i]) return null;
    }
    final data = ByteData.sublistView(bytes, 0, _headBytes);
    return TileLifetime(
      freshUntil: DateTime.fromMillisecondsSinceEpoch(data.getInt64(4)),
      keepUntil: DateTime.fromMillisecondsSinceEpoch(data.getInt64(12)),
    );
  }
}
