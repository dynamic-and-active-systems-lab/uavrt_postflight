// The redesigned selection on the map: a folder opens its newest log, the
// log strip steps through the folder, the Bearings screen makes a set that
// the map then draws and estimates from, single files come in as their own
// group, and a new bearing for the active set is asked about. On the
// simulated fixed-transmitter session (simulated near NAU, Flagstaff).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uavrt_field_review/features/bearings/bearing_sets.dart';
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
  late BearingSetStore storeBefore;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('uavrt_flow_');
    before = LogSources.instance;
    storeBefore = BearingSetStore.instance;
    BearingSetStore.instance = BearingSetStore(baseDirectory: Directory('${tmp.path}/sets'));
  });
  tearDown(() {
    LogSources.instance = before;
    BearingSetStore.instance = storeBefore;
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

    // No set yet: the session's bearings, as before.
    expect(find.textContaining('No bearing set'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('set-strip-edit')));
    await tester.pumpAndSettle();
    expect(find.text('Bearings'), findsOneWidget);
    for (final row in find.byType(CheckboxListTile).evaluate().toList()) {
      await tester.tap(find.byWidget(row.widget));
      await tester.pump();
    }
    final footer = tester.widget<Text>(find.byKey(const ValueKey('bearings-footer'))).data!;
    expect(footer, contains('2 bearings in "Tag 2, '));
    expect(footer, contains('estimate 35.18173'));
    await tester.tap(find.byKey(const ValueKey('bearings-show')));
    await tester.pumpAndSettle();
    await settle(tester, 10);
    expect(find.textContaining('· 2 bearings · 1 session'), findsOneWidget);
    expect(find.byKey(const ValueKey('bearing-rays')), findsOneWidget);

    // Kept on disk.
    final saved = await tester.runAsync(() => BearingSetStore.instance.load());
    expect(saved!.active!.keys.length, 2);

    // Flights marks the rotations whose bearings are in the set.
    await tester.tap(find.byTooltip('Flights'));
    await settle(tester);
    expect(find.byKey(const ValueKey('flights-in-set-Rotation-1.csv')), findsOneWidget);
    expect(find.byKey(const ValueKey('flights-in-set-Rotation-2.csv')), findsOneWidget);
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

  testWidgets('a new bearing for the active set is asked about once', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1100, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    LogSources.instance = _Sources(_stage(tmp));
    await openFolder(tester);
    // A set holding one of the session's two bearings.
    final all = await tester.runAsync(() async => BearingCatalog.load(await FlightLibrary().list()));
    final s = BearingSetState();
    s.sets.add(BearingSet(id: 'set-1', name: 'Fixed', tag: 2, keys: [all!.first.key.id]));
    s.activeId = 'set-1';
    await tester.runAsync(() => BearingSetStore.instance.save(s));

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(const FieldReviewApp());
    await settle(tester);
    expect(find.byKey(const ValueKey('new-bearing-prompt')), findsOneWidget);
    expect(find.text('1 new bearing for tag 2'), findsOneWidget);
    expect(find.byKey(const ValueKey('pending-bearings')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('new-bearing-add')));
    await settle(tester, 10);
    expect(find.byKey(const ValueKey('new-bearing-prompt')), findsNothing);
    final saved = await tester.runAsync(() => BearingSetStore.instance.load());
    expect(saved!.active!.keys.length, 2);
    expect(saved.unasked(all), isEmpty);
  });
}
