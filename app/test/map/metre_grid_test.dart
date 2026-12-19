// The local x, y metres view's grid.
import 'package:flutter_test/flutter_test.dart';
import 'package:uavrt_field_review/features/analysis/surface.dart';
import 'package:uavrt_field_review/features/map/widgets/metre_grid.dart';

void main() {
  test('grid steps of 1, 2 or 5 times a power of ten', () {
    expect(niceStep(600), 100);
    expect(niceStep(1100), 200);
    expect(niceStep(250), 50);
    expect(niceStep(40), 10);
    expect(niceStep(0), 10);
  });

  test('the grid is the Python\'s frame: 100 m east is 100 m east', () {
    // python/geodesy.py geo2enu about a made-up takeoff near NAU.
    final f = LocalFrame(35.1790, -111.6540);
    expect(f.east(f.lon(100)), closeTo(100, 1e-9));
    expect(f.north(f.lat(-250)), closeTo(-250, 1e-9));
    expect(f.east(-111.6540), 0);
  });
}
