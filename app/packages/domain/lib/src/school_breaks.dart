import 'absence.dart';

/// School breaks as the municipalities publish them, bundled with the app
/// so a family picks its kommun once and has the year's lov without
/// typing dates. Only Västra Götaland so far, and only sportlov 2027:
/// the rest of the county's breaks and other counties can be added here
/// as data.
///
/// Source: the municipalities' school calendars as collected by
/// semesterkollen.se and dennavecka.se (checked 2026-12-12). Where one
/// says preliminary, or they disagree, the break is marked [preliminary]
/// and the screen says to check with the school.
enum SchoolBreakKind { sportlov, pasklov, hostlov, jullov, sommarlov }

class SchoolBreak {
  const SchoolBreak({
    required this.kind,
    required this.municipality,
    required this.startsOn,
    required this.endsOn,
    this.preliminary = false,
  });

  final SchoolBreakKind kind;
  final String municipality;

  /// First and last school day off, inclusive, as `DateTime.utc` date
  /// fields (invariant 4).
  final DateTime startsOn;
  final DateTime endsOn;

  /// Not yet confirmed by the municipality itself.
  final bool preliminary;
}

/// The county's 49 municipalities, in Swedish alphabetical order.
const westGothiaMunicipalities = [
  'Ale', 'Alingsås', 'Bengtsfors', 'Bollebygd', 'Borås', 'Dals-Ed', //
  'Essunga', 'Falköping', 'Färgelanda', 'Grästorp', 'Gullspång', //
  'Göteborg', 'Götene', 'Herrljunga', 'Hjo', 'Härryda', 'Karlsborg', //
  'Kungälv', 'Lerum', 'Lidköping', 'Lilla Edet', 'Lysekil', 'Mariestad', //
  'Mark', 'Mellerud', 'Munkedal', 'Mölndal', 'Orust', 'Partille', 'Skara', //
  'Skövde', 'Sotenäs', 'Stenungsund', 'Strömstad', 'Svenljunga', 'Tanum', //
  'Tibro', 'Tidaholm', 'Tjörn', 'Tranemo', 'Trollhättan', 'Töreboda', //
  'Uddevalla', 'Ulricehamn', 'Vara', 'Vårgårda', 'Vänersborg', 'Åmål', //
  'Öckerö',
];

// Sportlov 2027 by ISO week. Most of the county has week 7; Fyrbodal
// week 8; northern Dalsland week 9.
const _sportlov2027Week8 = {
  'Dals-Ed', 'Färgelanda', 'Lysekil', 'Mellerud', 'Munkedal', 'Orust', //
  'Sotenäs', 'Strömstad', 'Tanum', 'Trollhättan', 'Uddevalla', //
  'Vänersborg',
};
const _sportlov2027Week9 = {'Bengtsfors', 'Åmål'};

// Bengtsfors and Åmål are marked preliminary; Munkedal has not
// published, and week 8 is its neighbours' week.
const _preliminary = {'Bengtsfors', 'Åmål', 'Munkedal'};

/// The bundled breaks for [municipality], earliest first; none for a
/// municipality not in the table.
List<SchoolBreak> schoolBreaksFor(String municipality) {
  if (!westGothiaMunicipalities.contains(municipality)) return const [];
  final monday = _sportlov2027Week9.contains(municipality)
      ? DateTime.utc(2027, 3, 1)
      : _sportlov2027Week8.contains(municipality)
          ? DateTime.utc(2027, 2, 22)
          : DateTime.utc(2027, 2, 15);
  return [
    SchoolBreak(
      kind: SchoolBreakKind.sportlov,
      municipality: municipality,
      startsOn: monday,
      endsOn: DateTime.utc(monday.year, monday.month, monday.day + 4),
      preliminary: _preliminary.contains(municipality),
    ),
  ];
}

/// One weekday of a break and the adults who are off on it.
class BreakDay {
  const BreakDay(this.day, this.adultsOff);

  /// As `DateTime.utc` date fields.
  final DateTime day;
  final Set<String> adultsOff;

  /// No adult off: someone has to take the day, or the children need
  /// somewhere to be.
  bool get uncovered => adultsOff.isEmpty;
}

/// For each weekday of [schoolBreak], which of [adults] have an absence
/// covering it. Absences in [schoolBreakIds] are the breaks themselves
/// and say nothing about who is home.
List<BreakDay> coverBreak(
  SchoolBreak schoolBreak, {
  required Set<String> adults,
  required Iterable<Absence> absences,
  Set<String> schoolBreakIds = const {},
}) {
  final days = <BreakDay>[];
  for (var d = schoolBreak.startsOn;
      !d.isAfter(schoolBreak.endsOn);
      d = DateTime.utc(d.year, d.month, d.day + 1)) {
    if (d.weekday > DateTime.friday) continue;
    final off = <String>{
      for (final a in absences)
        if (!schoolBreakIds.contains(a.id) && a.coversDay(d))
          for (final adult in adults)
            if (a.memberIds.contains(adult)) adult,
    };
    days.add(BreakDay(d, off));
  }
  return days;
}

String _date(DateTime d) => '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// The name an id is derived from (UUIDv5), so two phones adding the
/// same break, or the same parent taking the same day, write one object.
String breakKey(SchoolBreak b) =>
    'school-break/${b.municipality}/${b.kind.name}/${_date(b.startsOn)}';

String dayOffKey(String memberId, DateTime day) =>
    'day-off/$memberId/${_date(day)}';
