import 'package:domain/domain.dart';
import 'package:family/src/integrations/electricity.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tzdata;

import 'support/pump_app.dart';

/// The day's cheapest hour as a chip on Today, while it is still ahead.
void main() {
  setUpAll(tzdata.initializeTimeZones);

  // pumpApp's clock: 17 September 2026, 11:00 in Stockholm.
  final today = DateTime.utc(2026, 9, 17);

  DayPrice price(int cheapestHour) => DayPrice(
    day: today,
    averageOre: 80,
    cheapestFrom: DateTime.utc(2026, 9, 17, cheapestHour),
    cheapestOre: 20,
    dearestFrom: DateTime.utc(2026, 9, 17, 18),
    dearestOre: 190,
    hours: const [],
  );

  Future<void> pump(WidgetTester tester, DayPrice? p) => pumpApp(
    tester,
    size: const Size(390, 3000),
    overrides: [
      dayPriceProvider.overrideWith((ref, day) async => day == today ? p : null),
    ],
  );

  testWidgets('a cheap hour still to come is on Today', (tester) async {
    await pump(tester, price(13));
    expect(find.text('Cheapest power 13:00–14:00'), findsOneWidget);
  });

  testWidgets('the hour under way still counts', (tester) async {
    await pump(tester, price(11)); // it is 11:00 exactly
    expect(find.text('Cheapest power 11:00–12:00'), findsOneWidget);
  });

  testWidgets('the hour that has just ended does not', (tester) async {
    await pump(tester, price(10)); // 10–11
    expect(find.textContaining('Cheapest power'), findsNothing);
  });

  testWidgets('a cheap hour already gone is not', (tester) async {
    await pump(tester, price(3));
    expect(find.textContaining('Cheapest power'), findsNothing);
  });

  testWidgets('no prices, no chip', (tester) async {
    await pump(tester, null);
    expect(find.textContaining('Cheapest power'), findsNothing);
  });
}
