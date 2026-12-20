// On-Mac pictures of the signal map, on the made-up flights in
// test/fixtures/surface (near NAU), run with both keys:
//
//   flutter test integration_test/signal_map_test.dart -d macos \
//     --dart-define-from-file=<PRIVATE/keys>/esri_key-uavrt_postflight.json \
//     --dart-define-from-file=<PRIVATE/keys>/maptiler_key-uavrt_postflight.json
//
// Stage them first in the app's own temporary folder (the sandboxed app
// reads nothing else), one session folder each:
//   .../Data/tmp/picked-signal/TagTracker-Session-2026-12-19-10-00-00-000/
//       Pulse-2026-12-19-10-00-00-000.csv   (one_lobe.csv)
//   .../Data/tmp/picked-signal/TagTracker-Session-2026-12-19-11-00-00-000/
//       Pulse-2026-12-19-11-00-00-000.csv   (two_lobes.csv)
// The pictures go to the app's temporary folder.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:typed_data';

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:uavrt_field_review/core/theme/app_theme.dart';
import 'package:uavrt_field_review/features/analysis/kmz_save.dart';
import 'package:uavrt_field_review/features/logs/bearing_layers.dart';
import 'package:uavrt_field_review/features/logs/log_root.dart';
import 'package:uavrt_field_review/features/logs/pulse_log_reader.dart';
import 'package:uavrt_field_review/features/logs/flight_folder.dart';
import 'package:uavrt_field_review/features/logs/log_sources.dart';
import 'package:uavrt_field_review/features/map/screens/field_map_screen.dart';

final _shot = GlobalKey();

