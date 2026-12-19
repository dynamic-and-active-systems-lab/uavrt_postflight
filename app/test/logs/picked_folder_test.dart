// Picking a folder of logs, and on Android reading it through Android's
// document access rather than as a file path (the SIYI bug of 2026-12-18:
// a picked folder of pulse logs looked empty without "All files access").
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uavrt_field_review/core/theme/app_theme.dart';
import 'package:uavrt_field_review/features/logs/flight_folder.dart';
import 'package:uavrt_field_review/features/logs/flights_screen.dart';
import 'package:uavrt_field_review/features/logs/log_sources.dart';

import 'flights_test.dart' show makeSession;

const channel = DeviceLogSources.pickedFolderChannel;
final tree = Uri.parse('content://com.android.externalstorage.documents/'
    'tree/1A2B-3C4D%3AHERELINK_LOGS');

class ThrowingSources extends LogSources {
  @override
  Future<Directory?> pickFolder() async =>
      throw const PickedFolderException('Android would not let the app read '
          'that folder (test).');
  @override
  Future<bool> allFilesAccess({bool ask = false}) async => false;
  @override
  Future<Directory?> removableDriveLogs() async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory tmp;
  final calls = <MethodCall>[];

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('uavrt_picked_');
    calls.clear();
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('cancelling the picker gives null, and nothing is read', () async {
    final s = DeviceLogSources(pick: () async => null, android: true);
    messenger.setMockMethodCallHandler(channel, (c) async {
      calls.add(c);
      return null;
    });
    expect(await s.pickFolder(), isNull);
    expect(calls, isEmpty);
  });

  test('on Android a picked folder is copied through document access',
      () async {
    final copy = Directory('${tmp.path}/cache/picked/ab12/HERELINK_LOGS')
      ..createSync(recursive: true);
    messenger.setMockMethodCallHandler(channel, (c) async {
      calls.add(c);
      return copy.path;
    });
    final s = DeviceLogSources(pick: () async => tree, android: true);
    final got = await s.pickFolder();
    expect(got!.path, copy.path);
    expect(calls.single.method, 'copyLogs');
    expect(calls.single.arguments, {'uri': '$tree'});
    // Never as a file path: the path the URI names is not touched.
    await s.donePicking(got);
    expect(Directory('${tmp.path}/cache/picked/ab12').existsSync(), isFalse);
  });

  test('a folder Android will not read says so', () async {
    messenger.setMockMethodCallHandler(channel, (c) async {
      throw PlatformException(code: 'read_failed', message: 'SecurityException');
    });
    final s = DeviceLogSources(pick: () async => tree, android: true);
    expect(
      s.pickFolder,
      throwsA(isA<PickedFolderException>().having((e) => e.message, 'message',
          contains('would not let the app read that folder'))),
    );
  });

  test('on iOS a picked folder is copied out while access is granted',
      () async {
    // Files gives a security-scoped file URL; AppDelegate.swift copies the
    // logs out between start and stop of access (security-scoped).
    final picked = Uri.directory('/private/var/mobile/Library/Mobile Documents/'
        'com~apple~CloudDocs/HERELINK_LOGS');
    final copy = Directory('${tmp.path}/tmp/picked/cd34/HERELINK_LOGS')
      ..createSync(recursive: true);
    messenger.setMockMethodCallHandler(channel, (c) async {
      calls.add(c);
      return copy.path;
    });
    final s = DeviceLogSources(pick: () async => picked, android: false, ios: true);
    final got = await s.pickFolder();
    expect(got!.path, copy.path);
    expect(calls.single.method, 'copyLogs');
    expect(calls.single.arguments, {'uri': '$picked'});
    await s.donePicking(got);
    expect(Directory('${tmp.path}/tmp/picked/cd34').existsSync(), isFalse);
  });

  test('on the Mac a picked folder is read where it is, and kept', () async {
    final d = makeSession(tmp, 'HERELINK_LOGS');
    final s = DeviceLogSources(pick: () async => Uri.directory(d.path),
        android: false, ios: false);
    final got = await s.pickFolder();
    expect(got!.path.replaceAll(RegExp(r'/$'), ''), d.path);
    await s.donePicking(got);
    expect(d.existsSync(), isTrue);
  });

  testWidgets('the Flights screen says why a picked folder could not be read',
      (tester) async {
    final lib = FlightLibrary(baseDirectory: Directory('${tmp.path}/app'));
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light(),
      home: FlightsScreen(library: lib, sources: ThrowingSources()),
    ));
    await tester.runAsync(() async {
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    await tester.tap(find.byKey(const ValueKey('flights-open-folder')));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('would not let the app read'), findsOneWidget);
  });
}
