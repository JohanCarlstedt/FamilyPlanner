import '../recurrence.dart';
import '../week_number.dart';

/// One group of ingredients in a dish: the dish itself (no name), or a
/// sauce, dressing or side as the menu headed it.
class MenuIngredientGroup {
  const MenuIngredientGroup(this.name, this.lines);

  /// As the menu wrote it, without the colon. Null for the dish's own
  /// "Ingredienser".
  final String? name;
  final List<String> lines;
}

/// One day's dinner from a pasted menu.
class MenuDish {
  const MenuDish({
    required this.weekday,
    required this.date,
    required this.title,
    this.servings,
    this.minutes,
    this.groups = const [],
    this.steps = const [],
    this.notes = const [],
  });

  final Weekday weekday;

  /// As `DateTime.utc` date fields.
  final DateTime date;
  final String title;
  final int? servings;

  /// The longer end when the menu gives a range: "25–30 minuter" is 30.
  final int? minutes;
  final List<MenuIngredientGroup> groups;

  /// The method, a step a line, numbers taken off.
  final List<String> steps;

  /// Lines that are neither ingredients nor steps: tips, alternatives,
  /// "servera med".
  final List<String> notes;

  /// Every ingredient line, groups in order: what goes on the shopping list.
  List<String> get ingredients => [for (final g in groups) ...g.lines];

  /// The method and the notes as one text, numbered again: what the family
  /// keeps with the recipe, since this method is theirs, not a site's.
  String get methodText => [
        for (final (i, s) in steps.indexed) '${i + 1}. $s',
        if (steps.isNotEmpty && notes.isNotEmpty) '',
        ...notes,
      ].join('\n');
}

/// A week's dinners pasted as text — from a meal-plan service, a message, a
/// chat assistant — read as dishes on dates. Forgiving on purpose: anything
/// it cannot place is a note, and nothing is saved until someone confirms.
///
/// What it reads: a line naming a weekday followed by a dash or colon starts
/// that day ("🥗 Måndag – Laxbowl", "tis: pasta"); a summary and a detailed
/// section for the same day merge, the summary's title winning over a
/// shouted heading. Inside a day: "5 portioner | 25–30 minuter", headings
/// ending in a colon, "- " ingredient lines, "1. " steps.
class WeekMenu {
  const WeekMenu({required this.week, required this.dishes});

  /// The ISO week the menu named, if it named one.
  final int? week;
  final List<MenuDish> dishes;

  static final _dayLine = RegExp(
    r'^(måndag|mån|tisdag|tis|onsdag|ons|torsdag|tors|tor|fredag|fre|'
    r'lördag|lör|söndag|sön|monday|mon|tuesday|tue|wednesday|wed|thursday|'
    r'thu|friday|fri|saturday|sat|sunday|sun)(?![\p{L}])\s*[–—:-]\s*(.+)$',
    caseSensitive: false,
    unicode: true,
  );
  static const _weekdays = {
    'mån': Weekday.mo, 'mon': Weekday.mo, //
    'tis': Weekday.tu, 'tue': Weekday.tu,
    'ons': Weekday.we, 'wed': Weekday.we,
    'tor': Weekday.th, 'thu': Weekday.th,
    'fre': Weekday.fr, 'fri': Weekday.fr,
    'lör': Weekday.sa, 'sat': Weekday.sa,
    'sön': Weekday.su, 'sun': Weekday.su,
  };

  static final _leading = RegExp(r'^[^\p{L}\p{N}]+', unicode: true);
  static final _rule = RegExp(r'^[━─—=*_~·.\-\s]{3,}$');
  static final _bullet = RegExp(r'^[-–•*·]\s+');
  static final _numbered = RegExp(r'^(\d{1,2})[.)]\s+');
  static final _servings = RegExp(
    r'(\d+)\s*(?:portioner|portion|port\.?|personer|pers\.?|servings)\b',
    caseSensitive: false,
  );
  static final _minutes = RegExp(
    r'(\d+)(?:\s*[–-]\s*(\d+))?\s*(?:minuter|min\.?|minutes)(?![\p{L}])',
    caseSensitive: false,
    unicode: true,
  );
  static final _week = RegExp(
    r'(?<![\p{L}])(?:vecka|week|v\.?)\s*(\d{1,2})(?!\d)',
    caseSensitive: false,
    unicode: true,
  );
  static const _months = {
    'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'maj': 5, 'may': 5, //
    'jun': 6, 'jul': 7, 'aug': 8, 'sep': 9, 'okt': 10, 'oct': 10,
    'nov': 11, 'dec': 12,
  };
  static final _dayMonth = RegExp(
    r'(\d{1,2})(?:\s*[–-]\s*\d{1,2})?\.?\s+'
    r'(jan|feb|mar|apr|maj|may|jun|jul|aug|sep|okt|oct|nov|dec)\p{L}*',
    caseSensitive: false,
    unicode: true,
  );
  static final _method = RegExp(
    r'^(tillagning|gör så här|så gör du|instruktioner|method|instructions|'
    r'directions)$',
    caseSensitive: false,
  );
  static final _mainGroup = RegExp(
    r'^(ingredienser|ingredients|du behöver)$',
    caseSensitive: false,
  );

