import 'dart:async';

import 'package:flutter/material.dart';

import 'core/theme/app_theme.dart';
import 'features/map/screens/field_map_screen.dart';
import 'features/map/services/streamed_tile_cache.dart';
import 'features/map/state/offline_regions.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Deletes kept map tiles that have run out, as TriTrack does at launch:
  // Esri's terms allow keeping a tile only as long as its caching headers say.
  unawaited(StreamedTileCache.instance.tidy().catchError((Object _) {}));
  // The saved areas, checked against the disk, for the map to draw from.
  unawaited(OfflineRegions.instance.refresh());
  runApp(const FieldReviewApp());
}

class FieldReviewApp extends StatelessWidget {
  const FieldReviewApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'UAV-RT Field Review',
      debugShowCheckedModeBanner: false,
      // TriTrack's theme, copied unchanged (`core/theme/`).
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      home: const FieldMapScreen(),
    );
  }
}
