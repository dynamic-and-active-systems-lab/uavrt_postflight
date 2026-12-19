// The log folder: where TagTracker writes its session folders, set once and
// remembered, so new flights are picked up without opening folders again
// (Michael, 2026-12-19: "as soon as the drone lands I can jump over to this
// post-flight and select the new flight").
//
// How each platform keeps the right to read it between launches:
//   macOS, iOS  a security-scoped bookmark of the picked folder, resolved at
//               each launch (AppDelegate.swift, MainFlutterWindow.swift);
//   Android     a picked folder's tree permission, taken as persistable
//               (MainActivity.kt), read through document access; or the
//               removable drive's TagTracker/Logs read as a path with All
//               files access.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'flight_folder.dart';
import 'log_sources.dart';

/// What is remembered of the log folder.
class LogRoot {
  const LogRoot({required this.kind, required this.value, required this.label});

  /// `path` (a plain folder path), `bookmark` (macOS or iOS) or `tree`
  /// (an Android document tree URI).
  final String kind;
  final String value;

  /// The folder's name, for the screen.
  final String label;

  Map<String, Object?> toJson() => {'kind': kind, 'value': value, 'label': label};

  static LogRoot? fromJson(Object? j) {
    if (j is! Map) return null;
    final kind = j['kind'], value = j['value'], label = j['label'];
    if (kind is! String || value is! String || label is! String) return null;
    return LogRoot(kind: kind, value: value, label: label);
  }
}

/// The log folder could not be reached; [message] says why, for a person.
class LogRootException implements Exception {
  const LogRootException(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract final class LogRootStore {
  static const _key = 'log_root';

  static Future<LogRoot?> load() async {
    try {
      final s = (await SharedPreferences.getInstance()).getString(_key);
      return s == null ? null : LogRoot.fromJson(jsonDecode(s));
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(LogRoot? r) async {
    final prefs = await SharedPreferences.getInstance();
    if (r == null) {
      await prefs.remove(_key);
    } else {
      await prefs.setString(_key, jsonEncode(r.toJson()));
    }
  }
}

/// Picking the log folder and opening it again later.
class LogRootAccess {
  LogRootAccess({MethodChannel? channel, Future<Uri?> Function()? pick})
      : _channel = channel ?? DeviceLogSources.pickedFolderChannel,
        _pick = pick ??
            (() => FilePicker.pickDirectory(dialogTitle: 'Choose TagTracker\'s log folder'));

  /// Replaced in tests.
  static LogRootAccess instance = LogRootAccess();

  final MethodChannel _channel;
  final Future<Uri?> Function() _pick;

  static String _labelOf(String path) => Uri.decodeComponent(path)
      .split(RegExp(r'[/\\:]'))
      .where((p) => p.isNotEmpty)
      .last;

  /// Asks for the folder and returns how to reach it again; null when the
  /// person cancels.
  Future<LogRoot?> pick() async {
    final uri = await _pick();
    if (uri == null) return null;
    if (uri.scheme == 'content') {
      await _channel.invokeMethod<void>('persist', {'uri': '$uri'});
      return LogRoot(kind: 'tree', value: '$uri', label: _labelOf(uri.path));
    }
    final path = uri.toFilePath();
    if (Platform.isMacOS || Platform.isIOS) {
      try {
        final b = await _channel.invokeMethod<String>('bookmark', {'uri': '$uri'});
        if (b != null) return LogRoot(kind: 'bookmark', value: b, label: _labelOf(path));
      } on MissingPluginException {
        // No bookmarks here (a test); the path is used as it is.
      } on PlatformException {
        // Likewise.
      }
    }
    return LogRoot(kind: 'path', value: path, label: _labelOf(path));
  }

  /// The removable drive's TagTracker/Logs, as a path (Android).
  LogRoot removableDrive(Directory logs) =>
      LogRoot(kind: 'path', value: logs.path, label: 'TagTracker/Logs on the removable drive');

  /// The folder, readable now. Throws [LogRootException] when it is gone or
  /// the permission was withdrawn.
  Future<Directory> open(LogRoot r) async {
    switch (r.kind) {
      case 'path':
        final d = Directory(r.value);
        if (!d.existsSync()) {
          throw LogRootException('${r.label} is not there: the drive may have '
              'been removed or the folder moved.');
        }
        return d;
      case 'bookmark':
        try {
          final path = await _channel.invokeMethod<String>('resolve', {'bookmark': r.value});
          if (path == null) throw const LogRootException('The log folder could not be found.');
          final d = Directory(path);
          if (!d.existsSync()) {
            throw LogRootException('${r.label} is not there any more.');
          }
          return d;
        } on PlatformException catch (e) {
          throw LogRootException('The app may no longer read ${r.label} '
              '(${e.message ?? e.code}). Choose it again with Change.');
        }
      case 'tree':
        try {
          final path = await _channel.invokeMethod<String>('copyLogs', {'uri': r.value});
          if (path == null) throw const LogRootException('Android returned no folder.');
          return Directory(path);
        } on PlatformException catch (e) {
          throw LogRootException('The app may no longer read ${r.label} '
              '(${e.message ?? e.code}). Choose it again with Change.');
        }
      default:
        throw LogRootException('Unknown kind of log folder: ${r.kind}.');
    }
  }
}

/// Brings the app's flights up to date from the log folder: when the app
/// starts, when it comes back to the front, and while Flights is open.
class LogRootSync extends ChangeNotifier {
  LogRootSync({this.libraryOverride, this.accessOverride, this.inline = false});

  /// Copy on this isolate instead of another (tests, where the fake clock
  /// cannot wait on a second isolate).
  final bool inline;

  static LogRootSync instance = LogRootSync();

  /// Replaced in tests.
  final FlightLibrary? libraryOverride;
  final LogRootAccess? accessOverride;
  FlightLibrary get library => libraryOverride ?? FlightLibrary();
  LogRootAccess get access => accessOverride ?? LogRootAccess.instance;

  LogRoot? root;

  /// Where the log folder is on disk, once opened (macOS, iOS and a plain
  /// path); null for an Android document tree, which has no path.
  String? rootPath;
  bool loaded = false;
  bool syncing = false;
  String? problem;
  DateTime? lastChecked;

  /// Folders copied in since the app started, for the NEW mark.
  final Set<String> fresh = {};

  Future<void> load() async {
    if (loaded) return;
    root = await LogRootStore.load();
    loaded = true;
    notifyListeners();
  }

  Future<void> setRoot(LogRoot? r) async {
    root = r;
    loaded = true;
    problem = null;
    await LogRootStore.save(r);
    notifyListeners();
    if (r != null) await sync();
  }

  Future<void>? _running;

  /// One pass; a call while one runs waits for it.
  Future<void> sync() {
    return _running ??= _sync().whenComplete(() => _running = null);
  }

  Future<void> _sync() async {
    await load();
    final r = root;
    if (r == null) return;
    syncing = true;
    notifyListeners();
    try {
      final dir = await access.open(r);
      rootPath = r.kind == 'tree' ? null : dir.path;
      final into = await library.root();
      // Off the UI thread: a session's telemetry log can be tens of MB.
      final res = inline
          ? FlightLibrary.syncInto(dir, into)
          : await Isolate.run(() => FlightLibrary.syncInto(dir, into));
      fresh.addAll(res.added);
      fresh.addAll(res.updated);
      problem = null;
    } on LogRootException catch (e) {
      problem = e.message;
    } on FileSystemException catch (e) {
      problem = 'Could not read ${r.label}: ${e.message}.';
    } finally {
      syncing = false;
      lastChecked = DateTime.now();
      notifyListeners();
    }
  }
}
