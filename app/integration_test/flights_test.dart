// On-device check of opening flights, run on the Mac with both keys:
//
//   flutter test integration_test/flights_test.dart -d macos \
//     --dart-define-from-file=<PRIVATE/keys>/esri_key-uavrt_postflight.json \
//     --dart-define-from-file=<PRIVATE/keys>/maptiler_key-uavrt_postflight.json
//
// Before it runs, put real log folders in the app's own temporary folder,
// `~/Library/Containers/edu.nau.uavrtFieldReview/Data/tmp/picked/` (the
// sandboxed app can read nothing else that nobody picked). Real logs are
// read there and never copied into the repository; the pictures go to the
// app's own temporary folder, outside the repository too. The test hands
// that folder to the Flights screen in place of the system's folder picker,
// which a test cannot click; from there on it is the app's own path: find
// the log folders, copy them in, read every pulse log, list them, open one,
// draw it. It prints what it found and writes pictures to the app's
// temporary folder.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uavrt_field_review/core/theme/app_theme.dart';
import 'package:uavrt_field_review/features/logs/flight_folder.dart';
import 'package:uavrt_field_review/features/logs/log_root.dart';
import 'package:uavrt_field_review/features/logs/log_sources.dart';
import 'package:uavrt_field_review/features/map/screens/field_map_screen.dart';

final _shot = GlobalKey();

class _PickedFolder extends LogSources {
  _PickedFolder(this.folder);
  final Directory folder;
  @override
  Future<Directory?> pickFolder() async => folder;
  @override
  Future<bool> allFilesAccess({bool ask = false}) async => true;
  @override
  Future<Directory?> removableDriveLogs() async => null;
}

Future<void> _wait(WidgetTester tester, Duration d) async {
  final end = DateTime.now().add(d);
  while (DateTime.now().isBefore(end)) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump();
  }
}

Future<void> _picture(WidgetTester tester, String name) async {
  await tester.runAsync(() async {
    final boundary =
        _shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final path = '${(await getTemporaryDirectory()).path}/$name.png';
    await File(path).writeAsBytes(png!.buffer.asUint8List());
    debugPrint('PICTURE $path');
  });
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('pick a real folder of logs, list it, open a flight',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 760));
    // In the sandbox HOME is the app's container, `.../Data`.
    final picked = Directory('${Platform.environment['HOME']}/tmp/picked');
    expect(picked.existsSync(), isTrue, reason: 'stage logs in ${picked.path}');
    LogSources.instance = _PickedFolder(picked);
    // The tests run inside the real app's container: keep their flights
    // apart from the person's, and put the person's log folder back after.
    FlightLibrary.defaultBase =
        Directory('${Platform.environment['HOME']}/tmp/test-flight-library');
    final savedRoot = await LogRootStore.load();
    addTearDown(() => LogRootStore.save(savedRoot));
    final library = FlightLibrary();
    for (final f in await library.list()) {
      await library.delete(f);
    }
    // No log folder from another test: only the folder picked here.
    await LogRootStore.save(null);
    LogRootSync.instance = LogRootSync();

    await tester.pumpWidget(RepaintBoundary(
      key: _shot,
      child: MaterialApp(
        theme: AppTheme.light(),
        debugShowCheckedModeBanner: false,
        home: const FieldMapScreen(),
      ),
    ));
    await _wait(tester, const Duration(seconds: 2));
    await tester.tap(find.byTooltip('Flights'));
    await _wait(tester, const Duration(seconds: 1));
    await tester.tap(find.byKey(const ValueKey('flights-open-folder')));
    await _wait(tester, const Duration(seconds: 6));

    final copied = await library.list();
    for (final f in copied) {
      final files = f.directory.listSync().map((e) => e.path.split('/').last);
      debugPrint('COPIED ${f.name}: ${files.length} files: '
          '${(files.toList()..sort()).join(', ')}');
      for (final log in f.pulseLogs) {
        final s = PulseLogSummary.of(log);
        debugPrint('  LOG ${s.name}: '
            '${s.error ?? '${s.read!.records.length} pulses, tags '
                '${s.perTag.map((k, v) => MapEntry(k, '${v.all}/${v.confirmed}'))}'
                '${s.read!.note == null ? '' : ', note: ${s.read!.note}'}'}');
      }
    }
    expect(copied, isNotEmpty);
    await _picture(tester, 'flights_list');

    // The first log that opens (a row with a chevron).
    await tester.tap(find
        .ancestor(
            of: find.byIcon(Icons.chevron_right),
            matching: find.byType(ListTile))
        .first);
    await _wait(tester, const Duration(seconds: 8));
    expect(find.byKey(const ValueKey('flight-tag-pill')), findsOneWidget);
    await _picture(tester, 'flight_on_map');

    await tester.tap(find.byKey(const ValueKey('flight-tag-pill')));
    await _wait(tester, const Duration(seconds: 1));
    await _picture(tester, 'flight_tag_sheet');
    // The last tag in the sheet.
    final tags = find.byWidgetPredicate((w) =>
        w is RadioListTile<int> && (w.key as ValueKey?)?.value is String);
    final last = tester.widget<RadioListTile<int>>(tags.last);
    await tester.tap(tags.last);
    await tester.tap(find.byKey(const ValueKey('flight-sheet-done')));
    await _wait(tester, const Duration(seconds: 3));
    expect(find.text('Tag ${last.value}'), findsOneWidget);
    await _picture(tester, 'flight_other_tag');

    // With on-board bearings in the session's telemetry log: the Layers
    // sheet and an estimate.
    if (find.byTooltip('Layers').evaluate().isNotEmpty) {
      await tester.tap(find.byTooltip('Layers'));
      await _wait(tester, const Duration(seconds: 1));
      await _picture(tester, 'layers_sheet');
      final estimate = find.byKey(const ValueKey('estimate-position'));
      if (tester.widget<FilledButton>(estimate).onPressed != null) {
        await tester.ensureVisible(estimate);
        await _wait(tester, const Duration(seconds: 1));
        await tester.tap(estimate);
        await _wait(tester, const Duration(seconds: 4));
        await _picture(tester, 'position_estimate');
      } else {
        Navigator.of(tester.element(estimate)).pop();
        await _wait(tester, const Duration(seconds: 1));
      }
    }
  });
}
