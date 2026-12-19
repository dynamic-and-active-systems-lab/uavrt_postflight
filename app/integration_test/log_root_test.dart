// On-Mac check of the log folder (Michael, 2026-12-19: pick it once, then
// new flights come in by themselves): set it through the app's own
// security-scoped bookmark, add a session folder while Flights is open and
// another while the app is in the background, and open the newest with one
// tap. Made-up logs near NAU, written by the test in the app's container.
//
//   flutter test integration_test/log_root_test.dart -d macos \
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
import 'package:uavrt_field_review/features/logs/flights_screen.dart';
import 'package:uavrt_field_review/features/logs/log_root.dart';
import 'package:uavrt_field_review/features/map/screens/field_map_screen.dart';

final _shot = GlobalKey();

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


/// A made-up session folder near NAU: one pulse log of tag 5.
Directory _session(Directory logs, String stamp) {
  final d = Directory('${logs.path}/TagTracker-Session-$stamp')..createSync(recursive: true);
  final b = StringBuffer(
      '# 7, tag_id, frequency_hz, start_time_seconds, predict_next_start_seconds, snr, '
      'stft_score, group_seq_counter, group_ind, group_snr, noise_psd, detection_status, '
      'confirmed_status, latitude, longitude, altitude_rel, roll_deg, pitch_deg, yaw_deg, '
      'antenna_offset\n');
  for (var i = 0; i < 30; i++) {
    final lat = 35.1790 + (i ~/ 10) * 0.0004 + (i % 3) * 0.00003;
    final lon = -111.6540 + (i % 10) * 0.0004;
    b.writeln('7, 5, 150000000, ${1797660000 + 2 * i}.000000, ${1797660001 + 2 * i}.500000, '
        '${20 + i % 7}.5, 0.1, 0, 0, 0, 1e-10, 1, 1, $lat, $lon, 60.0, 0, 0, 0, 0');
  }
  File('${d.path}/Pulse-$stamp.csv').writeAsStringSync(b.toString());
  return d;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the log folder: set once, new flights come in by themselves',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 760));
    final home = Platform.environment['HOME'];
    final logs = Directory('$home/tmp/log-root-test/Logs');
    if (logs.existsSync()) logs.deleteSync(recursive: true);
    _session(logs, '2026-12-19-09-00-00-000');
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
    await LogRootStore.save(null);
    LogRootSync.instance = LogRootSync();
    // The folder picker, which a test cannot click; the bookmark is the
    // app's own (MainFlutterWindow.swift).
    LogRootAccess.instance = LogRootAccess(pick: () async => Uri.directory(logs.path));
    FlightsScreen.pollEvery = const Duration(seconds: 2);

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
    await tester.tap(find.byKey(const ValueKey('flights-log-folder-change')));
    await _wait(tester, const Duration(seconds: 3));
    final root = (await LogRootStore.load())!;
    debugPrint('LOG ROOT kind ${root.kind}, label ${root.label}');
    expect(root.kind, 'bookmark');
    expect(find.text('Log folder: Logs'), findsOneWidget);
    expect(find.textContaining('2026-12-19 09:00'), findsWidgets);

    // A flight lands while the list is open.
    _session(logs, '2026-12-19-10-30-00-000');
    await _wait(tester, const Duration(seconds: 5));
    expect(find.byKey(const ValueKey('flights-new-TagTracker-Session-2026-12-19-10-30-00-000')),
        findsOneWidget);
    await _picture(tester, 'flights_live');

    // Another lands while the app is in the background; it is there when
    // the app comes back.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    _session(logs, '2026-12-19-11-15-00-000');
    await _wait(tester, const Duration(seconds: 1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _wait(tester, const Duration(seconds: 3));
    expect(find.textContaining('Open newest flight · 2026-12-19 11:15'), findsOneWidget);
    await _picture(tester, 'flights_after_resume');

    // One tap.
    await tester.tap(find.byKey(const ValueKey('flights-open-newest')));
    await _wait(tester, const Duration(seconds: 5));
    expect(find.byKey(const ValueKey('flight-tag-pill')), findsOneWidget);
    expect(find.text('Tag 5'), findsOneWidget);
    await _picture(tester, 'newest_opened');
    FlightsScreen.pollEvery = const Duration(seconds: 10);
  });
}
