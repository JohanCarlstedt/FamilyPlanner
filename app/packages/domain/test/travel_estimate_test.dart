import 'package:domain/src/travel_estimate.dart';
import 'package:test/test.dart';

void main() {
  test('across town: a detour on the straight line, at town speed', () {
    // 10 km as the crow flies: 13 km by road at 40 km/h is 19.5 min,
    // plus 3 to get going, rounded up to the next five.
    expect(minutesHome(10000), 25);
  });

  test('round up to five minutes: nobody says "17 minutes"', () {
    for (final m in [500.0, 2000.0, 4000.0, 25000.0]) {
      expect(minutesHome(m)! % 5, 0, reason: '$m m');
    }
  });

  test('already at the door has no estimate', () {
    expect(minutesHome(150), isNull);
  });

  test('never less than five minutes', () {
    expect(minutesHome(400), 5);
  });
}
