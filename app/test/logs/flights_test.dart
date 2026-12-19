// The flight folders, the copy into the app, the Android folder paths, the
// flight's map layers, and the Flights screen.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uavrt_field_review/core/theme/app_theme.dart';
import 'package:uavrt_field_review/features/logs/flight_folder.dart';
import 'package:uavrt_field_review/features/logs/flight_layers.dart';
import 'package:uavrt_field_review/features/logs/flights_screen.dart';
import 'package:uavrt_field_review/features/logs/log_sources.dart';

const fixtures = 'test/fixtures/pulse_logs';

/// A folder of real logs, laid out as TagTracker writes a session.
Directory makeSession(Directory parent, String name) {
  final d = Directory('${parent.path}/$name')..createSync(recursive: true);
  // Made-up logs (test/fixtures/pulse_logs), in a session's file names.
  File('$fixtures/position_x_21.csv')
      .copySync('${d.path}/Pulse-2025-11-21-11-08-41-149.csv');
  File('$fixtures/Rotation-1.csv').copySync('${d.path}/Rotation-1.csv');
  File('${d.path}/Pulse-2025-11-21-11-08-41-149.json')
      .writeAsStringSync('{"sidecar_version": 1, "start_utc": "x"}');
  File('${d.path}/notes.kmz').writeAsStringSync('not copied');
  return d;
}

class FakeSources extends LogSources {
  FakeSources(this.folder);
  final Directory? folder;
  @override
  Future<Directory?> pickFolder() async => folder;
  @override
  Future<bool> allFilesAccess({bool ask = false}) async => true;
  @override
  Future<Directory?> removableDriveLogs() async => null;
}

