// On-Mac pictures of the file-selection redesign (2026-12-20): Flights,
// the map's log and set strips, and the Bearings screen, on the simulated
// fixed-transmitter session (simulated near NAU, Flagstaff). Stage first:
//   .../Data/tmp/picked-sets/TagTracker-Session-2026-12-18-21-35-28-615/
//       (test/fixtures/sim_session_fixed_tx without its .expected.json files)
//
//   flutter test integration_test/bearing_sets_test.dart -d macos \
//     --dart-define-from-file=<PRIVATE/keys>/esri_key-uavrt_postflight.json \
//     --dart-define-from-file=<PRIVATE/keys>/maptiler_key-uavrt_postflight.json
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

  testWidgets('file selection and bearing sets, on the simulated session',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1100, 800));
    final home = Platform.environment['HOME'];
    FlightLibrary.defaultBase = Directory('$home/tmp/test-flight-library');
    final savedRoot = await LogRootStore.load();
    addTearDown(() => LogRootStore.save(savedRoot));
    await LogRootStore.save(null);
    LogRootSync.instance = LogRootSync();
    final library = FlightLibrary();
    for (final f in await library.list()) {
      await library.delete(f);
    }
    final sets = File('$home/tmp/test-flight-library/bearing_sets.json');
    if (sets.existsSync()) sets.deleteSync();
    // The simulated fixed-transmitter session, staged by the test runner in
    // the app's container (see the header).
    final picked = Directory('$home/tmp/picked-sets');
    expect(picked.existsSync(), isTrue, reason: 'stage logs in ${picked.path}');
    LogSources.instance = _PickedFolder(picked);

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
    await _wait(tester, const Duration(seconds: 4));
    await _picture(tester, 'sets_flights');
    await tester.tap(find.text('TagTracker-Session-2026-12-18-21-35-28-615'));
    await _wait(tester, const Duration(seconds: 5));
    await _picture(tester, 'sets_map_no_set');

    await tester.tap(find.byKey(const ValueKey('set-strip-edit')));
    await _wait(tester, const Duration(seconds: 2));
    for (final row in find.byType(CheckboxListTile).evaluate().toList()) {
      await tester.tap(find.byWidget(row.widget));
      await tester.pump();
    }
    await _wait(tester, const Duration(seconds: 1));
    await _picture(tester, 'sets_bearings_screen');
    await tester.tap(find.byKey(const ValueKey('bearings-show')));
    await _wait(tester, const Duration(seconds: 4));
    await _picture(tester, 'sets_map_with_set');

    // A phone held upright.
    await tester.binding.setSurfaceSize(const Size(390, 844));
    await _wait(tester, const Duration(seconds: 2));
    await _picture(tester, 'sets_map_phone');
    await tester.binding.setSurfaceSize(const Size(1100, 800));
  });
}
