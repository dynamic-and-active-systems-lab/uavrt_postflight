// The known tag position is saved only on purpose (Michael, 2026-12-20):
// the dialog checks what is typed, Save is the only way in, and Delete
// takes it off the disk so it does not come back on a relaunch.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:uavrt_field_review/features/logs/flight_folder.dart';
import 'package:uavrt_field_review/features/logs/known_tag.dart';

void main() {
  test('latitude and longitude are checked', () {
    expect(KnownTag.latitude('35.18'), 35.18);
    expect(KnownTag.latitude(' -90 '), -90);
    expect(KnownTag.latitude('90.1'), isNull);
    expect(KnownTag.latitude('abc'), isNull);
    expect(KnownTag.latitude(''), isNull);
    expect(KnownTag.longitude('-179.9'), -179.9);
    expect(KnownTag.longitude('181'), isNull);
    expect(KnownTag.longitude('NaN'), isNull);
  });

  test('a deleted position stays deleted when read again', () {
    final d = Directory.systemTemp.createTempSync('uavrt_known_');
    addTearDown(() => d.deleteSync(recursive: true));
    final f = FlightFolder(d);
    KnownTag.save(f, 2, const LatLng(35.18, -111.65));
    expect(KnownTag.load(FlightFolder(d), 2), const LatLng(35.18, -111.65));
    KnownTag.save(f, 2, null);
    expect(KnownTag.load(FlightFolder(d), 2), isNull);
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showKnownTagDialog(context, const LatLng(35.1, -111.6), 2),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  FilledButton save(WidgetTester tester) =>
      tester.widget<FilledButton>(find.byKey(const ValueKey('known-tag-save')));

  testWidgets('prefilled from the click; Save off while a field is wrong', (tester) async {
    await open(tester);
    expect(find.text('35.100000'), findsOneWidget);
    expect(find.text('-111.600000'), findsOneWidget);
    expect(save(tester).onPressed, isNotNull);
    await tester.enterText(find.byKey(const ValueKey('known-tag-lat')), '95');
    await tester.pump();
    expect(save(tester).onPressed, isNull);
    expect(find.text('Not a latitude'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('known-tag-lat')), '35.2');
    await tester.enterText(find.byKey(const ValueKey('known-tag-lon')), '-200');
    await tester.pump();
    expect(save(tester).onPressed, isNull);
  });

  testWidgets('pasting "lat, lon" fills both; Save returns it, Cancel nothing',
      (tester) async {
    LatLng? got;
    var closed = false;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            got = await showKnownTagDialog(context, const LatLng(35.1, -111.6), 2);
            closed = true;
          },
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('known-tag-cancel')));
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    expect(got, isNull);

    closed = false;
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('known-tag-lat')), '35.181741, -111.656720');
    await tester.pump();
    expect(find.text('-111.65672'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('known-tag-save')));
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    expect(got, const LatLng(35.181741, -111.65672));
  });
}
