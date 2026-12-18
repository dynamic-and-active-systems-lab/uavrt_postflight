import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:uavrt_field_review/features/map/services/cached_tile_provider.dart';
import 'package:uavrt_field_review/features/map/services/offline_region_store.dart';
import 'package:uavrt_field_review/features/map/services/streamed_tile_cache.dart';

import 'support/fake_path_provider.dart';

/// Runs before every test file, as TriTrack's `test/flutter_test_config.dart`
/// does: no test asks a map service for a tile or writes the tile cache,
/// app files go to a temporary folder, and no saved-areas write is left
/// waiting from another test. A test that needs any of these changes it for
/// itself.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  setUp(installFakePathProvider);
  setUp(OfflineRegionStore.debugForgetWriteQueue);
  setUp(() => StreamedTileProvider.debugNetworkDisabled = true);
  setUp(() => StreamedTileCache.debugDisabled = true);
  await testMain();
}
