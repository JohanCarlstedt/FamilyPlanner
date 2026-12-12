import 'package:domain/domain.dart';
import 'package:family_data/family_data.dart';

import '../../membership/permissions_provider.dart';
import '../../reminders/reminder_notifications.dart';
import '../more/more_screen.dart';
import '../devices/add_device_screen.dart';
import '../../membership/membership.dart';
import '../../common/event_title.dart';
import '../../common/l10n.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../common/member_style.dart';
import '../events/event_detail_screen.dart';
import '../events/new_event_screen.dart';
import '../../common/clock.dart';
import '../../data/family_repository.dart';
import '../../data/store_providers.dart';
import '../events/occurrence_editing.dart';
import '../review/weekly_review_screen.dart';
import '../actions/actions_providers.dart';
import '../../integrations/weather.dart';
import '../../integrations/electricity.dart';
import '../electricity/electricity_price.dart' show showDayPrice;
import '../week/week_screen.dart' show weatherIcon;
import '../away/away_screen.dart';
import '../search/search_screen.dart';
import '../../common/app_update.dart';
import '../assistant/assistant_screen.dart';
import '../homework/homework_due.dart' show homeworkIcon;
import '../homework/homework_screen.dart';
import '../actions/actions_screen.dart';
import '../shopping/menu_screen.dart';
import '../shopping/shopping_providers.dart';
import '../inbox/inbox.dart';
import '../rewards/world_screen.dart' show JarCard;
import 'requests.dart';
import '../rewards/city_card.dart';
import 'activity_card.dart';
import 'today_providers.dart';

final _time = DateFormat('HH:mm');

/// Spec §10 screen 1: today's timeline in member colours, with the
/// unassigned-responsibility strip and conflicts surfaced above it (§5).
class TodayScreen extends ConsumerWidget {
  const TodayScreen({super.key});

  static const path = '/today';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = ref.watch(todayProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.tabToday),
        actions: [
          // Parents only for now: the assistant changes the calendar with
          // a parent's reach, and children's requests go through approval.
          if (ref.watch(membershipProvider).value?.isParent ?? false)
            IconButton(
              tooltip: context.l10n.assistantTitle,
              icon: const Icon(Icons.auto_awesome_outlined),
              onPressed: () => context.push(AssistantScreen.path),
            ),
          IconButton(
            tooltip: context.l10n.search,
            icon: const Icon(Icons.search),
            onPressed: () => context.push(SearchScreen.path),
          ),
        ],
        bottom: switch (today) {
          AsyncValue(:final value?) => _DateHeader(state: value),
          _ => null,
        },
      ),
      floatingActionButton: switch (ref.watch(permissionsProvider)) {
        final p when p.createEvents => FloatingActionButton.extended(
          onPressed: () =>
              context.go('${TodayScreen.path}/${NewEventScreen.segment}'),
          icon: const Icon(Icons.add),
          label: Text(
            p.createsRequests
                ? context.l10n.requestEvent
                : context.l10n.newEvent,
          ),
        ),
        _ => null,
      },
      body: Column(
        children: [
          const UpdateCard(),
          const _OneDeviceBanner(),
          const _NotificationsBanner(),
          Expanded(
            child: switch (today) {
              // Pull down: sync now, and fetch the linked calendars without
              // waiting out the three hours between fetches.
              AsyncValue(:final value?) => RefreshIndicator(
                onRefresh: () =>
                    ref.read(syncControllerProvider.notifier).refreshNow(),
                child: _TodayBody(state: value),
              ),
              AsyncValue(:final error?) => _Message(
                icon: Icons.error_outline,
                text: context.l10n.todayLoadFailed('$error'),
              ),
              _ => const Center(child: CircularProgressIndicator()),
            },
          ),
        ],
      ),
    );
  }
}

class _DateHeader extends ConsumerWidget implements PreferredSizeWidget {
  const _DateHeader({required this.state});

  final TodayState state;

