import 'package:domain/domain.dart';
import 'package:family_data/family_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../common/clock.dart';
import '../../common/l10n.dart';
import '../events/occurrence_editing.dart' show wallClock;
import '../../data/family_repository.dart';
import '../../data/store_providers.dart';
import '../../membership/membership.dart';

/// The absences with their payloads: whether one is a school break lives
/// there, not on the domain object.
final absenceRowsProvider = StreamProvider<List<(String, AbsencePayload)>>((
  ref,
) async* {
  final store = await ref.watch(familyStoreProvider.future);
  yield* store.watchAbsences();
});

/// School breaks (More > Lov): the family picks its kommun once, adds the
/// bundled breaks for the children, and sees for each weekday of a break
/// which adult is off, so the days nobody has taken show up while there
/// is still time to do something about them.
///
/// Everything is an ordinary absence (kind 24): the break is one for the
/// children with `schoolBreak` set, pausing routines as the away screen
/// does for a break; a parent taking a day is a one-day absence for that
/// parent that pauses nothing.
class SchoolBreaksScreen extends ConsumerWidget {
  const SchoolBreaksScreen({super.key});

  static const segment = 'school-breaks';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final settings = ref.watch(settingsProvider).value;
    final municipality = settings?.municipality;
    final now = ref.watch(nowProvider).value ?? DateTime.now().toUtc();
    final local = wallClock(now, familyTimeZone);
    final today = DateTime.utc(local.year, local.month, local.day);
    final upcoming = municipality == null
        ? const <SchoolBreak>[]
        : [
            for (final b in schoolBreaksFor(municipality))
              if (!b.endsOn.isBefore(today)) b,
          ];

    return Scaffold(
      appBar: AppBar(title: Text(l10n.schoolBreaks)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          _MunicipalityPicker(current: municipality),
          const SizedBox(height: 16),
          if (municipality != null && upcoming.isEmpty)
            Text(l10n.breakNone(municipality)),
          for (final b in upcoming) _BreakCard(schoolBreak: b),
        ],
      ),
    );
  }
}

class _MunicipalityPicker extends ConsumerWidget {
  const _MunicipalityPicker({required this.current});

