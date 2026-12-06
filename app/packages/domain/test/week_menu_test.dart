import 'dart:io';

import 'package:domain/domain.dart';
import 'package:test/test.dart';

/// A week's dinners pasted as text — the shape a meal-plan service, a
/// friend's message or a chat assistant sends: a summary, then each day with
/// portions, ingredients in groups and a numbered method.
void main() {
  final v50 = File('test/fixtures/week-menu-v50.txt').readAsStringSync();
  final today = DateTime.utc(2026, 12, 6);

  group('the week-50 menu as sent', () {
    final menu = WeekMenu.read(v50, today: today);

    test('five dinners, Monday to Friday, dated from the week number', () {
      expect(menu.week, 50);
      expect([
        for (final d in menu.dishes) d.weekday
      ], [
        Weekday.mo,
        Weekday.tu,
        Weekday.we,
        Weekday.th,
        Weekday.fr,
      ]);
      expect([
        for (final d in menu.dishes) d.date
      ], [
        DateTime.utc(2026, 12, 7),
        DateTime.utc(2026, 12, 8),
        DateTime.utc(2026, 12, 9),
        DateTime.utc(2026, 12, 10),
        DateTime.utc(2026, 12, 11),
      ]);
    });

    test('titles come from the summary, not the shouted heading', () {
      expect(menu.dishes.first.title, 'Laxbowl med edamame och avokado');
      expect(menu.dishes.last.title, 'Torsk med rostad potatis och dillsås');
    });

    test('portions and the longer end of the time', () {
      final monday = menu.dishes[0];
      expect(monday.servings, 5);
      expect(monday.minutes, 30);
      expect(menu.dishes[2].servings, 4);
      expect(menu.dishes[3].minutes, 60);
    });

    test('ingredients in their groups, every group on the shopping side', () {
      final monday = menu.dishes[0];
      expect([for (final g in monday.groups) g.name], [null, 'Limedressing']);
      expect(monday.groups[0].lines.first, '800 g laxfilé');
      expect(monday.groups[1].lines.last, 'Sriracha efter smak');
      expect(monday.ingredients, hasLength(14 + 6));

      final wednesday = menu.dishes[2];
      expect([for (final g in wednesday.groups) g.name],
          ['Köttfärsrullar', 'Sås', 'Tillbehör']);
      expect(wednesday.ingredients, contains('Broccoli eller grönsallad'));
    });

    test('the method, a step at a time, numbers taken off', () {
      final monday = menu.dishes[0];
      expect(monday.steps, hasLength(7));
      expect(monday.steps.first, 'Skär laxen i 3 cm stora kuber.');
      expect(menu.dishes[4].steps, hasLength(10));
    });

    test('loose lines are kept as notes, not lost or bought', () {
      expect(menu.dishes[2].notes,
          ['Anpassa mängden chipotlepasta så att såsen passar barnen.']);
      expect(menu.dishes[3].notes, [
        'Alternativ i airfryer: Fördela grönsakerna och fetaosten i två '
            'värmetåliga formar. Kör på 190 °C i cirka 25–30 minuter.',
        'Servera gärna med rostat fullkornsbröd.',
      ]);
      expect(
          menu.dishes[3].ingredients, isNot(contains(startsWith('Servera'))));
    });

    test('the kept text holds the method and the notes', () {
      final text = menu.dishes[3].methodText;
      expect(text, startsWith('1. Sätt ugnen på 200 °C varmluft.\n'));
      expect(text, endsWith('Servera gärna med rostat fullkornsbröd.'));
    });
  });

  group('dates', () {
    test('a week number belongs to the year nearest today', () {
      final menu = WeekMenu.read('Vecka 1\nMåndag – Gröt', today: today);
      expect(menu.dishes.single.date, DateTime.utc(2027, 1, 4));
    });

    test('a day and month without a week number', () {
      final menu = WeekMenu.read(
        'Middagar 14–18 december\nMåndag: Soppa\nOnsdag: Tacos',
        today: today,
      );
      expect(menu.week, isNull);
      expect([for (final d in menu.dishes) d.date],
          [DateTime.utc(2026, 12, 14), DateTime.utc(2026, 12, 16)]);
    });

    test('nothing said: this week, or the next one from Saturday', () {
      final wed = DateTime.utc(2026, 12, 9);
      final sat = DateTime.utc(2026, 12, 12);
      expect(WeekMenu.read('Fredag – Pizza', today: wed).dishes.single.date,
          DateTime.utc(2026, 12, 11));
      expect(WeekMenu.read('Fredag – Pizza', today: sat).dishes.single.date,
          DateTime.utc(2026, 12, 18));
    });
  });

  group('plainer shapes', () {
    test('a list of days and dishes, nothing else', () {
      final menu = WeekMenu.read(
        'mån - fiskpinnar\ntis - pasta carbonara\nlördag: tacos\n',
        today: today,
      );
      expect([
        for (final d in menu.dishes) (d.weekday, d.title)
      ], [
        (Weekday.mo, 'Fiskpinnar'),
        (Weekday.tu, 'Pasta carbonara'),
        (Weekday.sa, 'Tacos'),
      ]);
      expect(menu.dishes.first.ingredients, isEmpty);
    });

    test('English days', () {
      final menu = WeekMenu.read('Week 51\nMonday – Lentil soup', today: today);
      expect(menu.dishes.single.date, DateTime.utc(2026, 12, 14));
      expect(menu.dishes.single.title, 'Lentil soup');
    });

    test('a day named inside a sentence is not a dish', () {
      final menu = WeekMenu.read(
        'Måndag – Soppa\n\nIngredienser:\n- 1 l buljong\n'
        'Tisdagens rester räcker till lunch.',
        today: today,
      );
      expect(menu.dishes, hasLength(1));
      expect(menu.dishes.single.notes, ['Tisdagens rester räcker till lunch.']);
    });

    test('text with no days reads as no dishes', () {
      expect(WeekMenu.read('Hej! Här kommer listan.', today: today).dishes,
          isEmpty);
    });
  });
}