  @override
  Size get preferredSize => const Size.fromHeight(28);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final local = state.local(state.now);
    final theme = Theme.of(context);
    // Wall-clock date, as the forecast keys its days and as dates travel
    // everywhere else here.
    final weather = ref
        .watch(weekWeatherProvider)
        .value?[DateTime.utc(local.year, local.month, local.day)];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Row(
        children: [
          Flexible(
            child: Text(
              '${DateFormat('EEEE d MMMM').format(local)} · '
              '${context.l10n.weekNumber(isoWeekNumber(local))}',
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          // Today's weather belongs on today's screen: whether a coat is
          // needed is a thing you decide in the morning, not by opening the
          // week.
          if (weather != null) ...[
            const Spacer(),
            Tooltip(
              message: context.l10n.weatherNearby,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    weatherIcon(weather.symbol),
                    size: 18,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    context.l10n.weatherDegrees(
                      weather.high.round(),
                      weather.low.round(),
                    ),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (weather.millimetres >= 0.5) ...[
                    const SizedBox(width: 6),
                    Text(
                      context.l10n.weatherMillimetres(
                        weather.millimetres.round(),
                      ),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Today, answer first (docs: the "answer first" layout, December 2026).
///
/// The order is the order of the questions a person brings to the screen:
/// how does my day look, does anything want me, what is next, and then the
/// day itself. Everything that only informs, however pleasant, goes below
/// the day: ten cards above the timeline used to push the day itself off
/// the screen on an ordinary phone.
class _TodayBody extends StatelessWidget {
  const _TodayBody({required this.state});

  final TodayState state;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final agenda = state.agenda;
    final nextUp = agenda.nextUp;
    final quiet =
        agenda.entries.isEmpty &&
        agenda.routines.isEmpty &&
        agenda.away.isEmpty;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
          children: [
            _DaySummaryCard(state: state),
            _NeedsYou(state: state),
            if (nextUp != null) ...[
              const SizedBox(height: 12),
              _NextUpCard(state: state, entry: nextUp),
            ],
            const SizedBox(height: 20),
            // The date is already in the bar above.
            _SectionHeader(label: l10n.todayHeading),
            for (final a in agenda.away) _AwayCard(state: state, absence: a),
            if (quiet)
              _Message(icon: Icons.wb_sunny_outlined, text: l10n.nothingToday)
            else
              ..._today(),
            const _AlsoToday(),
            ..._tomorrow(context),
            const _FamilyCorner(),
          ],
        ),
      ),
    );
  }

  /// Today's events and routines in start order, with a marker at the
  /// current time.
  List<Widget> _today() {
    final items = [...state.agenda.entries, ...state.agenda.routines]
      ..sort((a, b) => a.start.compareTo(b.start));

    final widgets = <Widget>[];
    var markerPlaced = false;
    for (final entry in items) {
      if (!markerPlaced && entry.start.isAfter(state.now)) {
        widgets.add(_NowMarker(label: _time.format(state.local(state.now))));
        markerPlaced = true;
      }
      widgets.add(_entry(entry));
    }
    // The "now" line belongs among today's events. On a day with none it
    // would sit under "nothing today" pointing at nothing.
    if (!markerPlaced && items.isNotEmpty) {
      widgets.add(_NowMarker(label: _time.format(state.local(state.now))));
    }
    return widgets;
  }

  /// Tomorrow, below today, so the screen covers the evening and the
  /// morning after it — which is the span anyone is actually planning
  /// around at six o'clock. Under its own heading rather than run together
  /// with today's, because "17:00 Football" means two different things
  /// depending on which day it is on. A quiet today must not hide a busy
  /// tomorrow.
  List<Widget> _tomorrow(BuildContext context) {
    final next = [...state.tomorrow.entries, ...state.tomorrow.routines]
      ..sort((a, b) => a.start.compareTo(b.start));
    if (next.isEmpty && state.tomorrow.away.isEmpty) return const [];
    return [
      const SizedBox(height: 24),
      _SectionHeader(
        label: context.l10n.tomorrow,
        day: state.local(state.now).add(const Duration(days: 1)),
      ),
      for (final a in state.tomorrow.away) _AwayCard(state: state, absence: a),
      for (final entry in next) _entry(entry),
    ];
  }

  Widget _entry(AgendaEntry entry) => entry.event.isRoutine
      ? _RoutineBand(state: state, entry: entry)
      : _EventTile(state: state, entry: entry);
}

/// Someone away, on the day it concerns.
class _AwayCard extends StatelessWidget {
  const _AwayCard({required this.state, required this.absence});

  final TodayState state;
  final Absence absence;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 12),
    color: Theme.of(context).colorScheme.tertiaryContainer,
    child: ListTile(
      leading: const Icon(Icons.luggage_outlined),
      title: Text(
        describeAbsence(context.l10n, absence, {
          for (final m in state.members.values) m.id: m.displayName,
        }),
      ),
    ),
  );
}

/// Everything that wants this person, not just their attention, in one
/// place under one count: clashes, events nobody is responsible for,
/// children's requests, and the inbox. Nothing at all when nothing waits,
/// so a calm day looks calm.
class _NeedsYou extends ConsumerWidget {
  const _NeedsYou({required this.state});

  final TodayState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isParent = ref.watch(membershipProvider).value?.isParent ?? false;
    final pending = isParent
        ? (ref.watch(requestsProvider).value ??
                  const <(String, RequestPayload)>[])
              .where((r) => r.$2.state == RequestState.pending)
              .length
        : 0;
    final count =
        state.agenda.conflicts.length +
        state.agenda.unassigned.length +
        pending +
        ref.watch(inboxProvider).length;

    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (count > 0)
          Padding(
            padding: const EdgeInsets.only(top: 16, bottom: 0),
            child: Row(
              children: [
                Icon(
                  Icons.priority_high_rounded,
                  size: 18,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(width: 6),
                Text(
                  context.l10n.needsYou(count),
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
            ),
          ),
        if (state.agenda.conflicts.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _ConflictCard(state: state),
          ),
        if (state.agenda.unassigned.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _UnassignedCard(state: state),
          ),
        // A child's own answered requests show here too: it is where they
        // look for the answer, though nothing waits on them.
        const RequestsCard(),
        const InboxCard(),
      ],
    );
  }
}

/// A day's heading: "Today" or "Tomorrow", and the date.
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.label, this.day});

