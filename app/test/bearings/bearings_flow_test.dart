// The redesigned selection: a folder opens its newest log, the log strip
// steps through the folder, rotation files ticked in Flights are the
// bearings the map draws and estimates from (kept across restarts, cleared
// from the map), and single files come in as their own group. On the
// simulated fixed-transmitter session (simulated near NAU, Flagstaff).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uavrt_field_review/features/bearings/ticked_bearings.dart';
import 'package:uavrt_field_review/features/logs/flight_folder.dart';
import 'package:uavrt_field_review/features/logs/log_sources.dart';
import 'package:uavrt_field_review/main.dart';

const _session = 'TagTracker-Session-2026-12-18-21-35-28-615';

class _Sources extends LogSources {
  _Sources(this.folder, {this.files = const []});
  final Directory folder;
  final List<File> files;
  @override
  Future<Directory?> pickFolder() async => folder;
  @override
  Future<List<File>> pickFiles() async => files;
  @override
  Future<bool> allFilesAccess({bool ask = false}) async => true;
  @override
  Future<Directory?> removableDriveLogs() async => null;
}

Directory _stage(Directory tmp) {
  final d = Directory('${tmp.path}/$_session')..createSync();
  for (final f in Directory('test/fixtures/sim_session_fixed_tx').listSync().whereType<File>()) {
    if (f.path.endsWith('.expected.json')) continue;
    f.copySync('${d.path}/${f.uri.pathSegments.last}');
  }
  return d;
}