  /// Reads [text]. [today] (date fields) places a week number in the
  /// nearest year, or, with neither week nor date, picks the week: this one,
  /// or the next from Saturday on, when a menu is usually for the week ahead.
  static WeekMenu read(String text, {required DateTime today}) {
    final lines = text.split(RegExp(r'\r?\n'));
    final header = <String>[];
    final days = <Weekday, _Day>{};
    _Day? current;

    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (_rule.hasMatch(line)) {
        current = null;
        continue;
      }
      final plain = line.replaceFirst(_leading, '');
      if (!_bullet.hasMatch(line) && !_numbered.hasMatch(line)) {
        if (_dayLine.firstMatch(plain) case final m?) {
          final word = m.group(1)!.toLowerCase();
          final weekday = _weekdays[word.substring(0, 3)]!;
          current = days.putIfAbsent(weekday, () => _Day(weekday));
          current.titles.add(m.group(2)!.trim());
          continue;
        }
      }
      if (current == null) {
        if (days.isEmpty) header.add(plain);
        continue;
      }
      current.read(line);
    }

    final week = _firstWeek(header);
    final monday = _monday(header, week, today);
    return WeekMenu(
      week: week,
      dishes: [
        for (final d in Weekday.values)
          if (days[d] case final day?)
            day.dish(monday.add(Duration(days: d.index))),
      ],
    );
  }

  static int? _firstWeek(List<String> header) {
    for (final line in header) {
      if (_week.firstMatch(line) case final m?) {
        final n = int.parse(m.group(1)!);
        if (n >= 1 && n <= 53) return n;
      }
    }
    return null;
  }

  static DateTime _monday(List<String> header, int? week, DateTime today) {
    final day = DateTime.utc(today.year, today.month, today.day);
    DateTime mondayOf(DateTime d) =>
        d.subtract(Duration(days: d.weekday - DateTime.monday));

    for (final line in header) {
      if (_dayMonth.firstMatch(line) case final m?) {
        final month = _months[m.group(2)!.toLowerCase().substring(0, 3)]!;
        final dom = int.parse(m.group(1)!);
        final candidates = [
          for (final y in [day.year - 1, day.year, day.year + 1])
            DateTime.utc(y, month, dom),
        ];
        return mondayOf(_nearest(candidates, day));
      }
    }
    if (week != null) {
      final candidates = [
        for (final y in [day.year - 1, day.year, day.year + 1])
          _isoWeekMonday(y, week),
      ];
      return _nearest(candidates, day);
    }
    final thisMonday = mondayOf(day);
    return day.weekday >= DateTime.saturday
        ? thisMonday.add(const Duration(days: 7))
        : thisMonday;
  }

  static DateTime _isoWeekMonday(int year, int week) {
    // 4 January is always in week 1.
    final jan4 = DateTime.utc(year, 1, 4);
    final week1 = jan4.subtract(Duration(days: jan4.weekday - 1));
    final monday = week1.add(Duration(days: 7 * (week - 1)));
    assert(isoWeekNumber(monday) == week || week == 53);
    return monday;
  }

  static DateTime _nearest(List<DateTime> candidates, DateTime day) =>
      candidates.reduce(
          (a, b) => a.difference(day).abs() <= b.difference(day).abs() ? a : b);
}

class _Day {
  _Day(this.weekday);

  final Weekday weekday;
  final titles = <String>[];
  int? servings;
  int? minutes;
  final groups = <(String?, List<String>)>[];
  final steps = <String>[];
  final notes = <String>[];

  /// Under a method heading, everything is a step.
  bool inMethod = false;

  void read(String line) {
    if (line.endsWith(':') &&
        !WeekMenu._bullet.hasMatch(line) &&
        !WeekMenu._numbered.hasMatch(line)) {
      final name = line.substring(0, line.length - 1).trim();
      inMethod = WeekMenu._method.hasMatch(name);
      if (!inMethod) {
        groups.add((WeekMenu._mainGroup.hasMatch(name) ? null : name, []));
      }
      return;
    }
    if (WeekMenu._numbered.firstMatch(line) case final m?) {
      steps.add(line.substring(m.end).trim());
      return;
    }
    if (WeekMenu._bullet.firstMatch(line) case final m?) {
      final text = line.substring(m.end).trim();
      if (inMethod) {
        steps.add(text);
      } else {
        if (groups.isEmpty) groups.add((null, []));
        groups.last.$2.add(text);
      }
      return;
    }
    // "5 portioner | 25–30 minuter", before the dish's own lists start.
    if (servings == null &&
        minutes == null &&
        groups.isEmpty &&
        steps.isEmpty) {
      final s = WeekMenu._servings.firstMatch(line);
      final m = WeekMenu._minutes.firstMatch(line);
      if (s != null || (m != null && line.length < 40)) {
        servings = s == null ? null : int.parse(s.group(1)!);
        if (m != null) minutes = int.parse(m.group(2) ?? m.group(1)!);
        return;
      }
    }
    notes.add(line);
  }

  MenuDish dish(DateTime date) => MenuDish(
        weekday: weekday,
        date: date,
        title: _title(),
        servings: servings,
        minutes: minutes,
        groups: [
          for (final (name, lines) in groups)
            if (lines.isNotEmpty) MenuIngredientGroup(name, lines),
        ],
        steps: steps,
        notes: notes,
      );

  /// The first title not written in capitals; a shouted one in sentence
  /// case if that is all there is.
  String _title() {
    for (final t in titles) {
      if (t != t.toUpperCase()) return _capitalised(t);
    }
    final shouted = titles.first.toLowerCase();
    return _capitalised(shouted);
  }

  static String _capitalised(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}
