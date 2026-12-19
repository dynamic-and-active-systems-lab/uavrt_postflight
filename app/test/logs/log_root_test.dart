// The log folder: remembered, reopened, and synced into the app's flights
// incrementally; the Flights list refreshing itself, marking new flights,
// opening the newest with one tap, and sorting. Made-up logs only.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uavrt_field_review/features/logs/flight_folder.dart';
import 'package:uavrt_field_review/features/logs/flights_screen.dart';
import 'package:uavrt_field_review/features/logs/log_root.dart';
import 'package:uavrt_field_review/features/logs/log_sources.dart';

import 'flights_test.dart' show FakeSources, makeSession;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('uavrt_root_');
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  group('incremental copy', () {
    test('a new folder, then nothing, then a new file, then a grown file', () async {
      final logs = Directory('${tmp.path}/Logs')..createSync();
      final lib = FlightLibrary(baseDirectory: Directory('${tmp.path}/app'));
      final s = makeSession(logs, 'TagTracker-Session-2026-12-19-10-00-00-000');

      var r = await lib.sync(logs);
      expect(r.added, ['TagTracker-Session-2026-12-19-10-00-00-000']);
      expect(r.updated, isEmpty);

      r = await lib.sync(logs);
      expect(r.added, isEmpty);
      expect(r.updated, isEmpty, reason: 'nothing changed, nothing copied');

      // The telemetry log TagTracker adds at disconnect.
      File('${s.path}/2026-12-19 09-58-00.tlog').writeAsBytesSync([1, 2, 3]);
      r = await lib.sync(logs);
      expect(r.updated, ['TagTracker-Session-2026-12-19-10-00-00-000']);
      final copy = (await lib.list()).single.directory;
      expect(File('${copy.path}/2026-12-19 09-58-00.tlog').existsSync(), isTrue);

      // A pulse log still being written.
      final pulse = File('${s.path}/Pulse-2025-11-21-11-08-41-149.csv');
      pulse.writeAsStringSync('${pulse.readAsStringSync()}\n', mode: FileMode.write);
      r = await lib.sync(logs);
      expect(r.updated, ['TagTracker-Session-2026-12-19-10-00-00-000']);
      expect(File('${copy.path}/Pulse-2025-11-21-11-08-41-149.csv').lengthSync(),
          pulse.lengthSync());

      // A second session.
      makeSession(logs, 'TagTracker-Session-2026-12-19-11-00-00-000');
      r = await lib.sync(logs);
      expect(r.added, ['TagTracker-Session-2026-12-19-11-00-00-000']);
    });
  });

  group('remembering the folder', () {
    const channel = DeviceLogSources.pickedFolderChannel;
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    setUp(calls.clear);
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('kept and read back', () async {
      const r = LogRoot(kind: 'bookmark', value: 'Ym9vaw==', label: 'Logs');
      await LogRootStore.save(r);
      final back = (await LogRootStore.load())!;
      expect((back.kind, back.value, back.label), (r.kind, r.value, r.label));
      await LogRootStore.save(null);
      expect(await LogRootStore.load(), isNull);
    });

    test('an Android folder keeps its permission and is read by the app', () async {
      messenger.setMockMethodCallHandler(channel, (c) async {
        calls.add(c);
        return c.method == 'copyLogs' ? tmp.path : null;
      });
      final tree = Uri.parse('content://com.android.externalstorage.documents/tree/'
          '1234-5678%3ATagTracker%2FLogs');
      final a = LogRootAccess(pick: () async => tree);
      final r = (await a.pick())!;
      expect(r.kind, 'tree');
      expect(r.label, 'Logs');
      expect(calls.single.method, 'persist');
      expect((await a.open(r)).path, tmp.path);
      expect(calls.last.method, 'copyLogs');
    });

    test('on macOS and iOS a bookmark, resolved at each open', () async {
      messenger.setMockMethodCallHandler(channel, (c) async {
        calls.add(c);
        if (c.method == 'bookmark') return 'Ym9vaw==';
        if (c.method == 'resolve') return tmp.path;
        return null;
      });
      final a = LogRootAccess(pick: () async => Uri.directory(tmp.path));
      final r = (await a.pick())!;
      if (Platform.isMacOS) {
        expect(r.kind, 'bookmark');
        expect((await a.open(r)).path, tmp.path);
        expect(calls.map((c) => c.method), ['bookmark', 'resolve']);
      } else {
        expect(r.kind, 'path');
      }
    });

    test('a removed drive or a withdrawn permission says so', () async {
      final a = LogRootAccess(pick: () async => null);
      await expectLater(
          a.open(const LogRoot(kind: 'path', value: '/nowhere/Logs', label: 'Logs')),
          throwsA(isA<LogRootException>()
              .having((e) => e.message, 'message', contains('drive may have been removed'))));
      messenger.setMockMethodCallHandler(channel, (c) async {
        throw PlatformException(code: 'bookmark_failed', message: 'stale');
      });
      await expectLater(
          a.open(const LogRoot(kind: 'bookmark', value: 'x', label: 'Logs')),
          throwsA(isA<LogRootException>()
              .having((e) => e.message, 'message', contains('Choose it again'))));
    });
  });

  testWidgets('Flights refreshes itself, marks new flights, opens the newest, sorts',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final logs = Directory('${tmp.path}/Logs')..createSync();
    makeSession(logs, 'TagTracker-Session-2026-12-19-09-00-00-000');
    final lib = FlightLibrary(baseDirectory: Directory('${tmp.path}/app'));
    final sync = LogRootSync(libraryOverride: lib, accessOverride: LogRootAccess(), inline: true);
    await tester.runAsync(() => sync.setRoot(
        LogRoot(kind: 'path', value: logs.path, label: 'Logs')));
    FlightsScreen.pollEvery = const Duration(milliseconds: 200);
    addTearDown(() => FlightsScreen.pollEvery = const Duration(seconds: 10));

    Object? opened;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            opened = await Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => FlightsScreen(
                    library: lib, sources: FakeSources(null), sync: sync)));
          },
          child: const Text('go'),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    // Let the page finish sliding in (the fake clock drives transitions).
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    // Real time for the file copies, fake time for the list's poll timer.
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
        await tester.pump(const Duration(milliseconds: 250));
      }
    }
    await settle();
    expect(find.text('Log folder: Logs'), findsOneWidget);
    expect(find.byKey(const ValueKey('flights-new-TagTracker-Session-2026-12-19-09-00-00-000')),
        findsOneWidget);

    // A flight lands while the list is open: it comes in by itself.
    await tester.runAsync(() async =>
        makeSession(logs, 'TagTracker-Session-2026-12-19-10-30-00-000'));
    await settle();
    expect(find.byKey(const ValueKey('flights-folder-TagTracker-Session-2026-12-19-10-30-00-000')),
        findsOneWidget);
    // Newest first: the new one above the older one.
    final newY = tester.getTopLeft(find.byKey(
        const ValueKey('flights-folder-TagTracker-Session-2026-12-19-10-30-00-000'))).dy;
    final oldY = tester.getTopLeft(find.byKey(
        const ValueKey('flights-folder-TagTracker-Session-2026-12-19-09-00-00-000'))).dy;
    expect(newY, lessThan(oldY));
    expect(find.textContaining('Open newest flight · 2026-12-19 10:30'), findsOneWidget);

    // Oldest first, from the sort menu, and kept.
    await tester.tap(find.byKey(const ValueKey('flights-sort')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const ValueKey('flights-sort-oldest')).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final newY2 = tester.getTopLeft(find.byKey(
        const ValueKey('flights-folder-TagTracker-Session-2026-12-19-10-30-00-000'))).dy;
    final oldY2 = tester.getTopLeft(find.byKey(
        const ValueKey('flights-folder-TagTracker-Session-2026-12-19-09-00-00-000'))).dy;
    expect(oldY2, lessThan(newY2));
    expect(await tester.runAsync(FlightSort.load), FlightSort.oldest);

    // One tap opens the newest flight.
    await tester.tap(find.byKey(const ValueKey('flights-open-newest')));
    await tester.pumpAndSettle();
    expect(opened, isA<OpenedFlight>());
    expect((opened! as OpenedFlight).folder.name, 'TagTracker-Session-2026-12-19-10-30-00-000');
  });
}