  final String label;
  final DateTime? day;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Text(
            label,
            style: theme.textTheme.titleMedium?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
          const SizedBox(width: 8),
          if (day case final day?)
            Expanded(
              child: Text(
                DateFormat(
                  'EEEE d MMMM',
                  Localizations.localeOf(context).toLanguageTag(),
                ).format(day),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// What else today holds that is not on the clock: meals, my to-dos and
/// homework due soon, one chip each, a tap from their own screens. They
/// used to be three cards above the day; as chips they are still seen
/// without standing in front of it.
class _AlsoToday extends ConsumerWidget {
  const _AlsoToday();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(nowProvider).value;
    final membership = ref.watch(membershipProvider).value;
    if (now == null || membership == null) return const SizedBox();
    final l10n = context.l10n;
    final local = wallClock(now, familyTimeZone);
    final today = DateTime.utc(local.year, local.month, local.day);
    final members = ref.watch(membersProvider).value ?? const <Member>[];

    // Today's meals, in the day's order: dinner alone, or breakfast and
    // lunch too when the family plans them.
    final order = FamilySettings.allMealSlots;
    final meals = [
      for (final (_, m)
          in ref.watch(mealsProvider).value ?? const <(String, MealPayload)>[])
        if (m.date == today) m,
    ]..sort((a, b) => order.indexOf(a.slot).compareTo(order.indexOf(b.slot)));
    final recipes = <String, RecipePayload>{
      for (final (id, r)
          in ref.watch(recipesProvider).value ??
              const <(String, RecipePayload)>[])
        id: r,
    };

    // My to-dos due today or overdue (spec §3 "How actions surface").
    final due = dueFor(
      ref.watch(actionsProvider).value ?? const [],
      membership.memberId,
      instantOf(
        DateTime.utc(local.year, local.month, local.day + 1),
        familyTimeZone,
      ),
    );

    // Homework due in the next few days. A child sees their own; a parent
    // sees the children's, because the one person who might do something
    // about Thursday's glosor should not be the only one not told.
    // From the start of today only: weekly homework plans one object a
    // week and nobody ticks the old ones off, so counting everything
    // unfinished put "41 more" on a real phone.
    final startOfToday = instantOf(today, familyTimeZone);
    final childIds = {
      for (final m in members)
        if (m.isChild && m.isActive) m.id,
    };
    final soon = [
      for (final (_, h)
          in ref.watch(homeworkProvider).value ??
              const <(String, HomeworkPayload)>[])
        if ((membership.isParent
                ? childIds.contains(h.memberId)
                : h.memberId == membership.memberId) &&
            !h.finished &&
            h.dueAt != null &&
            !h.dueAt!.isBefore(startOfToday) &&
            h.dueAt!.isBefore(now.add(const Duration(days: 3))))
          h,
    ]..sort((a, b) => (a.dueAt ?? now).compareTo(b.dueAt ?? now));

    // The day's cheapest hour, while it is still ahead or under way: when
    // to run the dishwasher. Only when the family has turned prices on.
    final price = ref.watch(dayPriceProvider(today)).value;
    final wallNow = DateTime.utc(
      local.year,
      local.month,
      local.day,
      local.hour,
      local.minute,
    );
    final cheap =
        price != null &&
            price.cheapestFrom.add(const Duration(hours: 1)).isAfter(wallNow)
        ? price.cheapestFrom
        : null;

    final chips = <Widget>[
      for (final meal in meals)
        ActionChip(
          avatar: Icon(switch (meal.slot) {
            'breakfast' => Icons.free_breakfast_outlined,
            'lunch' => Icons.lunch_dining_outlined,
            _ => Icons.restaurant_outlined,
          }, size: 18),
          label: Text(
            [
              meal.partsOf(recipes).join(' + '),
              if (members.where((m) => m.id == meal.cookMemberId).firstOrNull
                  case final cook?)
                l10n.mealCookedBy(cook.displayName),
            ].join(' · '),
          ),
          // Today's week, not the one being planned: from Friday the menu
          // opens on the week ahead, and today is not in it.
          onPressed: () => context.go(MenuScreen.pathShowing(today)),
        ),
      if (cheap != null)
        ActionChip(
          avatar: const Icon(Icons.bolt, size: 18),
          label: Text(l10n.cheapPowerToday(_hourWindow(cheap))),
          onPressed: () => showDayPrice(context, today),
        ),
      if (due.isNotEmpty)
        ActionChip(
          avatar: const Icon(Icons.task_alt, size: 18),
          label: Text(
            due.length == 1 ? due.single.$2.title : l10n.todayTodos(due.length),
          ),
          onPressed: () =>
              context.go('${MoreScreen.path}/${ActionsScreen.segment}'),
        ),
      // One chip each, soonest first and named for a parent, because
      // "Glosor" alone does not say whose; enough to read at a glance
      // without turning the row into the homework screen.
      for (final h in soon.take(3))
        ActionChip(
          avatar: Icon(homeworkIcon(h), size: 18),
          label: Text(
            membership.isParent
                ? '${members.where((m) => m.id == h.memberId).firstOrNull?.displayName ?? ''}: ${h.title}'
                : h.title,
          ),
          onPressed: () =>
              context.go('${MoreScreen.path}/${HomeworkScreen.segment}'),
        ),
      if (soon.length > 3)
        ActionChip(
          label: Text(l10n.hwStripMore(soon.length - 3)),
          onPressed: () =>
              context.go('${MoreScreen.path}/${HomeworkScreen.segment}'),
        ),
    ];
    if (chips.isEmpty) return const SizedBox();

    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.alsoToday,
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: chips),
        ],
      ),
    );
  }
}