void main() {
  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('uavrt_flights_');
    addTearDown(() => tmp.deleteSync(recursive: true));
  });

  group('flight folders', () {
    test('a TagTracker-Session folder: its time, logs and sidecar', () {
      final d = makeSession(tmp, 'TagTracker-Session-2025-11-21-11-08-41-149');
      final f = FlightFolder(d);
      expect(f.folderTime, DateTime(2025, 11, 21, 11, 8, 41, 149));
      expect(f.pulseLogs.length, 1);
      expect(f.rotationLogs.length, 1);
      expect(FlightFolder.logTime(f.pulseLogs.single),
          DateTime(2025, 11, 21, 11, 8, 41, 149));
      expect(FlightFolder.sidecarOf(f.pulseLogs.single)!['sidecar_version'], 1);
    });

    test('an older folder named by a bare timestamp, and one with any name', () {
      expect(
          FlightFolder(makeSession(tmp, '2026-10-13-04-20-25-790')).folderTime,
          DateTime(2026, 10, 13, 4, 20, 25, 790));
      expect(FlightFolder(makeSession(tmp, 'HERELINK_LOGS')).folderTime, isNull);
    });

    test('picking a folder of sessions finds each session in it', () {
      final logs = Directory('${tmp.path}/TagTracker/Logs');
      makeSession(logs, 'TagTracker-Session-2026-12-01-10-00-00-000');
      makeSession(logs, 'TagTracker-Session-2026-12-02-10-00-00-000');
      Directory('${logs.path}/Logs-Detector-2026-12-01').createSync();
      expect(FlightLibrary.findLogFolders(logs).length, 2);
      expect(FlightLibrary.findLogFolders(Directory('${tmp.path}/TagTracker')),
          isEmpty);
    });

    test('a log folder with loose logs of its own still finds its sessions',
        () {
      // Michael's TagTracker Daily/Logs, 2026-12-19: older Pulse- files sit
      // loose beside the TagTracker-Session folders, and the sessions were
      // never found because the folder itself "held logs".
      final logs = Directory('${tmp.path}/TagTracker Daily/Logs')..createSync(recursive: true);
      File('$fixtures/position_x_21.csv')
          .copySync('${logs.path}/Pulse-2026-11-24-14-18-31-987.csv');
      makeSession(logs, 'TagTracker-Session-2026-12-18-21-35-28-615');
      makeSession(logs, 'TagTracker-Session-2026-12-18-20-49-31-251');
      final found = FlightLibrary.findLogFolders(logs).map((d) => d.path).toList();
      expect(found, [
        logs.path,
        '${logs.path}/TagTracker-Session-2026-12-18-20-49-31-251',
        '${logs.path}/TagTracker-Session-2026-12-18-21-35-28-615',
      ]);
    });
  });

  group('copying into the app', () {
    test('copies the logs only, and copies over the same folder again',
        () async {
      final lib = FlightLibrary(baseDirectory: Directory('${tmp.path}/app'));
      final src = makeSession(tmp, 'TagTracker-Session-2025-11-21-11-08-41-149');
      final copy = await lib.import(src);
      final names = copy.directory.listSync().map((e) => e.path.split('/').last).toSet();
      expect(names, {
        'Pulse-2025-11-21-11-08-41-149.csv',
        'Pulse-2025-11-21-11-08-41-149.json',
        'Rotation-1.csv',
        FlightLibrary.sourceFile,
      });
      // Still readable after the original is gone.
      src.deleteSync(recursive: true);
      expect(PulseLogSummary.of(copy.pulseLogs.single).read!.records.length, 29);
      final again = makeSession(tmp, 'TagTracker-Session-2025-11-21-11-08-41-149');
      expect((await lib.import(again)).directory.path, copy.directory.path);
      expect((await lib.list()).length, 1);
    });

    test('a different folder of the same name gets a number', () async {
      final lib = FlightLibrary(baseDirectory: Directory('${tmp.path}/app'));
      await lib.import(makeSession(Directory('${tmp.path}/a'), 'Logs'));
      final second = await lib.import(makeSession(Directory('${tmp.path}/b'), 'Logs'));
      expect(second.name, 'Logs (2)');
    });

    test('removing touches only the app\'s copy', () async {
      final lib = FlightLibrary(baseDirectory: Directory('${tmp.path}/app'));
      final src = makeSession(tmp, 'Logs');
      final copy = await lib.import(src);
      await lib.delete(copy);
      expect(copy.directory.existsSync(), isFalse);
      expect(src.existsSync(), isTrue);
      expect(() => lib.delete(FlightFolder(src)), throwsArgumentError);
    });
  });

  group('the flight on the map', () {
    OpenedFlight opened() {
      final d = makeSession(tmp, 'HERELINK_LOGS');
      final f = FlightFolder(d);
      return OpenedFlight(folder: f, log: PulseLogSummary.of(f.pulseLogs.single));
    }

    test('the track is every pulse; the pulses are one tag\'s', () {
      final flight = opened();
      final tag = FlightView.defaultTag(flight.read);
      final view = FlightView(flight: flight, tag: tag);
      expect(view.track.length, flight.read.records.length);
      expect(view.pulses.every((r) => r.tagId.round() == tag && r.confirmed),
          isTrue);
      final all = view.copyWith(confirmedOnly: false);
      expect(all.pulses.length,
          flight.read.records.where((r) => r.tagId.round() == tag).length);
      // The default tag is the one with the most pulses.
      final counts = <int, int>{};
      for (final r in flight.read.records) {
        counts[r.tagId.round()] = (counts[r.tagId.round()] ?? 0) + 1;
      }
      expect(counts[tag], counts.values.reduce((a, b) => a > b ? a : b));
    });

    test('colors run from the weakest to the strongest pulse', () {
      const range = (min: 10.0, max: 30.0);
      expect(snrColor(10, range), const Color(0xFF440154));
      expect(snrColor(30, range), const Color(0xFFFDE725));
      expect(snrColor(-5, range), snrColor(10, range));
    });
  });

  testWidgets('Flights: open a folder, see its log, open it', (tester) async {
    final lib = FlightLibrary(baseDirectory: Directory('${tmp.path}/app'));
    final src = makeSession(tmp, 'TagTracker-Session-2025-11-21-11-08-41-149');
    OpenedFlight? got;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light(),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              got = await Navigator.of(context).push<OpenedFlight>(
                MaterialPageRoute(
                  builder: (_) =>
                      FlightsScreen(library: lib, sources: FakeSources(src)),
                ),
              );
            },
            child: const Text('go'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.runAsync(() async {
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('No flights yet'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('flights-open-folder')));
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    // Folders and files by their names on disk; the time after.
    expect(find.text('TagTracker-Session-2025-11-21-11-08-41-149'), findsOneWidget);
    expect(find.textContaining('2025-11-21 11:08 · 1 pulse log'), findsOneWidget);
    expect(find.text('Pulse-2025-11-21-11-08-41-149.csv'), findsOneWidget);
    expect(find.text('Rotation-1.csv'), findsOneWidget);
    expect(find.textContaining('29 pulses'), findsOneWidget);
    // The folder's caret closes it, and the choice is kept.
    await tester.tap(find.byKey(const ValueKey(
        'flights-caret-TagTracker-Session-2025-11-21-11-08-41-149')));
    await tester.pump();
    expect(find.text('Pulse-2025-11-21-11-08-41-149.csv'), findsNothing);
    await tester.tap(find.byKey(const ValueKey(
        'flights-caret-TagTracker-Session-2025-11-21-11-08-41-149')));
    await tester.pump();
    await tester.tap(find.text('Pulse-2025-11-21-11-08-41-149.csv'));
    await tester.pumpAndSettle();
    expect(got, isNotNull);
    expect(got!.read.records.length, 29);
  });
}
