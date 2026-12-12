import 'package:domain/domain.dart';
import 'package:family/src/data/family_repository.dart';
import 'package:family/src/features/school_breaks/school_breaks_screen.dart';
import 'package:family_data/family_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:timezone/data/latest.dart' as tzdata;

import 'support/pump_app.dart';

/// More > School breaks: the kommun's sportlov, and who is off which day.
void main() {
  setUpAll(tzdata.initializeTimeZones);

  Future<void> open(
    WidgetTester tester, {
    String? municipality = 'Göteborg',
    List<(String, AbsencePayload)> rows = const [],
  }) async {
    await pumpApp(
      tester,
      size: const Size(390, 1600),
      overrides: [
        settingsProvider.overrideWith(
          (ref) => Stream.value(FamilySettings(municipality: municipality)),
        ),
        absenceRowsProvider.overrideWith((ref) => Stream.value(rows)),
      ],
    );
    GoRouter.of(
      tester.element(find.byType(Scaffold).first),
    ).go('/more/${SchoolBreaksScreen.segment}');
    await tester.pumpAndSettle();
  }

  testWidgets('Göteborg\'s sportlov, every day still to be taken', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('Winter break (sportlov)'), findsOneWidget);
    expect(find.textContaining('Week 7'), findsOneWidget);
    expect(find.text('No adult off'), findsNWidgets(5));
    expect(find.text('5 days with no adult off'), findsOneWidget);
    expect(find.text('Add for the children'), findsOneWidget);
  });

  testWidgets('a parent who has taken a day is shown on it', (tester) async {
    await open(
      tester,
      rows: [
        (
          'break',
          AbsencePayload.write(
            title: 'Sportlov',
            startsOn: DateTime.utc(2027, 2, 15),
            endsOn: DateTime.utc(2027, 2, 19),
            memberIds: const {'maja', 'leo'},
            suppressKinds: const {EventKind.routine},
            schoolBreak: true,
          ),
        ),
        (
          'erik-off',
          AbsencePayload.write(
            title: 'Off',
            startsOn: DateTime.utc(2027, 2, 17),
            endsOn: DateTime.utc(2027, 2, 17),
            memberIds: const {'erik'},
            suppressKinds: const {},
          ),
        ),
      ],
    );
    expect(find.text('Added for the children'), findsOneWidget);
    expect(find.text('Off: Erik'), findsOneWidget);
    expect(find.text('4 days with no adult off'), findsOneWidget);
  });

  testWidgets('a preliminary break says so', (tester) async {
    await open(tester, municipality: 'Åmål');
    expect(find.text('Preliminary: check with the school'), findsOneWidget);
  });

  testWidgets('no kommun yet: only the picker', (tester) async {
    await open(tester, municipality: null);
    expect(find.text('Choose your municipality'), findsOneWidget);
    expect(find.byType(Card), findsNothing);
  });
}