/// The family's own corner, below the days: the jar, the children's city,
/// "did you go?" for activities, and Friday's review of the week ahead.
/// Each draws nothing when it has nothing to say.
class _FamilyCorner extends StatelessWidget {
  const _FamilyCorner();

  static const cards = <Widget>[
    _ReviewCard(),
    ActivityCard(),
    CityCard(),
    JarCard(),
  ];

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.only(top: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: cards,
    ),
  );
}

/// The day in one line, at the top of the screen.
///
/// The same summary the morning notification sends, kept where it can be
/// read again at four in the afternoon: a notification is gone the moment
/// it is swiped, and "what is left of today" is a question asked more than
/// once a day. Everything under it is the detail; this is the answer.
class _DaySummaryCard extends ConsumerWidget {
  const _DaySummaryCard({required this.state});

  final TodayState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(membershipProvider).value?.memberId;
    final endOfToday = () {
      final local = state.local(state.now);
      return instantOf(
        DateTime.utc(local.year, local.month, local.day + 1),
        familyTimeZone,
      );
    }();
    final todos = me == null
        ? 0
        : dueFor(
            ref.watch(actionsProvider).value ?? const [],
            me,
            endOfToday,
          ).length;

    final summary = summariseDay(
      agenda: state.agenda,
      todos: todos,
      now: state.now,
    );
    final l10n = context.l10n;
    final theme = Theme.of(context);

