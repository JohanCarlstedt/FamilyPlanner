import 'package:family/src/features/homework/homework_screen.dart';
import 'package:family_data/family_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tzdata;

import 'support/pump_app.dart';

/// Homework on Today, as chips under "Also today".
///
/// The strip existed but returned nothing at all for a parent, which left
/// the one person who might do something about Thursday's glosor as the
/// only one in the house not told about them.
/// Tall enough that the whole of Today is built: the chips sit below the
/// day, and a list builds only what is near the screen.
const _tall = Size(390, 3000);

void main() {
  // Today computes its agenda in the family's zone.
  setUpAll(tzdata.initializeTimeZones);

  // The sample family's children (lib/src/data/sample_family.dart).
  const leo = 'leo';
  const maja = 'maja';

  List<(String, HomeworkPayload)> homework(DateTime soon) => [
    (
      'hw-1',
      HomeworkPayload.write(
        memberId: maja,
        title: 'Glosor',
        subjectId: null,
        dueAt: soon,
      ),
    ),
    (
      'hw-2',
      HomeworkPayload.write(
        memberId: leo,
        title: 'Läsläxa',
        subjectId: null,
        dueAt: soon.add(const Duration(hours: 24)),
      ),
    ),
  ];

  testWidgets('a parent sees the children\'s, with whose it is', (
    tester,
  ) async {
    final soon = DateTime.utc(2026, 9, 18, 8);
    await pumpApp(
      tester,
      size: _tall,
      overrides: [
        homeworkProvider.overrideWith((ref) => Stream.value(homework(soon))),
      ],
    );

    // A title alone does not say whose it is.
    expect(find.text('Maja: Glosor'), findsOneWidget);
    expect(find.text('Leo: Läsläxa'), findsOneWidget);
  });

  testWidgets('soonest first', (tester) async {
    final soon = DateTime.utc(2026, 9, 18, 8);
    await pumpApp(
      tester,
      size: _tall,
      overrides: [
        homeworkProvider.overrideWith((ref) => Stream.value(homework(soon))),
      ],
    );

    // Reading order: a row above, or further left on the same row.
    final maja = tester.getTopLeft(find.text('Maja: Glosor'));
    final leo = tester.getTopLeft(find.text('Leo: Läsläxa'));
    expect(
      maja.dy < leo.dy || (maja.dy == leo.dy && maja.dx < leo.dx),
      isTrue,
      reason: 'Maja\'s is due first: $maja, $leo',
    );
  });

  // Weekly homework plans one object a week, and nobody ticks the old
  // ones off: counted, they put "41 more" on a real phone's Today.
  testWidgets('earlier days\' homework is not counted', (tester) async {
    await pumpApp(
      tester,
      size: _tall,
      overrides: [
        homeworkProvider.overrideWith(
          (ref) => Stream.value([
            for (var week = 1; week <= 5; week++)
              (
                'old-$week',
                HomeworkPayload.write(
                  memberId: maja,
                  title: 'Glosor v$week',
                  subjectId: null,
                  dueAt: DateTime.utc(2026, 9, 17 - 7 * week, 8),
                ),
              ),
            (
              'yesterday',
              HomeworkPayload.write(
                memberId: maja,
                title: 'Igår',
                subjectId: null,
                dueAt: DateTime.utc(2026, 9, 16, 21, 30), // 23:30 Stockholm
              ),
            ),
            (
              'this-morning',
              HomeworkPayload.write(
                memberId: leo,
                title: 'Läsläxa',
                subjectId: null,
                dueAt: DateTime.utc(2026, 9, 17, 6), // 08:00 today
              ),
            ),
          ]),
        ),
      ],
    );

    expect(find.text('Leo: Läsläxa'), findsOneWidget);
    expect(find.textContaining('Glosor v'), findsNothing);
    expect(find.textContaining('Igår'), findsNothing);
    expect(find.textContaining(' till'), findsNothing);
    expect(find.textContaining(' more'), findsNothing);
  });

  testWidgets('nothing due soon shows nothing at all', (tester) async {
    await pumpApp(
      tester,
      size: _tall,
      overrides: [
        homeworkProvider.overrideWith(
          (ref) => Stream.value(const <(String, HomeworkPayload)>[]),
        ),
      ],
    );

    expect(find.textContaining('Homework:'), findsNothing);
  });
}
