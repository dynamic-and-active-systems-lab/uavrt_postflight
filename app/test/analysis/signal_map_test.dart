// The signal map's pieces that have no Python counterpart (Cruise only,
// pulses sharing a position, the overlay picture) and the map screen flow.
// Every log here is made up, near NAU.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uavrt_field_review/features/analysis/kmz_save.dart';
import 'package:uavrt_field_review/features/analysis/png.dart';
import 'package:uavrt_field_review/features/analysis/surface.dart';
import 'package:uavrt_field_review/features/logs/log_sources.dart';
import 'package:uavrt_field_review/features/logs/pulse_log_reader.dart';
import 'package:uavrt_field_review/main.dart';

import '../logs/flights_test.dart' show FakeSources;

/// Keeps the KMZ instead of opening a dialog.
class _KeptKmz extends KmzSaver {
  Uint8List? bytes;
  String? name;
  @override
  Future<String?> save(Uint8List b, String n, {ui.Rect? origin}) async {
    bytes = b;
    name = n;
    return '/tmp/$n';
  }
}

void main() {
  group('Cruise only', () {
    test('keeps the time at the median altitude, plus or minus the band', () {
      // Climb at 4 m a sample to 60 m, hold, descend.
      final times = [for (var i = 0; i < 100; i++) 1000.0 + i];
      final alts = [
        for (var i = 0; i < 100; i++)
          [i * 4.0, (99 - i) * 4.0, 60.0].reduce((a, b) => a < b ? a : b),
      ];
      final w = cruiseWindow(times, alts, bandM: 5)!;
      expect(w.median, 60);
      expect(w.alt, (55.0, 65.0));
      // 56 m is the first sample inside the band (i = 14), and the last is
      // the mirror of it (i = 85).
      expect(w.time, (1014.0, 1085.0));
    });

    test('a wider band keeps more of the climb', () {
      final times = [for (var i = 0; i < 100; i++) i.toDouble()];
      final alts = [
        for (var i = 0; i < 100; i++)
          [i * 4.0, (99 - i) * 4.0, 60.0].reduce((a, b) => a < b ? a : b),
      ];
      expect(cruiseWindow(times, alts, bandM: 20)!.time, (10.0, 89.0));
    });

    test('nothing to go on gives nothing', () {
      expect(cruiseWindow([1, 2], [double.nan, 5]), isNull);
      expect(cruiseWindow([], []), isNull);
    });
  });

  test('pulses sharing a position become one point at their mean', () {
    // As python/analysis.py build_grid (decided 2026-12-19).
    final x = [0.0, 100.0, 0.0, 100.0, 50.0, 50.0];
    final y = [0.0, 0.0, 100.0, 100.0, 50.0, 50.0];
    final v = [1.0, 2.0, 3.0, 4.0, 20.0, 30.0];
    final g = buildGrid(x, y, v, 50)!;
    expect(g.at(1, 1), 25.0);
  });

  test('a selection bound excludes a pulse with no altitude', () {
    final r = PulseRecord([
      7, 4, 150e6, 1000, 1001.5, 20, 0, 0, 0, 0, 0, 1, 1, 35.18, -111.65, double.nan,
    ]);
    expect(const PulseSelection(tagId: 4).keeps(r), isTrue);
    expect(const PulseSelection(tagId: 4, altRange: (0, 100)).keeps(r), isFalse);
    expect(const PulseSelection(tagId: 4, timeRange: (1000, 1000)).keeps(r), isTrue);
  });

  test('the overlay picture decodes, north up, clear outside', () async {
    // 3 x 2: a red pixel top left, clear elsewhere.
    final rgba = Uint8List(3 * 2 * 4);
    rgba.setAll(0, [255, 0, 0, 255]);
    final png = encodePngRgba(3, 2, rgba);
    final codec = await ui.instantiateImageCodec(png);
    final frame = await codec.getNextFrame();
    expect((frame.image.width, frame.image.height), (3, 2));
    final px = (await frame.image.toByteData())!.buffer.asUint8List();
    expect(px.sublist(0, 4), [255, 0, 0, 255]);
    expect(px.sublist(4, 8), [0, 0, 0, 0]);
  });

  testWidgets('the Signal map sheet: show the map, Cruise only, the card',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final tmp = Directory.systemTemp.createTempSync('uavrt_signal_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final d = Directory('${tmp.path}/TagTracker-Session-2026-12-19-10-00-00-000')
      ..createSync();
    File('test/fixtures/surface/one_lobe.csv')
        .copySync('${d.path}/Pulse-2026-12-19-10-00-00-000.csv');
    final before = LogSources.instance;
    LogSources.instance = FakeSources(d);
    addTearDown(() => LogSources.instance = before);
    Future<void> settle() => tester.runAsync(() async {
          for (var i = 0; i < 40; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 25));
            await tester.pump();
          }
        });

    await tester.binding.setSurfaceSize(const Size(900, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const FieldReviewApp());
    await tester.pump();
    await tester.tap(find.byTooltip('Flights'));
    await settle();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('flights-open-folder')));
    await settle();
    await tester.tap(find.text('Pulse-2026-12-19-10-00-00-000.csv'));
    await tester.pumpAndSettle();
    await settle();
    expect(find.byKey(const ValueKey('signal-surface')), findsNothing);

    await tester.tap(find.byTooltip('Signal map'));
    await tester.pumpAndSettle();
    // 236 confirmed tag-42 pulses, less the one with no signal strength,
    // which is not drawn (the map's smoothing still uses it, as the
    // Python's does).
    expect(find.textContaining('235 of 235 pulses kept'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('signal-map-show')));
    await settle();
    await tester.pump();
    expect(find.byKey(const ValueKey('signal-surface')), findsOneWidget);
    expect(find.byKey(const ValueKey('strongest-signal')), findsOneWidget);

    // The settings menu: a fixed 5 m grid instead of the rule, kept.
    await tester.tap(find.byKey(const ValueKey('signal-panel-settings')));
    await tester.pumpAndSettle();
    expect(find.text('Smoothing: 6 pulses'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('map-settings-rule')));
    await tester.pump();
    expect(find.text('Grid spacing: 5 m'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('map-settings-done')));
    await tester.pumpAndSettle();
    await settle();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getDouble('map_grid_res'), 5);
    expect(prefs.getInt('map_smooth'), 6);
    expect(find.byKey(const ValueKey('signal-surface')), findsOneWidget);

    expect(find.byKey(const ValueKey('snr-range')), findsOneWidget);
    expect(find.textContaining('removes pulses'), findsWidgets);

    // Cruise only cuts the climb and the descent (the log climbs and
    // descends at 4 m a pulse to 60 m).
    await tester.tap(find.byKey(const ValueKey('cruise-only')));
    await settle();
    await tester.pump();
    final kept = tester
        .widget<Text>(find.byKey(const ValueKey('kept-count')))
        .textSpan!
        .toPlainText();
    final n = int.parse(RegExp(r'(\d+) of').firstMatch(kept)![1]!);
    expect(n, lessThan(235));
    expect(n, greaterThan(200));
    expect(find.textContaining('Cruise 60.0 m'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bounds-reset')));
    await settle();
    await tester.pump();
    expect(find.textContaining('235 of 235 pulses kept'), findsOneWidget);

    // Export for Google Earth: a zip holding doc.kml, the surface and the
    // pulses.
    final saved = _KeptKmz();
    final saverBefore = KmzSaver.instance;
    KmzSaver.instance = saved;
    addTearDown(() => KmzSaver.instance = saverBefore);
    await tester.ensureVisible(find.byKey(const ValueKey('export-kmz')));
    await tester.tap(find.byKey(const ValueKey('export-kmz')));
    await settle();
    await tester.pump();
    expect(saved.name, 'Pulse-2026-12-19-10-00-00-000_tag42.kmz');
    expect(saved.bytes!.sublist(0, 4), [0x50, 0x4B, 0x03, 0x04]);
    final text = String.fromCharCodes(saved.bytes!);
    expect(text, contains('doc.kml'));
    expect(text, contains('<GroundOverlay>'));
    expect(text, contains('Pulses (tag 42)'));
    expect(text, contains('Strongest signal (not the tag position)'));
    expect(find.textContaining('Saved to /tmp/'), findsOneWidget);

    // The panel leaves the map in view; close it, and tap the strongest
    // signal for its card.
    await tester.tap(find.byKey(const ValueKey('signal-panel-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('signal-panel')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('strongest-signal')),
        warnIfMissed: false);
    await tester.pump();
    expect(find.byKey(const ValueKey('strongest-card')), findsOneWidget);
    expect(find.textContaining('Strongest signal · tag 42'), findsOneWidget);
    // Just where, and how strong against the rest: no explanations.
    expect(find.textContaining('dB above the median'), findsOneWidget);
    expect(find.textContaining('not where the tag is'), findsNothing);
    expect(find.textContaining('Showing'), findsNothing);

    // The local x, y metres view: the grid in place of the basemap, the
    // flight still drawn; and back.
    await tester.tap(find.byTooltip('Local x, y metres'));
    await tester.pump();
    expect(find.byKey(const ValueKey('metre-grid')), findsOneWidget);
    expect(find.byKey(const ValueKey('flight-pulses')), findsOneWidget);
    expect(find.text('0 m'), findsWidgets);
    await tester.tap(find.byTooltip('Back to the map'));
    await tester.pump();
    expect(find.byKey(const ValueKey('metre-grid')), findsNothing);

    // Color by altitude, from the Layers sheet: the legend says so, in
    // metres, and the map is the altitude surface.
    await tester.tap(find.byTooltip('Layers'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('color-by-altitude')));
    await tester.pump();
    Navigator.of(tester.element(find.byKey(const ValueKey('layers-sheet')))).pop();
    await tester.pumpAndSettle();
    await settle();
    await tester.pump();
    final legend = find.byKey(const ValueKey('flight-snr-legend'));
    expect(find.descendant(of: legend, matching: find.text('Altitude')), findsOneWidget);
    expect(find.descendant(of: legend, matching: find.text('60 m')), findsOneWidget);
    expect(find.byKey(const ValueKey('signal-surface')), findsOneWidget);
    // The strongest signal stays where the signal strength put it.
    expect(find.byKey(const ValueKey('strongest-signal')), findsOneWidget);

    // The surface-slope bearing: off until switched on in Layers.
    expect(find.byKey(const ValueKey('surface-slope-ray')), findsNothing);
    await tester.tap(find.byTooltip('Layers'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('layer-slope')));
    await tester.tap(find.byKey(const ValueKey('layer-slope')));
    await tester.pump();
    Navigator.of(tester.element(find.byKey(const ValueKey('layers-sheet')))).pop();
    await tester.pumpAndSettle();
    await settle();
    await tester.pump();
    expect(find.byKey(const ValueKey('surface-slope-ray')), findsOneWidget);
    await tester.tap(find.descendant(
        of: find.byKey(const ValueKey('surface-slope-origin')),
        matching: find.byType(GestureDetector)), warnIfMissed: false);
    await tester.pump();
    expect(find.textContaining('Surface-slope bearing (experimental) · tag 42'),
        findsOneWidget);
    expect(find.textContaining('Not an on-board bearing'), findsOneWidget);

    // A known tag position, from a long-pressed point: the card saves
    // nothing; its button asks, and only Save stores it.
    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    await tester.longPressAt(const Offset(300, 300));
    await tester.pump();
    expect(find.byKey(const ValueKey('point-card')), findsOneWidget);
    expect(find.byKey(const ValueKey('known-tag')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('point-card-known-tag')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('known-tag-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('known-tag-cancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('known-tag')), findsNothing,
        reason: 'Cancel saves nothing');
    await tester.tap(find.byKey(const ValueKey('point-card-known-tag')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('known-tag-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('known-tag')), findsOneWidget);
    expect(find.textContaining('Known tag position · tag 42'), findsOneWidget);
    expect(find.textContaining('From the strongest signal: '), findsOneWidget);
    // Delete asks once, then the marker is gone.
    await tester.tap(find.byKey(const ValueKey('known-tag-delete')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('known-tag-delete-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('known-tag-delete-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('known-tag')), findsNothing);
    expect(find.byKey(const ValueKey('known-tag-card')), findsNothing);
  });
}