    final parts = <String>[
      if (summary.isQuiet)
        l10n.summaryQuiet
      else ...[
        if (summary.events > 0) l10n.digestSummary(summary.events),
        if (summary.nextStart case final at?)
          l10n.summaryNextAt(_time.format(state.local(at))),
        if (summary.todos > 0) l10n.todayTodos(summary.todos),
        if (summary.wholeFamilyAway)
          l10n.summaryEveryoneAway
        else if (summary.awayMemberIds.isNotEmpty)
          l10n.summaryAway(
            state
                .membersOf(summary.awayMemberIds)
                .map((m) => m.displayName)
                .join(', '),
          ),
      ],
    ];
    // Children at the other home right now (spec §3 custody): part of
    // how the day looks, so it is said here rather than in a card of its
    // own. What wants a person goes under "Needs you" below.
    final wall = wallClock(state.now, familyTimeZone);
    final away = [
      for (final c in ref.watch(custodyProvider))
        if (!c.isHere(wall))
          l10n.custodyAway(
            state.members[c.childId]?.displayName ?? '',
            state.members[c.coParentId]?.displayName ?? l10n.custodyOtherHome,
          ),
    ];

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Card(
        margin: EdgeInsets.zero,
        color: theme.colorScheme.surfaceContainerHighest,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.summaryTitle,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              Text(parts.join(' · '), style: theme.textTheme.titleMedium),
              for (final line in away) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    Icon(
                      Icons.home_work_outlined,
                      size: 16,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        line,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String _range(TodayState state, AgendaEntry entry) =>
    '${_time.format(state.local(entry.start))}–'
    '${_time.format(state.local(entry.end))}';

class _UnassignedCard extends StatelessWidget {
  const _UnassignedCard({required this.state});

  final TodayState state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final entries = state.agenda.unassigned;
    return _WarningCard(
      icon: Icons.directions_car_outlined,
      color: scheme.tertiaryContainer,
      onColor: scheme.onTertiaryContainer,
      title: context.l10n.unassignedCount(entries.length),
      lines: [
        for (final e in entries)
          '${_time.format(state.local(e.start))}  ${e.event.title} · '
              '${state.membersOf(e.event.participantIds).map((m) => m.displayName).join(', ')}',
      ],
    );
  }
}

class _ConflictCard extends StatelessWidget {
  const _ConflictCard({required this.state});

  final TodayState state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    return _WarningCard(
      icon: Icons.warning_amber_rounded,
      color: scheme.errorContainer,
      onColor: scheme.onErrorContainer,
      title: l10n.doubleBooked,
      lines: [
        for (final c in state.agenda.conflicts)
          '${state.members[c.memberId]?.displayName ?? l10n.someone}: '
              '${l10n.overlaps(c.first.event.title, _range(state, c.first), c.second.event.title, _range(state, c.second))}',
      ],
    );
  }
}

class _WarningCard extends StatelessWidget {
  const _WarningCard({
    required this.icon,
    required this.color,
    required this.onColor,
    required this.title,
    required this.lines,
  });

