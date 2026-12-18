// On-device look at the long-press point card, run on the Mac with both
// keys (see saved_maps_test.dart for the command). Writes a picture to the
// app's temporary folder; nothing real is involved.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uavrt_field_review/core/theme/app_theme.dart';
import 'package:uavrt_field_review/features/map/screens/field_map_screen.dart';

final _shot = GlobalKey();

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('long-press a point', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 760));
    await tester.pumpWidget(RepaintBoundary(
      key: _shot,
      child: MaterialApp(
        theme: AppTheme.light(),
        debugShowCheckedModeBanner: false,
        home: const FieldMapScreen(),
      ),
    ));
    Future<void> wait(int ms) async {
      final end = DateTime.now().add(Duration(milliseconds: ms));
      while (DateTime.now().isBefore(end)) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 200)));
        await tester.pump();
      }
    }

    await wait(4000);
    await tester.longPressAt(
        tester.getCenter(find.byKey(const ValueKey('main-map'))));
    await wait(1500);
    expect(find.byKey(const ValueKey('point-card')), findsOneWidget);
    await tester.runAsync(() async {
      final boundary =
          _shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      final path = '${(await getTemporaryDirectory()).path}/point_card.png';
      await File(path).writeAsBytes(png!.buffer.asUint8List());
      debugPrint('PICTURE $path');
    });
  });
}