  final String? current;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final parent = ref.watch(membershipProvider).value?.isParent ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownButtonFormField<String>(
          initialValue: current,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: l10n.municipality,
            hintText: l10n.chooseMunicipality,
          ),
          items: [
            for (final m in westGothiaMunicipalities)
              DropdownMenuItem(value: m, child: Text(m)),
          ],
          onChanged: !parent
              ? null
              : (m) async {
                  final settings = ref.read(settingsProvider).value;
                  if (settings == null || m == null) return;
                  final store = await ref.read(familyStoreProvider.future);
                  await store.saveSettings(
                    settings.copyWith(municipality: () => m),
                  );
                  ref.read(syncControllerProvider.notifier).syncNow();
                },
        ),
        const SizedBox(height: 4),
        Text(
          l10n.municipalityHint,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

String breakName(AppLocalizations l10n, SchoolBreakKind kind) => switch (kind) {
  SchoolBreakKind.sportlov => l10n.breakSportlov,
  SchoolBreakKind.pasklov => l10n.breakPasklov,
  SchoolBreakKind.hostlov => l10n.breakHostlov,
  SchoolBreakKind.jullov => l10n.breakJullov,
  SchoolBreakKind.sommarlov => l10n.breakSommarlov,
};

class _BreakCard extends ConsumerWidget {
  const _BreakCard({required this.schoolBreak});

  final SchoolBreak schoolBreak;

  bool _isThisBreak(AbsencePayload a) =>
      a.schoolBreak &&
      a.startsOn == schoolBreak.startsOn &&
      a.endsOn == schoolBreak.endsOn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toString();
    final membership = ref.watch(membershipProvider).value;
    final me = membership?.memberId;
    final parent = membership?.isParent ?? false;
    final members = ref.watch(membersProvider).value ?? const <Member>[];
    final adults = [
      for (final m in members)
        if (m.isParent && m.isActive) m,
    ];
    final rows =
        ref.watch(absenceRowsProvider).value ??
        const <(String, AbsencePayload)>[];
    final added = rows.any((r) => _isThisBreak(r.$2));
    final days = coverBreak(
      schoolBreak,
      adults: {for (final a in adults) a.id},
      absences: [for (final (id, a) in rows) ?a.toDomain(id)],
      schoolBreakIds: {
        for (final (id, a) in rows)
          if (a.schoolBreak) id,
      },
    );
    final uncovered = days.where((d) => d.uncovered).length;
    final name = breakName(l10n, schoolBreak.kind);
    final range =
        '${DateFormat.MMMd(locale).format(schoolBreak.startsOn)}–'
        '${DateFormat.MMMd(locale).format(schoolBreak.endsOn)}';

    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name, style: theme.textTheme.titleMedium),
            Text(
              '$range · ${l10n.weekNumber(isoWeekNumber(schoolBreak.startsOn))}',
            ),
            if (schoolBreak.preliminary)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  l10n.breakPreliminary,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
            const SizedBox(height: 8),
            if (added)
              Row(
                children: [
                  Icon(Icons.check, size: 18, color: theme.colorScheme.primary),
                  const SizedBox(width: 6),
                  Flexible(child: Text(l10n.breakAdded)),
                ],
              )
            else if (parent)
              FilledButton.tonalIcon(
                icon: const Icon(Icons.school_outlined),
                label: Text(l10n.breakAdd),
                onPressed: () => _add(ref, name),
              ),
            if (uncovered > 0)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  l10n.breakUncovered(uncovered),
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
            const Divider(height: 24),
            for (final d in days)
              _DayRow(
                day: d,
                adults: adults,
                me: parent ? me : null,
                myDayOff: me == null ? null : _dayOffOf(rows, me, d.day),
                breakName: name,
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _add(WidgetRef ref, String name) async {
    final children = {
      for (final m in ref.read(membersProvider).value ?? const <Member>[])
        if (m.isChild && m.isActive) m.id,
    };
    final store = await ref.read(familyStoreProvider.future);
    await store.saveAbsence(
      AbsencePayload.write(
        title: name,
        startsOn: schoolBreak.startsOn,
        endsOn: schoolBreak.endsOn,
        memberIds: children,
        // A break pauses school, not football (spec §5), as the away
        // screen's own breaks do.
        suppressKinds: const {EventKind.routine},
        schoolBreak: true,
      ),
    );
    ref.read(syncControllerProvider.notifier).syncNow();
  }
}

/// The one-day absence that is [me] taking [day], if there is one: for
/// me alone, that day alone, pausing nothing.
String? _dayOffOf(
  List<(String, AbsencePayload)> rows,
  String me,
  DateTime day,
) {
  for (final (id, a) in rows) {
    if (!a.schoolBreak &&
        a.startsOn == day &&
        a.endsOn == day &&
        a.suppressKinds.isEmpty &&
        a.memberIds.length == 1 &&
        a.memberIds.contains(me)) {
      return id;
    }
  }
  return null;
}

class _DayRow extends ConsumerWidget {
  const _DayRow({
    required this.day,
    required this.adults,
    required this.me,
    required this.myDayOff,
    required this.breakName,
  });

  final BreakDay day;
  final List<Member> adults;

  /// Who would take the day from this phone; null for a child's phone.
  final String? me;

  /// The absence that is me taking it already, if I have.
  final String? myDayOff;
  final String breakName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toString();
    final names = [
      for (final a in adults)
        if (day.adultsOff.contains(a.id)) a.displayName,
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 88,
            child: Text(
              DateFormat.MEd(locale).format(day.day),
              style: theme.textTheme.labelLarge,
            ),
          ),
          Expanded(
            child: Text(
              names.isEmpty
                  ? l10n.breakNobodyOff
                  : l10n.breakOff(names.join(', ')),
              style: names.isEmpty
                  ? TextStyle(color: theme.colorScheme.error)
                  : null,
            ),
          ),
          if (me case final me?)
            FilterChip(
              label: Text(l10n.breakTakeDay),
              selected: myDayOff != null,
              onSelected: (take) =>
                  _take(ref, me, take, l10n.breakDayOffTitle(breakName)),
            ),
        ],
      ),
    );
  }

  Future<void> _take(WidgetRef ref, String me, bool take, String title) async {
    final store = await ref.read(familyStoreProvider.future);
    if (take) {
      await store.saveAbsence(
        AbsencePayload.write(
          title: title,
          startsOn: day.day,
          endsOn: day.day,
          memberIds: {me},
          // Off work, not away: the day's events stay as they are.
          suppressKinds: const {},
        ),
      );
    } else if (myDayOff case final id?) {
      await store.delete(ObjectKind.absence, id);
    }
    ref.read(syncControllerProvider.notifier).syncNow();
  }
}