  final IconData icon;
  final Color color;
  final Color onColor;
  final String title;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      color: color,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: onColor),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: text.titleSmall?.copyWith(color: onColor)),
                  const SizedBox(height: 4),
                  for (final line in lines)
                    Text(
                      line,
                      style: text.bodyMedium?.copyWith(color: onColor),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NextUpCard extends StatelessWidget {
  const _NextUpCard({required this.state, required this.entry});

  final TodayState state;
  final AgendaEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final event = entry.event;
    final participants = state.membersOf(event.participantIds);

    return Card(
      margin: EdgeInsets.zero,
      color: scheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.l10n.nextUp(
                _until(context.l10n, entry.start.difference(state.now)),
              ),
              style: theme.textTheme.labelLarge?.copyWith(
                color: scheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              event.title,
              style: theme.textTheme.headlineSmall?.copyWith(
                color: scheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              [_range(state, entry), ?event.location].join(' · '),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                MemberAvatars(
                  members: participants,
                  colors: state.colors,
                  initials: state.initials,
                  size: 28,
                ),
                const Spacer(),
                _Responsible(state: state, event: event),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String _until(AppLocalizations l10n, Duration d) {
    if (d.inMinutes < 1) return l10n.startingNow;
    if (d.inMinutes < 60) return l10n.inMinutes(d.inMinutes);
    final minutes = d.inMinutes % 60;
    return minutes == 0
        ? l10n.inHours(d.inHours)
        : l10n.inHoursMinutes(d.inHours, minutes);
  }
}

class _EventTile extends StatelessWidget {
  const _EventTile({required this.state, required this.entry});

  final TodayState state;
  final AgendaEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final event = entry.event;
    final participants = state.membersOf(event.participantIds);
    final isPast = !entry.end.isAfter(state.now);
    final cancelled = event.isCancelled;
    final stripe = participants.isEmpty
        ? [theme.colorScheme.outline]
        : [for (final m in participants) state.colors[m.id]!];

    final tile = Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 52,
              child: Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _time.format(state.local(entry.start)),
                      style: theme.textTheme.labelLarge,
                    ),
                    Text(
                      _time.format(state.local(entry.end)),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: Card(
                margin: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // One colour segment per member, so shared events read as
                    // shared at a glance.
                    SizedBox(
                      width: 6,
                      child: Column(
                        children: [
                          for (final color in stripe)
                            Expanded(
                              // A childless ColoredBox collapses to zero
                              // width; SizedBox.expand gives it the stripe's.
                              child: ColoredBox(
                                color: color,
                                child: const SizedBox.expand(),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              shownTitle(context, event, entry.start),
                              style: theme.textTheme.titleMedium?.copyWith(
                                decoration: cancelled
                                    ? TextDecoration.lineThrough
                                    : null,
                              ),
                            ),
                            if (cancelled ||
                                event.location != null ||
                                event.status == EventStatus.pendingApproval)
                              Text(
                                event.status == EventStatus.pendingApproval
                                    ? context.l10n.waitingForParent
                                    : cancelled
                                    ? context.l10n.cancelled
                                    : event.location!,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: cancelled
                                      ? theme.colorScheme.error
                                      : theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                MemberAvatars(
                                  members: participants,
                                  colors: state.colors,
                                  initials: state.initials,
                                ),
                                const Spacer(),
                                if (!cancelled)
                                  _Responsible(state: state, event: event),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );

    return InkWell(
      onTap: () => context.push(
        EventDetailScreen.pathFor(event.id, at: entry.occurrence.originalStart),
      ),
      child: Opacity(opacity: isPast || cancelled ? 0.55 : 1, child: tile),
    );
  }
}

/// Who's accountable, or a warning when a child's event has no one.
class _Responsible extends StatelessWidget {
  const _Responsible({required this.state, required this.event});

  final TodayState state;
  final CalendarEvent event;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final responsible = state.members[event.responsibleMemberId];
    if (responsible == null) {
      final involvesChild = state
          .membersOf(event.participantIds)
          .any((m) => m.isChild);
      if (!involvesChild) return const SizedBox.shrink();
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.help_outline, size: 16, color: theme.colorScheme.error),
          const SizedBox(width: 4),
          Text(
            context.l10n.noOneResponsible,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ],
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.directions_car_outlined,
          size: 16,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 4),
        Text(responsible.displayName, style: theme.textTheme.labelMedium),
      ],
    );
  }
}

/// Routine blocks are background, not events: a quiet band, no card (§5).
class _RoutineBand extends StatelessWidget {
  const _RoutineBand({required this.state, required this.entry});

  final TodayState state;
  final AgendaEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final isPast = !entry.end.isAfter(state.now);
    return Opacity(
      opacity: isPast ? 0.55 : 1,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            SizedBox(
              width: 52,
              child: Text(
                _time.format(state.local(entry.start)),
                style: theme.textTheme.labelMedium?.copyWith(color: muted),
              ),
            ),
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.6,
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Text(
                      entry.event.title,
                      style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                    ),
                    const Spacer(),
                    MemberAvatars(
                      members: state.membersOf(entry.event.participantIds),
                      colors: state.colors,
                      initials: state.initials,
                      size: 18,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NowMarker extends StatelessWidget {
  const _NowMarker({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.error;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          SizedBox(
            width: 52,
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelMedium
                  ?.copyWith(color: color, fontWeight: FontWeight.w600),
            ),
          ),
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          Expanded(child: Divider(color: color, thickness: 1.5, height: 1)),
        ],
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Spec §9: a family whose only keys live on one phone is one dropped phone
/// from losing everything. Shown to parents until a second device holds them.
class _OneDeviceBanner extends ConsumerWidget {
  const _OneDeviceBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final membership = ref.watch(membershipProvider).value;
    if (membership == null ||
        !membership.isParent ||
        // Exactly one: this device, and nothing else holds the keys.
        membership.trusted.length != 1) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.key_outlined, color: scheme.onSecondaryContainer),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    context.l10n.oneDeviceWarning,
                    style: TextStyle(color: scheme.onSecondaryContainer),
                  ),
                ),
              ],
            ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                onPressed: () =>
                    context.go('${MoreScreen.path}/${AddDeviceScreen.segment}'),
                child: Text(context.l10n.addDevice),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Whether this device may show notifications; re-read after asking.
final notificationsAllowedProvider = FutureProvider<bool>(
  (ref) => ReminderNotifications.allowed(),
);

/// Spec §9: ask for notifications once there's a reason, with the reason.
/// Every family has one: the default reminders need no setting up.
class _NotificationsBanner extends ConsumerWidget {
  const _NotificationsBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(notificationsAllowedProvider).value ?? true) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      color: scheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.notifications_off_outlined,
                  color: scheme.onTertiaryContainer,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    context.l10n.notificationsOff,
                    style: TextStyle(color: scheme.onTertiaryContainer),
                  ),
                ),
              ],
            ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                onPressed: () async {
                  await ReminderNotifications.requestPermission();
                  ref.invalidate(notificationsAllowedProvider);
                },
                child: Text(context.l10n.turnOn),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// From Friday to Sunday, for parents: the week ahead wants a look (spec §10
/// "The weekly review").
class _ReviewCard extends ConsumerWidget {
  const _ReviewCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(nowProvider).value;
    final isParent = ref.watch(membershipProvider).value?.isParent ?? false;
    final review = ref.watch(weeklyReviewProvider).value;
    if (now == null || review == null || !isParent) return const SizedBox();
    if (wallClock(now, familyTimeZone).weekday < DateTime.friday) {
      return const SizedBox();
    }
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Card(
        margin: EdgeInsets.zero,
        color: theme.colorScheme.secondaryContainer,
        child: ListTile(
          leading: const Icon(Icons.checklist_rtl),
          title: Text(l10n.reviewPlanCard(review.weekNumber)),
          subtitle: Text(l10n.reviewPlanCardBody(review.needsAttention)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () =>
              context.go('${MoreScreen.path}/${WeeklyReviewScreen.segment}'),
        ),
      ),
    );
  }
}

/// "13:00–14:00", or "08:15–09:15" when the cheapest hour starts on a
/// quarter: the same hour the price sheet shows.
String _hourWindow(DateTime from) {
  String two(int n) => n.toString().padLeft(2, '0');
  final until = from.add(const Duration(hours: 1));
  return '${two(from.hour)}:${two(from.minute)}–'
      '${two(until.hour)}:${two(until.minute)}';
}