void main() {
  late Directory tmp;
  late LogSources before;
  late TickedBearingsStore storeBefore;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('uavrt_flow_');
    before = LogSources.instance;
    storeBefore = TickedBearingsStore.instance;
    TickedBearingsStore.instance = TickedBearingsStore(baseDirectory: Directory('${tmp.path}/ticks'));
  });
  tearDown(() {
    LogSources.instance = before;
    TickedBearingsStore.instance = storeBefore;
    tmp.deleteSync(recursive: true);
  });

  Future<void> settle(WidgetTester tester, [int n = 30]) => tester.runAsync(() async {
        for (var i = 0; i < n; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          await tester.pump();
        }
      });

  Future<void> openFolder(WidgetTester tester) async {
    await tester.pumpWidget(const FieldReviewApp());
    await tester.pump();
    await tester.tap(find.byTooltip('Flights'));
    await settle(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('flights-open-folder')));
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('a folder opens its newest log; the strip steps through the folder; '
      'the Bearings screen makes a set the map uses', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1100, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    LogSources.instance = _Sources(_stage(tmp));
    await openFolder(tester);

    // The folder row: counts, and one tap opens its newest pulse log.
    expect(find.textContaining('2 pulse logs · 2 rotations · 2 bearings'), findsOneWidget);
    expect(find.textContaining('Bearing 311.8°'), findsOneWidget);
    await tester.tap(find.text(_session));
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    String strip() => tester.widget<Text>(find.byKey(const ValueKey('log-strip-name'))).data!;
    String details() => tester.widget<Text>(find.byKey(const ValueKey('log-strip-details'))).data!;
    expect(strip(), 'Pulse-2026-12-18-21-42-35-083.csv');
    expect(details(), contains('2 of 4'));

    // < steps to the folder's other pulse log.
    await tester.tap(find.byKey(const ValueKey('log-strip-previous')));
    await settle(tester);
    expect(strip(), 'Pulse-2026-12-18-21-35-28-615.csv');
    expect(details(), contains('1 of 4'));

    // Nothing ticked: the session's bearings, as before; no chip.
    expect(find.byKey(const ValueKey('bearing-rays')), findsOneWidget);
    expect(find.byKey(const ValueKey('ticks-chip')), findsNothing);

    // Tick both rotations in Flights; the folder says so.
    await tester.tap(find.byTooltip('Flights'));
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byKey(const ValueKey('flights-tick-$_session/Rotation-1.csv')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('flights-tick-$_session/Rotation-2.csv')));
    await tester.pump();
    expect(find.textContaining('2 of 2 bearings ticked'), findsOneWidget);
    expect(find.textContaining('combined on the map'), findsNWidgets(2));
    // Back to the map: the chip, and the estimate from the ticked bearings.
    await tester.pageBack();
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('2 bearings ticked'), findsOneWidget);
    expect(find.byKey(const ValueKey('bearing-rays')), findsOneWidget);
    await tester.tap(find.byTooltip('Layers'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('estimate-position')));
    await tester.tap(find.byKey(const ValueKey('estimate-position')));
    await tester.pumpAndSettle();
    expect(find.textContaining('35.181731, -111.656704'), findsOneWidget);

    // Kept on disk; a ticked bearing whose session is gone is reported.
    final saved = await tester.runAsync(() => TickedBearingsStore.instance.load());
    expect(saved!.keys.length, 2);
    saved.keys.add('TagTracker-Session-2026-12-17-09-00-00-000|2|1797500000000');
    await tester.runAsync(() => TickedBearingsStore.instance.save(saved));
    await tester.tap(find.byTooltip('Flights'));
    await settle(tester);
    await tester.pageBack();
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('3 bearings ticked · 1 ticked bearing missing'), findsOneWidget);

    // Clear: back to the session's bearings.
    await tester.tap(find.byKey(const ValueKey('ticks-chip-clear')));
    await settle(tester, 10);
    expect(find.byKey(const ValueKey('ticks-chip')), findsNothing);
    final cleared = await tester.runAsync(() => TickedBearingsStore.instance.load());
    expect(cleared!.keys, isEmpty);
  });

  testWidgets('single files come in as their own group', (tester) async {
    final src = _stage(tmp);
    LogSources.instance = _Sources(src, files: [
      File('${src.path}/Pulse-2026-12-18-21-35-28-615.csv'),
      File('${src.path}/Pulse-2026-12-18-21-35-28-615.json'),
      File('${src.path}/notes.txt'),
    ]);
    await tester.pumpWidget(const FieldReviewApp());
    await tester.pump();
    await tester.tap(find.byTooltip('Flights'));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('flights-open-files')));
    await settle(tester);
    expect(find.textContaining(FlightLibrary.singleFilesPrefix), findsWidgets);
    expect(find.textContaining('Copied 1 log into'), findsWidgets);
  });

  testWidgets('every ticked bearing draws its rose, from any session', (tester) async {
    // Two sessions (the simulated one, copied under a later name), one
    // folder picked above them: Michael's case, two bearings from each.
    const later = 'TagTracker-Session-2026-12-18-23-10-00-000';
    final parent = Directory('${tmp.path}/Logs')..createSync();
    final a = _stage(parent);
    final b = Directory('${parent.path}/$later')..createSync();
    for (final f in a.listSync().whereType<File>()) {
      f.copySync('${b.path}/${f.uri.pathSegments.last}');
    }
    await tester.binding.setSurfaceSize(const Size(1100, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    LogSources.instance = _Sources(parent);
    await openFolder(tester);
    // Open the earlier session: its rotations are the roses before ticking.
    await tester.tap(find.text(_session));
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));

    int petals() {
      final layer = find.byKey(const ValueKey('pulse-roses'));
      if (layer.evaluate().isEmpty) return 0;
      return (tester.widget(layer) as PolygonLayer).polygons.length;
    }

    // Nothing ticked: the open session's two rotations.
    final open = petals();
    expect(open, greaterThan(0));

    // Tick both rotations in both sessions.
    await tester.tap(find.byTooltip('Flights'));
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    for (final folder in [later, _session]) {
      // Bring the folder into view first: the list builds what is on screen.
      await tester.ensureVisible(find.byKey(ValueKey('flights-caret-$folder')));
      await tester.pump();
      final r1 = find.byKey(ValueKey('flights-tick-$folder/Rotation-1.csv'));
      if (r1.evaluate().isEmpty) {
        await tester.tap(find.byKey(ValueKey('flights-caret-$folder')));
        await tester.pump(const Duration(milliseconds: 500));
      }
      for (final r in ['Rotation-1.csv', 'Rotation-2.csv']) {
        final box = find.byKey(ValueKey('flights-tick-$folder/$r'));
        await tester.ensureVisible(box);
        await tester.tap(box);
        await tester.pump();
      }
    }
    await tester.pageBack();
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('4 bearings ticked'), findsOneWidget);
    // Four roses: the other session's two as well as the open one's.
    expect(petals(), 2 * open);
  });
}