/// Writes the export to the app's temporary folder instead of a dialog.
class _TmpKmz extends KmzSaver {
  @override
  Future<String?> save(Uint8List bytes, String fileName, {Rect? origin}) async {
    final f = File('${(await getTemporaryDirectory()).path}/$fileName');
    await f.writeAsBytes(bytes);
    debugPrint('KMZ ${f.path}');
    return f.path;
  }
}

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

  testWidgets('the signal map on made-up flights', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 760));
    final picked = Directory('${Platform.environment['HOME']}/tmp/picked-signal');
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
    // No ticked bearings from another test.
    final ticks = File('${Platform.environment['HOME']}/tmp/test-flight-library/ticked_bearings.json');
    if (ticks.existsSync()) ticks.deleteSync();
    // No log folder from another test: only the folders picked here.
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
    Future<void> open(String log, String folder) async {
      await tester.tap(find.byTooltip('Flights'));
      await _wait(tester, const Duration(seconds: 1));
      if (find.text(log).evaluate().isEmpty) {
        await tester.tap(find.byKey(const ValueKey('flights-open-folder')));
        await _wait(tester, const Duration(seconds: 4));
      }
      // Folders other than the newest start closed: open this one.
      if (find.text(log).evaluate().isEmpty) {
        final caret = find.byKey(ValueKey('flights-caret-$folder'));
        await tester.scrollUntilVisible(caret, 200,
            scrollable: find.descendant(
                of: find.byKey(const ValueKey('flights-list')),
                matching: find.byType(Scrollable)));
        await tester.tap(caret);
        await tester.pump();
      }
      await tester.scrollUntilVisible(find.text(log), 200,
          scrollable: find.descendant(
              of: find.byKey(const ValueKey('flights-list')),
              matching: find.byType(Scrollable)));
      await tester.tap(find.text(log));
      await _wait(tester, const Duration(seconds: 6));
    }

    Future<void> sheet() async {
      if (find.byKey(const ValueKey('signal-panel')).evaluate().isEmpty) {
        await tester.tap(find.byTooltip('Signal map'));
      }
      await _wait(tester, const Duration(seconds: 1));
    }

    Future<void> closeSheet() async {
      if (find.byKey(const ValueKey('signal-panel')).evaluate().isNotEmpty) {
        await tester.tap(find.byKey(const ValueKey('signal-panel-close')));
      }
      await _wait(tester, const Duration(seconds: 1));
    }

    await open('Pulse-2026-12-19-10-00-00-000.csv', 'TagTracker-Session-2026-12-19-10-00-00-000');
    await sheet();
    await tester.tap(find.byKey(const ValueKey('signal-map-show')));
    await _wait(tester, const Duration(seconds: 2));
    await _picture(tester, 'signal_panel');
    await closeSheet();
    await _picture(tester, 'signal_map');
    await tester.tap(find.byKey(const ValueKey('strongest-signal')),
        warnIfMissed: false);
    await _wait(tester, const Duration(seconds: 1));
    await _picture(tester, 'signal_card');
    await tester.tap(find.byTooltip('Close'));
    await sheet();
    await tester.tap(find.byKey(const ValueKey('cruise-only')));
    await _wait(tester, const Duration(seconds: 2));
    await _picture(tester, 'signal_cruise_panel');
    // The panel at the SIYI's 1920 x 1200 landscape (1280 x 800 points at
    // its 1.5 density), a phone held upright, and a small Mac window.
    for (final size in const [Size(1280, 800), Size(390, 844), Size(1000, 760)]) {
      await tester.binding.setSurfaceSize(size);
      await _wait(tester, const Duration(seconds: 2));
      await _picture(tester, 'panel_${size.width.round()}x${size.height.round()}');
    }
    await tester.binding.setSurfaceSize(const Size(1000, 760));
    await closeSheet();
    await _picture(tester, 'signal_cruise');

    await open('Pulse-2026-12-19-11-00-00-000.csv', 'TagTracker-Session-2026-12-19-11-00-00-000');
    await _wait(tester, const Duration(seconds: 2));
    await tester.tap(find.byKey(const ValueKey('strongest-signal')),
        warnIfMissed: false);
    await _wait(tester, const Duration(seconds: 1));
    await _picture(tester, 'signal_two_lobes');
    await tester.tap(find.byTooltip('Close'));

    // Color by time: the pulses and the map, with its legend.
    Future<void> colorBy(String name) async {
      await tester.tap(find.byTooltip('Layers'));
      await _wait(tester, const Duration(seconds: 1));
      await tester.tap(find.byKey(ValueKey('color-by-$name')));
      await tester.pump();
      Navigator.of(tester.element(find.byKey(const ValueKey('layers-sheet')))).pop();
      await _wait(tester, const Duration(seconds: 3));
    }

    await tester.tap(find.byTooltip('Local x, y metres'));
    await _wait(tester, const Duration(seconds: 2));
    await _picture(tester, 'metres_view');
    await tester.tap(find.byTooltip('Back to the map'));
    await _wait(tester, const Duration(seconds: 1));

    await colorBy('time');
    await _picture(tester, 'color_by_time');
    await colorBy('snr');

    // The surface-slope bearing, switched on in Layers, and its card.
    await tester.tap(find.byTooltip('Layers'));
    await _wait(tester, const Duration(seconds: 1));
    await tester.ensureVisible(find.byKey(const ValueKey('layer-slope')));
    await tester.tap(find.byKey(const ValueKey('layer-slope')));
    await tester.pump();
    Navigator.of(tester.element(find.byKey(const ValueKey('layers-sheet')))).pop();
    await _wait(tester, const Duration(seconds: 3));
    await tester.tap(find.descendant(
        of: find.byKey(const ValueKey('surface-slope-origin')),
        matching: find.byType(GestureDetector)), warnIfMissed: false);
    await _wait(tester, const Duration(seconds: 1));
    await _picture(tester, 'slope_bearing');
    await tester.tap(find.byTooltip('Close'));

    // The Google Earth export, to the app's temporary folder.
    KmzSaver.instance = _TmpKmz();
    await sheet();
    await tester.ensureVisible(find.byKey(const ValueKey('export-kmz')));
    await tester.tap(find.byKey(const ValueKey('export-kmz')));
    await _wait(tester, const Duration(seconds: 3));
    await _picture(tester, 'export_panel');
    await closeSheet();

    // The simulated session: tap its second rotation's pulse rose.
    await open('Pulse-2026-12-18-21-42-35-083.csv', 'TagTracker-Session-2026-12-18-21-35-28-615');
    await _wait(tester, const Duration(seconds: 2));
    final camera = MapCamera.of(
        tester.element(find.byKey(const ValueKey('pulse-roses'))));
    final rot = Directory('${picked.path}/TagTracker-Session-2026-12-18-21-35-28-615')
        .listSync()
        .whereType<File>()
        .firstWhere((f) => f.path.endsWith('Rotation-2.csv'));
    final rose = PulseRose.of(PulseLogReader.readBytes(rot.readAsBytesSync()).records)!;
    final at = camera.latLngToScreenOffset(
        LatLng(rose.center.latitude + 0.0002, rose.center.longitude - 0.0002));
    final box = tester.renderObject(find.byKey(const ValueKey('main-map'))) as RenderBox;
    await tester.tapAt(box.localToGlobal(at));
    await _wait(tester, const Duration(seconds: 1));
    await _picture(tester, 'rotation_plot');
    Navigator.of(tester.element(find.byKey(const ValueKey('rotation-sheet')))).pop();
    await _wait(tester, const Duration(seconds: 1));

    // The simulator's transmitter as the known tag position, then the
    // estimate: the card says how far the estimate landed from it.
    // Long-press a spot: the point card, then the dialog, with the
    // transmitter's position pasted in.
    await tester.longPressAt(const Offset(500, 300));
    await _wait(tester, const Duration(seconds: 1));
    await _picture(tester, 'point_card');
    await tester.tap(find.byKey(const ValueKey('point-card-known-tag')));
    await _wait(tester, const Duration(seconds: 1));
    await tester.enterText(find.byKey(const ValueKey('known-tag-lat')),
        '35.181741, -111.656720');
    await _wait(tester, const Duration(seconds: 1));
    await _picture(tester, 'known_tag_dialog');
    await tester.tap(find.byKey(const ValueKey('known-tag-save')));
    await _wait(tester, const Duration(seconds: 1));
    await tester.tap(find.byTooltip('Layers'));
    await _wait(tester, const Duration(seconds: 1));
    await tester.ensureVisible(find.byKey(const ValueKey('estimate-position')));
    await tester.tap(find.byKey(const ValueKey('estimate-position')));
    await _wait(tester, const Duration(seconds: 3));
    await tester.tap(find.descendant(
        of: find.byKey(const ValueKey('known-tag')),
        matching: find.byType(GestureDetector)), warnIfMissed: false);
    await _wait(tester, const Duration(seconds: 1));
    await _picture(tester, 'known_tag');
    // Delete, so the next run starts with none.
    await tester.tap(find.byKey(const ValueKey('known-tag-delete')));
    await _wait(tester, const Duration(seconds: 1));
    await tester.tap(find.byKey(const ValueKey('known-tag-delete-confirm')));
    await _wait(tester, const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('known-tag')), findsNothing);
  });
}
