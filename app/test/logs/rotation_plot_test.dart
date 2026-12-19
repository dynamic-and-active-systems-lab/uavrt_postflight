// The rotation bearing plot, on the simulated session with a fixed
// transmitter (test/fixtures/sim_session_fixed_tx, simulated near NAU).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uavrt_field_review/features/logs/pulse_log_reader.dart';
import 'package:uavrt_field_review/features/logs/rotation_plot.dart';
import 'package:uavrt_field_review/features/logs/tlog_reader.dart';

const _dir = 'test/fixtures/sim_session_fixed_tx';

void main() {
  final bearings = TlogReader.parse(
          File('$_dir/2026-12-18 21-23-12.tlog').readAsBytesSync(),
          now: DateTime.utc(2027))
      .bearings;
  List<PulseRecord> rotation(int n) =>
      PulseLogReader.readBytes(File('$_dir/Rotation-$n.csv').readAsBytesSync()).records;

  test('a rotation: eight headings, and its own bearing', () {
    final d = RotationPlotData.of(2, rotation(2), 2, bearings)!;
    expect(d.slices.length, 8);
    // Slice 8 was flown facing about 315 degrees and heard the most.
    expect(d.slices.last.headingDeg, closeTo(315, 0.1));
    expect(d.slices.last.snr, closeTo(62.98, 0.01));
    expect(d.maxSnr, d.slices.last.snr);
    // The BEARING_RESULT with this rotation's collection id, not the other.
    expect(d.bearing!.bearingDeg, closeTo(311.75, 1e-3));
    expect(d.bearingSlice, 7);
    expect(d.summary, 'Sector 8  BRG 312°  R² 0.99  Confirmed');
    expect(d.arrowColor, const Color(0xFF00E000));

    final first = RotationPlotData.of(1, rotation(1), 2, bearings)!;
    expect(first.bearing!.bearingDeg, closeTo(0.25, 1e-3));
    expect(first.bearingSlice, 0);
  });

  test('another tag, or no bearing in the telemetry log', () {
    expect(RotationPlotData.of(1, rotation(1), 9, bearings), isNull);
    final d = RotationPlotData.of(1, rotation(1), 2, const [])!;
    expect(d.bearing, isNull);
    expect(d.summary, startsWith('No on-board bearing'));
  });

  testWidgets('the sheet draws the rose and the summary', (tester) async {
    final d = RotationPlotData.of(2, rotation(2), 2, bearings)!;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showRotationSheet(context, d),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('rotation-rose')), findsOneWidget);
    expect(find.text('Rotation 2 · tag 2'), findsOneWidget);
    expect(find.text('Sector 8  BRG 312°  R² 0.99  Confirmed'), findsOneWidget);
  });
}
