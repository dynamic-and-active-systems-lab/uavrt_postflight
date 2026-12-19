// Tapping a pulse rose on the map opens its rotation's bearing plot.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uavrt_field_review/features/logs/bearing_layers.dart';
import 'package:uavrt_field_review/features/logs/log_sources.dart';
import 'package:uavrt_field_review/features/logs/pulse_log_reader.dart';
import 'package:uavrt_field_review/main.dart';

import 'flights_test.dart' show FakeSources;

void main() {
  testWidgets('tap a pulse rose: its rotation plot', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final tmp = Directory.systemTemp.createTempSync('uavrt_rose_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final d = Directory('${tmp.path}/TagTracker-Session-2026-12-18-21-35-28-615')
      ..createSync();
    for (final f in Directory('test/fixtures/sim_session_fixed_tx').listSync()) {
      if (f is File && !f.path.endsWith('.expected.json')) {
        f.copySync('${d.path}/${f.uri.pathSegments.last}');
      }
    }
    final before = LogSources.instance;
    LogSources.instance = FakeSources(d);
    addTearDown(() => LogSources.instance = before);
    Future<void> settle() => tester.runAsync(() async {
          for (var i = 0; i < 30; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 25));
            await tester.pump();
          }
        });
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const FieldReviewApp());
    await tester.pump();
    await tester.tap(find.byTooltip('Flights'));
    await settle();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('flights-open-folder')));
    await settle();
    await tester.tap(find.text('Pulse-2026-12-18-21-42-35-083.csv'));
    await tester.pumpAndSettle();
    await settle();

    final camera =
        MapCamera.of(tester.element(find.byKey(const ValueKey('pulse-roses'))));
    final rose = PulseRose.of(PulseLogReader.readBytes(
            File('${d.path}/Rotation-2.csv').readAsBytesSync())
        .records)!;
    final at = camera.latLngToScreenOffset(
        LatLng(rose.center.latitude + 0.0002, rose.center.longitude - 0.0002));
    await tester.tapAt(at);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('rotation-sheet')), findsOneWidget);
    expect(find.text('Rotation 2 · tag 2'), findsOneWidget);
    expect(find.text('Sector 8  BRG 312°  R² 0.99  Confirmed'), findsOneWidget);
  });
}
