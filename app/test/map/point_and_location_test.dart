// The long-press point card and the My Location button. Positions are
// made up, near NAU, Flagstaff.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:uavrt_field_review/core/format/coordinate_formatter.dart';
import 'package:uavrt_field_review/core/location/device_location.dart';
import 'package:uavrt_field_review/features/map/widgets/point_card.dart';
import 'package:uavrt_field_review/main.dart';

class FakeLocation extends LocationSource {
  FakeLocation(this.permission, {this.problem});
  LocationPermission permission;
  final LocationProblem? problem;
  final controller = StreamController<Position>.broadcast();
  @override
  Future<LocationPermission> checkPermission() async => permission;
  @override
  Future<LocationPermission> requestPermission() async => permission;
  @override
  Stream<Position> positions() => controller.stream;
  @override
  Future<LocationProblem?> describe() async => problem;
}

Position fix(double lat, double lon) => Position(
      latitude: lat,
      longitude: lon,
      timestamp: DateTime.utc(2026, 12, 18),
      accuracy: 5,
      altitude: 2100,
      altitudeAccuracy: 3,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );

void main() {
  late List<MethodCall> clipboard;
  setUp(() {
    clipboard = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clipboard.add(call);
      return null;
    });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    DeviceLocation.instance = DeviceLocation();
  });

  test('Copy puts plain signed decimal degrees on the clipboard', () {
    expect(PointCard.clipboardText(const LatLng(35.179, -111.654)),
        '35.179000, -111.654000');
    expect(CoordinateFormatter.format(35.179, -111.654, CoordinateFormat.dd),
        '35.179000°N 111.654000°W');
  });

  testWidgets('a long-press shows the pin and the card; Copy copies; close '
      'and a tap elsewhere let it go', (tester) async {
    await tester.pumpWidget(const FieldReviewApp());
    await tester.pump();
    final map = find.byKey(const ValueKey('main-map'));
    await tester.longPressAt(tester.getCenter(map));
    await tester.pump();
    expect(find.byKey(const ValueKey('point-card')), findsOneWidget);
    expect(find.byKey(const ValueKey('selected-point-pin')), findsOneWidget);
    final shown = tester
        .widget<SelectableText>(
            find.byKey(const ValueKey('point-card-coordinates')))
        .data!;
    expect(shown, matches(RegExp(r'^\d+\.\d{6}°[NS] \d+\.\d{6}°[EW]$')));

    await tester.tap(find.byKey(const ValueKey('point-card-copy')));
    await tester.pump();
    final copied = (clipboard.single.arguments as Map)['text'] as String;
    expect(copied, matches(RegExp(r'^-?\d+\.\d{6}, -?\d+\.\d{6}$')));
    expect(find.textContaining('Copied $copied'), findsOneWidget);

    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    expect(find.byKey(const ValueKey('point-card')), findsNothing);
    expect(find.byKey(const ValueKey('selected-point-pin')), findsNothing);

    await tester.longPressAt(tester.getCenter(map));
    await tester.pump();
    expect(find.byKey(const ValueKey('point-card')), findsOneWidget);
    await tester.tapAt(tester.getCenter(map) + const Offset(60, -60));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('point-card')), findsNothing);
  });

  testWidgets('My Location says why when the location is refused',
      (tester) async {
    DeviceLocation.instance = DeviceLocation(
      source: FakeLocation(LocationPermission.deniedForever,
          problem: locationProblemFor(
              serviceEnabled: true,
              permission: LocationPermission.deniedForever)),
    );
    await tester.pumpWidget(const FieldReviewApp());
    await tester.pump();
    await tester.tap(find.byTooltip('Center on my location'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('permanently denied your location'),
        findsOneWidget);
    expect(find.byKey(const ValueKey('device-position')), findsNothing);
  });

  testWidgets('My Location waits for a fix, then shows the dot and centers',
      (tester) async {
    final source = FakeLocation(LocationPermission.whileInUse);
    DeviceLocation.instance = DeviceLocation(source: source);
    await tester.pumpWidget(const FieldReviewApp());
    await tester.pump();
    await tester.tap(find.byTooltip('Center on my location'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Waiting for a GPS fix…'), findsOneWidget);
    source.controller.add(fix(35.1850, -111.6500));
    await tester.pump();
    expect(find.byKey(const ValueKey('device-position')), findsOneWidget);
    await tester.tap(find.byTooltip('Center on my location'));
    await tester.pump();
    // The dot is now at the middle of the map.
    final map = tester.getCenter(find.byKey(const ValueKey('main-map')));
    final dot = tester.getCenter(find.descendant(
        of: find.byKey(const ValueKey('device-position')),
        matching: find.byType(DecoratedBox)));
    expect((dot - map).distance, lessThan(2));
  });

  group('location problems, as TriTrack words them', () {
    test('location off', () {
      expect(
          locationProblemFor(
                  serviceEnabled: false,
                  permission: LocationPermission.whileInUse)!
              .fault,
          LocationFault.serviceDisabled);
    });
    test('allowed: no problem', () {
      expect(
          locationProblemFor(
              serviceEnabled: true, permission: LocationPermission.whileInUse),
          isNull);
    });
    test('refused once, refused for good, and unknown', () {
      LocationFault f(LocationPermission p) =>
          locationProblemFor(serviceEnabled: true, permission: p)!.fault;
      expect(f(LocationPermission.denied), LocationFault.permissionDenied);
      expect(f(LocationPermission.deniedForever),
          LocationFault.permissionDeniedForever);
      expect(f(LocationPermission.unableToDetermine), LocationFault.unknown);
    });
  });
}
