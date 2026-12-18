// On-device check of saved maps, run on the Mac with both keys:
//
//   flutter test integration_test/saved_maps_test.dart -d macos \
//     --dart-define-from-file=<PRIVATE/keys>/esri_key-uavrt_postflight.json \
//     --dart-define-from-file=<PRIVATE/keys>/maptiler_key-uavrt_postflight.json
//
// It drives the real Saved maps screen to download a small area from
// MapTiler (a few hundred tiles), checks the tiles are on the disk, then
// cuts the app off from the network and checks the main map draws the saved
// tiles. It writes two pictures to the app's temporary folder and prints
// their paths. Never run by a plain `flutter test` (a different folder).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uavrt_field_review/core/theme/app_theme.dart';
import 'package:uavrt_field_review/features/map/models/offline_region.dart';
import 'package:uavrt_field_review/features/map/screens/field_map_screen.dart';
import 'package:uavrt_field_review/features/map/services/cached_tile_provider.dart';
import 'package:uavrt_field_review/features/map/services/esri_key.dart';
import 'package:uavrt_field_review/features/map/services/maptiler_key.dart';
import 'package:uavrt_field_review/features/map/services/streamed_tile_cache.dart';
import 'package:uavrt_field_review/features/map/services/tile_cache.dart';
import 'package:uavrt_field_review/features/map/services/tile_fetch_health.dart';
import 'package:uavrt_field_review/features/map/services/tile_sources.dart';
import 'package:uavrt_field_review/features/map/state/download_manager.dart';
import 'package:uavrt_field_review/features/map/state/offline_regions.dart';
import 'package:uavrt_field_review/features/offline/screens/offline_maps_screen.dart';

final _shot = GlobalKey();

Future<String> _picture(WidgetTester tester, String name) async {
  late String path;
  await tester.runAsync(() async {
    final boundary =
        _shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = await getTemporaryDirectory();
    path = '${dir.path}/$name.png';
    await File(path).writeAsBytes(png!.buffer.asUint8List());
  });
  return path;
}

Widget _app(Widget home) => RepaintBoundary(
      key: _shot,
      child: MaterialApp(
        theme: AppTheme.light(),
        debugShowCheckedModeBanner: false,
        home: home,
      ),
    );

Future<void> _waitFor(WidgetTester tester, bool Function() done,
    {Duration limit = const Duration(minutes: 10)}) async {
  final end = DateTime.now().add(limit);
  while (!done() && DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 500));
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('download a small area, then draw it with no network',
      (tester) async {
    expect(hasEsriKey, isTrue, reason: 'build with the Esri key file');
    expect(hasMapTilerKey, isTrue, reason: 'build with the MapTiler key file');
    await tester.binding.setSurfaceSize(const Size(900, 700));

    // Northern Arizona University, Flagstaff, at zoom 16: the drawn
    // rectangle is 60% of this view, a few hundred tiles per layer.
    const here = LatLng(35.1800, -111.6550);
    await tester.pumpWidget(_app(const OfflineMapsScreen(
      category: TileCategory.satellite,
      initialCenter: here,
      initialZoom: 16,
    )));
    await tester.pump(const Duration(seconds: 2));

    await tester.tap(find.byKey(const ValueKey('offline-draw-area')));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const ValueKey('offline-download-area')));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Continue'));
    await tester.pump(const Duration(seconds: 1));
    await tester.enterText(find.byType(TextField), 'Integration check');
    await tester.tap(find.byKey(const ValueKey('offline-download-confirm')));
    await tester.pump(const Duration(milliseconds: 500));

    final manager = DownloadManager.instance;
    await _waitFor(tester,
        () => manager.jobs.isNotEmpty && manager.jobs.every((j) => j.isTerminal));
    for (final j in manager.jobs) {
      debugPrint('JOB ${j.sourceId} ${j.status.name} '
          'done=${j.done} total=${j.total} failed=${j.failed} '
          'zooms=${j.minZoom}-${j.maxZoom}');
      expect(j.status, DownloadJobStatus.complete);
      expect(j.failed, 0);
    }
    await tester.runAsync(OfflineRegions.instance.refresh);
    await tester.pump(const Duration(seconds: 1));
    // This run's areas (an earlier run's stay saved, under other ids).
    final ids = {for (final j in manager.jobs) j.id};
    final mine = OfflineRegions.instance.value
        .where((r) => ids.contains(r.id))
        .toList();
    for (final r in mine) {
      debugPrint('AREA ${r.sourceId} ${r.status.name} '
          '${r.tileCompleted}/${r.tileTotal} ${r.sizeBytes} bytes');
      expect(r.status, OfflineRegionStatus.complete);
    }
    expect(mine.length, 2);
    late int files;
    await tester.runAsync(() async {
      files = await TileCache.tileCount(sourceId: 'maptiler_satellite') +
          await TileCache.tileCount(sourceId: 'maptiler_topo');
      debugPrint('TILE ROOT ${(await TileCache.rootDir()).path}');
    });
    debugPrint('TILE FILES $files');
    debugPrint('PICTURE ${await _picture(tester, 'saved_maps_after_download')}');

    // No network: every online request fails, and the kept online tiles are
    // set aside, so only the saved map can draw.
    StreamedTileProvider.debugClient = () => MockClient(
        (_) async => throw const SocketException('no network (test)'));
    StreamedTileCache.debugDisabled = true;
    TileFetchHealth.instance.reset();
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();

    await tester.pumpWidget(_app(const FieldMapScreen()));
    await _waitFor(tester, () => TileFetchHealth.instance.failing.value,
        limit: const Duration(seconds: 60));
    // Real time for the saved tiles to be read from the disk and decoded.
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 500)));
      await tester.pump();
    }
    expect(TileFetchHealth.instance.failing.value, isTrue);
    final saved = find.byWidgetPredicate(
        (w) => w is TileLayer && w.tileProvider is SavedTileProvider);
    debugPrint('SAVED LAYERS ${saved.evaluate().length}');
    expect(saved, findsOneWidget);
    expect(find.text('© MapTiler © OpenStreetMap contributors'), findsOneWidget);
    debugPrint('PICTURE ${await _picture(tester, 'main_map_no_network')}');
  });
}
