// Where a Google Earth export goes: on macOS a save dialog, on Android and
// iOS the system share sheet (to Google Earth, Drive, mail, Files...).
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'kmz.dart';

/// The KMZ built off the UI thread. Top level, so the isolate gets only
/// the content.
Future<Uint8List> buildKmzOffThread(KmzContent c) => Isolate.run(() => buildKmz(c));

class KmzSaver {
  /// Replaced in tests.
  static KmzSaver instance = KmzSaver();

  /// Saves or shares [bytes] as [fileName]. Returns where it went, for the
  /// message, or null when the person cancelled.
  Future<String?> save(Uint8List bytes, String fileName, {Rect? origin}) async {
    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      final uri = await FilePicker.saveFile(
        fileName: fileName,
        bytes: bytes,
        mimeType: 'application/vnd.google-earth.kmz',
        dialogTitle: 'Save for Google Earth',
      );
      return uri?.toFilePath();
    }
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$fileName');
    await file.writeAsBytes(bytes);
    final r = await SharePlus.instance.share(ShareParams(
      files: [XFile(file.path, mimeType: 'application/vnd.google-earth.kmz')],
      sharePositionOrigin: origin,
    ));
    return r.status == ShareResultStatus.dismissed ? null : 'the share sheet';
  }
}
