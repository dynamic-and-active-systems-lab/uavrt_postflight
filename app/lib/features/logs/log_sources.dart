import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

/// Where logs come from: a folder the person picks, on every platform, and
/// on Android also TagTracker's folder on the first removable drive.
///
/// **TagTracker's rule, matched here** (handoff section 4): QGroundControl
/// decides once, when TagTracker starts, to save under the top level of the
/// first removable drive Android lists, when "All files access" is granted
/// and a removable drive is in. So its logs are at
/// `<drive>/TagTracker/Logs/`. Nothing here is specific to the SIYI.
abstract class LogSources {
  /// Asks the person for a folder. Null when they cancel (on Android, the
  /// system back button or gesture: Android's folder picker shows no Cancel
  /// button of its own). Throws [PickedFolderException] when the folder was
  /// chosen but could not be read.
  Future<Directory?> pickFolder();

  /// "Open single files…": the files picked, readable by the app (the
  /// pickers copy them in where the platform needs it). Empty when the
  /// person cancels.
  Future<List<File>> pickFiles() async {
    try {
      // file_picker 13 picks several files at once.
      final r = await FilePicker.pickFiles(
        dialogTitle: 'Choose pulse or rotation logs',
        type: FileType.any,
      );
      return [
        for (final f in r)
          if (f.path != null) File(f.path!),
      ];
    } on PlatformException catch (e) {
      throw PickedFolderException('The file picker failed: ${e.message ?? e.code}');
    }
  }

  /// Called once the folder [pickFolder] returned has been copied into the
  /// app, so a temporary copy can be removed.
  Future<void> donePicking(Directory picked) async {}

  /// Android only: whether "All files access" is granted, asking for it
  /// (Android opens its own settings page) when [ask] is true.
  Future<bool> allFilesAccess({bool ask = false});

  /// Android only: `<first removable drive>/TagTracker/Logs`, or null when
  /// there is no removable drive or no such folder on it.
  Future<Directory?> removableDriveLogs();

  static LogSources instance = DeviceLogSources();
}

class DeviceLogSources extends LogSources {
  DeviceLogSources({
    Future<Uri?> Function()? pick,
    MethodChannel? channel,
    bool? android,
    bool? ios,
  })  : _pick = pick ??
            (() => FilePicker.pickDirectory(
                  dialogTitle: 'Choose a folder of TagTracker logs',
                )),
        _channel = channel ?? pickedFolderChannel,
        _android = android ?? Platform.isAndroid,
        _ios = ios ?? Platform.isIOS;

  final Future<Uri?> Function() _pick;
  final MethodChannel _channel;
  final bool _android;
  final bool _ios;

  /// The app's channel to its native folder code (MainActivity.kt,
  /// AppDelegate.swift, MainFlutterWindow.swift).
  static const pickedFolderChannel =
      MethodChannel('edu.nau.uavrt_field_review/picked_folder');

  /// **On Android a picked folder is read through Android's document access**
  /// (MainActivity.kt), never as a file path. The picker gives a
  /// `content://` tree URI; until 2026-12-18 this app turned that into a path
  /// and listed it, and Android 11 and later hide another app's CSV files
  /// from that listing unless "All files access" is granted, so a folder full
  /// of pulse logs looked empty on the SIYI. Read through the URI the picker
  /// granted, it works with or without that permission, on any device, in
  /// Downloads as on a removable drive. The logs are copied to the app's
  /// cache first, and [donePicking] removes that copy.
  @override
  Future<Directory?> pickFolder() async {
    final Uri? uri;
    try {
      uri = await _pick();
    } on PlatformException catch (e) {
      throw PickedFolderException(
          'The folder picker failed: ${e.message ?? e.code}');
    }
    if (uri == null) return null;
    // On iOS a folder from Files (iCloud Drive, On My iPhone, a USB drive)
    // is security-scoped: it can be read only between
    // startAccessingSecurityScopedResource and stop, so AppDelegate.swift
    // copies its logs out in that window, as Android does through its
    // document access.
    if (_ios && uri.scheme == 'file') {
      try {
        final path =
            await _channel.invokeMethod<String>('copyLogs', {'uri': '$uri'});
        if (path == null) {
          throw const PickedFolderException('iOS returned no folder.');
        }
        return Directory(path);
      } on PlatformException catch (e) {
        throw PickedFolderException(
            'iOS would not let the app read that folder '
            '(${e.message ?? e.code}).');
      }
    }
    if (uri.scheme == 'file') return Directory(uri.toFilePath());
    if (!_android || uri.scheme != 'content') {
      throw PickedFolderException('This kind of folder cannot be read: $uri');
    }
    try {
      final path =
          await _channel.invokeMethod<String>('copyLogs', {'uri': '$uri'});
      if (path == null) {
        throw const PickedFolderException('Android returned no folder.');
      }
      return Directory(path);
    } on PlatformException catch (e) {
      throw PickedFolderException(
          'Android would not let the app read that folder '
          '(${e.message ?? e.code}).');
    }
  }

  @override
  Future<void> donePicking(Directory picked) async {
    // Only the app's own temporary copy, never a folder picked on a Mac.
    if ((_android && picked.path.contains('/cache/picked/')) ||
        (_ios && picked.path.contains('/tmp/picked/'))) {
      try {
        await picked.parent.delete(recursive: true);
      } on FileSystemException {
        // Left for Android to clear with the rest of the cache.
      }
    }
  }

  @override
  Future<bool> allFilesAccess({bool ask = false}) async {
    if (!Platform.isAndroid) return true;
    final status = await Permission.manageExternalStorage.status;
    if (status.isGranted || !ask) return status.isGranted;
    return (await Permission.manageExternalStorage.request()).isGranted;
  }

  @override
  Future<Directory?> removableDriveLogs() async {
    if (!Platform.isAndroid) return null;
    final dirs = await getExternalStorageDirectories() ?? const [];
    // One app folder per volume, `<volume>/Android/data/<app>/files`; the
    // first is the built-in storage, the rest removable drives, in the order
    // Android lists them.
    final volumes = [
      for (final d in dirs)
        if (d.path.contains('/Android/'))
          d.path.substring(0, d.path.indexOf('/Android/')),
    ];
    for (final v in volumes.skip(1)) {
      final logs = Directory('$v/TagTracker/Logs');
      if (logs.existsSync()) return logs;
      return null; // TagTracker uses the first removable drive only.
    }
    return null;
  }
}

/// A folder was chosen but could not be read; [message] says why.
class PickedFolderException implements Exception {
  const PickedFolderException(this.message);
  final String message;
  @override
  String toString() => message;
}
