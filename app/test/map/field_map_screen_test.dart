import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uavrt_field_review/core/theme/app_theme.dart';
import 'package:uavrt_field_review/features/map/services/cached_tile_provider.dart';
import 'package:uavrt_field_review/features/map/services/esri_key.dart';
import 'package:uavrt_field_review/features/map/services/maptiler_key.dart';
import 'package:uavrt_field_review/features/map/services/tile_fetch_health.dart';
import 'package:uavrt_field_review/features/map/services/tile_sources.dart';
import 'package:uavrt_field_review/features/offline/screens/offline_maps_screen.dart';
import 'package:uavrt_field_review/features/logs/log_sources.dart';
import 'package:uavrt_field_review/main.dart';

import '../logs/flights_test.dart' show FakeSources, makeSession;

/// Lets tiles be asked for: they are asked a few frames in, and loading them
/// is real async work.
Future<void> settleTiles(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  // `flutter test` is never given either key, so these are keyless builds.
  setUpAll(() {
    expect(hasEsriKey, isFalse);
    expect(hasMapTilerKey, isFalse);
  });

  tearDown(() {
    StreamedTileProvider.debugNetworkDisabled = true;
    TileFetchHealth.instance.reset();
  });

  testWidgets('the main map has the map type switch and the Saved maps button',
      (tester) async {
    await tester.pumpWidget(const FieldReviewApp());
    await tester.pump();
    expect(find.text('Satellite'), findsWidgets);
    expect(find.text('Terrain'), findsWidgets);
    expect(find.byTooltip('Saved maps'), findsOneWidget);
  });

  testWidgets(
      'without the Esri key, Flagstaff gets USGS (TriTrack\'s rule) and says '
      'so in the credit', (tester) async {
    await tester.pumpWidget(const FieldReviewApp());
    await tester.pump();
    expect(find.text(TileSources.usgsImagery.shortAttribution!), findsOneWidget);
    await tester.tap(find.text('Terrain').last);
    await tester.pump();
    expect(find.text(TileSources.usgsTopo.shortAttribution!), findsOneWidget);
  });

  testWidgets('Saved maps says it is not set up without the MapTiler key',
      (tester) async {
    await tester.pumpWidget(const FieldReviewApp());
    await tester.pump();
    await tester.tap(find.byTooltip('Saved maps'));
    await tester.pumpAndSettle();
    expect(find.text('Saved maps'), findsOneWidget);
    expect(find.text(TileSources.notConfiguredMessage), findsOneWidget);
    final button = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Download an area'),
        matching: find.byWidgetPredicate((w) => w is FilledButton),
      ),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets(
      'outside the United States without the Esri key, the map says the '
      'online map is not set up', (tester) async {
    StreamedTileProvider.debugNetworkDisabled = false;
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light(),
      home: const OfflineMapsScreen(
        category: TileCategory.satellite,
        // Wellington, New Zealand: anywhere outside the United States.
        initialCenter: LatLng(-41.29, 174.78),
        initialZoom: 13,
      ),
    ));
    await settleTiles(tester);
    expect(find.text(TileSources.esriNotConfiguredMessage), findsOneWidget);
    expect(find.text('Powered by Esri'), findsOneWidget);
  });

  testWidgets('opening a flight puts the tag control and the pulses on the map',
      (tester) async {
    final tmp = Directory.systemTemp.createTempSync('uavrt_map_flight_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final src = makeSession(tmp, 'TagTracker-Session-2025-11-21-11-08-41-149');
    SharedPreferences.setMockInitialValues({});
    final before = LogSources.instance;
    LogSources.instance = FakeSources(src);
    addTearDown(() => LogSources.instance = before);

    Future<void> settle() => tester.runAsync(() async {
          for (var i = 0; i < 20; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
            await tester.pump();
          }
        });

    await tester.pumpWidget(const FieldReviewApp());
    await tester.pump();
    expect(find.byKey(const ValueKey('flight-tag-pill')), findsNothing);
    await tester.tap(find.byTooltip('Flights'));
    await settle();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('flights-open-folder')));
    await settle();
    await tester.tap(find.text('Pulse-2025-11-21-11-08-41-149.csv'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('flight-tag-pill')), findsOneWidget);
    expect(find.byKey(const ValueKey('flight-snr-legend')), findsOneWidget);
    expect(find.byKey(const ValueKey('flight-track')), findsOneWidget);
    expect(find.byKey(const ValueKey('flight-pulses')), findsOneWidget);

    // The tag sheet: change the tag, and show unconfirmed pulses too.
    await tester.tap(find.byKey(const ValueKey('flight-tag-pill')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('flight-tag-9')));
    await tester.tap(find.byKey(const ValueKey('flight-confirmed-only')));
    await tester.tap(find.byKey(const ValueKey('flight-sheet-done')));
    await tester.pumpAndSettle();
    expect(find.text('Tag 9'), findsOneWidget);
    expect(find.textContaining('confirmed pulse'), findsNothing);

    // No sidecar here, so the path is the pulse positions, and it says so.
    expect(find.byKey(const ValueKey('flight-path-label')), findsOneWidget);
    expect(find.text('Flight path from pulses (no log file)'), findsOneWidget);
    // Wrapped to the color bar: the label is no wider than the legend.
    expect(tester.getSize(find.byKey(const ValueKey('flight-path-label'))).width,
        lessThanOrEqualTo(tester.getSize(find.byKey(const ValueKey('flight-snr-legend'))).width + 0.5));

    // The flight path switch: off hides the path and only the path.
    await tester.tap(find.byKey(const ValueKey('flight-tag-pill')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('flight-show-path')));
    await tester.tap(find.byKey(const ValueKey('flight-sheet-done')));
    await tester.runAsync(() async {
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('flight-track')), findsNothing);
    expect(find.byKey(const ValueKey('flight-path-label')), findsNothing);
    expect(find.byKey(const ValueKey('flight-pulses')), findsOneWidget);
    expect((await SharedPreferences.getInstance()).getBool('show_flight_path'),
        isFalse);
  });
}
