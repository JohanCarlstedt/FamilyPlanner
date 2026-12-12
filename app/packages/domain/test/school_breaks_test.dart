import 'package:domain/src/absence.dart';
import 'package:domain/src/school_breaks.dart';
import 'package:test/test.dart';

void main() {
  group('Västra Götaland sportlov 2027', () {
    test('every one of the county\'s 49 municipalities is listed', () {
      expect(westGothiaMunicipalities, hasLength(49));
      expect(westGothiaMunicipalities.toSet(), hasLength(49));
      for (final m in westGothiaMunicipalities) {
        expect(
          schoolBreaksFor(m).where((b) => b.kind == SchoolBreakKind.sportlov),
          isNotEmpty,
          reason: m,
        );
      }
    });

    test('Göteborg has week 7, Monday to Friday', () {
      final b = schoolBreaksFor('Göteborg').single;
      expect(b.kind, SchoolBreakKind.sportlov);
      expect(b.startsOn, DateTime.utc(2027, 2, 15));
      expect(b.endsOn, DateTime.utc(2027, 2, 19));
      expect(b.preliminary, isFalse);
    });

    test('Fyrbodal has week 8 and northern Dalsland week 9', () {
      expect(schoolBreaksFor('Uddevalla').single.startsOn,
          DateTime.utc(2027, 2, 22));
      expect(schoolBreaksFor('Trollhättan').single.endsOn,
          DateTime.utc(2027, 2, 26));
      final amal = schoolBreaksFor('Åmål').single;
      expect(amal.startsOn, DateTime.utc(2027, 3, 1));
      expect(amal.preliminary, isTrue);
    });

    test('Munkedal is not yet published by the municipality', () {
      expect(schoolBreaksFor('Munkedal').single.preliminary, isTrue);
    });

    test('an unknown municipality has none', () {
      expect(schoolBreaksFor('Stockholm'), isEmpty);
    });

    test('every break starts on a Monday and ends on a Friday', () {
      for (final m in westGothiaMunicipalities) {
        for (final b in schoolBreaksFor(m)) {
          expect(b.startsOn.weekday, DateTime.monday, reason: m);
          expect(b.endsOn.weekday, DateTime.friday, reason: m);
        }
      }
    });
  });

  group('who is home on a break', () {
    final sportlov = SchoolBreak(
      kind: SchoolBreakKind.sportlov,
      municipality: 'Göteborg',
      startsOn: DateTime.utc(2027, 2, 15),
      endsOn: DateTime.utc(2027, 2, 19),
    );

    test('weekdays only, each with the adults off that day', () {
      final days = coverBreak(
        sportlov,
        adults: {'anna', 'johan'},
        absences: [
          Absence(
            id: 'a',
            title: 'Ledig',
            startsOn: DateTime.utc(2027, 2, 15),
            endsOn: DateTime.utc(2027, 2, 16),
            memberIds: {'anna'},
            suppressKinds: {},
          ),
          Absence(
            id: 'j',
            title: 'Ledig',
            startsOn: DateTime.utc(2027, 2, 16),
            endsOn: DateTime.utc(2027, 2, 16),
            memberIds: {'johan'},
            suppressKinds: {},
          ),
        ],
      );
      expect(days.map((d) => d.day.day), [15, 16, 17, 18, 19]);
      expect(days[0].adultsOff, {'anna'});
      expect(days[1].adultsOff, {'anna', 'johan'});
      expect(days[2].adultsOff, isEmpty);
      expect(days[2].uncovered, isTrue);
    });

    test('the school break itself does not count as an adult being off', () {
      final days = coverBreak(
        sportlov,
        adults: {'anna'},
        absences: [
          Absence(
            id: 'break',
            title: 'Sportlov',
            startsOn: DateTime.utc(2027, 2, 15),
            endsOn: DateTime.utc(2027, 2, 19),
            // The whole family, as an old break might have been saved.
          ),
        ],
        schoolBreakIds: {'break'},
      );
      expect(days.every((d) => d.uncovered), isTrue);
    });
  });

  test('a day off has the same id on every phone', () {
    expect(
      dayOffKey('johan', DateTime.utc(2027, 2, 17)),
      'day-off/johan/2027-02-17',
    );
    expect(
      breakKey(schoolBreaksFor('Göteborg').single),
      'school-break/Göteborg/sportlov/2027-02-15',
    );
  });
}
