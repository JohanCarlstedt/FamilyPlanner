import 'package:domain/domain.dart';
import 'package:family_data/family_data.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:uuid/uuid.dart';

import '../data/family_repository.dart';
import 'assistant_tools.dart';

/// The assistant's tools over the family's encrypted store: what this phone
/// may decrypt, it may tell the assistant; what it may write, it may write
/// once the person has confirmed.
class StoreAgenda implements FamilyAgenda {
  StoreAgenda(this._store, this._repository, {this._me});

  final FamilyStore _store;
  final FamilyRepository _repository;

  /// The member using the app: a to-do for no one else is theirs.
  final String? _me;

  String get _zone => _repository.timeZone;

  @override
  Future<Map<String, String>> memberNames() async => {
    for (final m in await _repository.watchMembers().first) m.id: m.displayName,
  };

  @override
  Future<List<EventView>> events(DateTime from, DateTime to) async {
    final location = tz.getLocation(_zone);
    final start = tz.TZDateTime(location, from.year, from.month, from.day);
    final end = tz.TZDateTime(location, to.year, to.month, to.day + 1);
    final names = await memberNames();
    const expander = RecurrenceExpander();
    final out = <EventView>[];
    for (final event in await _repository.watchEvents().first) {
      if (event.isCancelled) continue;
      for (final o in expander.expand(
        event.series,
        start.toUtc(),
        end.toUtc(),
      )) {
        final shown = event.forOccurrence(o);
        out.add(
          EventView(
            id: event.id,
            title: shown.title,
            start: _wallClock(o.start, location),
            end: _wallClock(o.end, location),
            repeats: event.series.rule != null,
            who: [for (final id in shown.participantIds) ?names[id]],
            where: shown.location,
          ),
        );
      }
    }
    return out..sort((a, b) => a.start.compareTo(b.start));
  }

  @override
  Future<EventView?> event(String id) async {
    final event = (await _repository.watchEvents().first)
        .where((e) => e.id == id)
        .firstOrNull;
    if (event == null) return null;
    final names = await memberNames();
    final s = event.series.localStart;
    final payload = await _store.payloadOf(id);
    return EventView(
      id: id,
      title: event.title,
      start: s,
      end: s.add(event.series.duration),
      repeats: event.series.rule != null,
      linked: payload?.nested('source') != null,
      who: [for (final p in event.participantIds) ?names[p]],
      where: event.location,
    );
  }

  @override
  Future<List<Map<String, Object?>>> meals(DateTime from, DateTime to) async {
    final recipes = {
      for (final (id, r) in await _store.watchRecipes().first) id: r,
    };
    final out = <(DateTime, Map<String, Object?>)>[];
    for (final (_, meal) in await _store.watchMeals().first) {
      final date = meal.date;
      if (date == null || date.isBefore(from) || date.isAfter(to)) continue;
      final ingredients = [
        for (final r in meal.recipes) ...?recipes[r.recipeId]?.ingredients,
      ];
      out.add((
        date,
        {
          'date': EventView.dateText(date),
          'slot': meal.slot,
          'title':
              meal.title ??
              [
                for (final r in meal.recipes)
                  r.title ?? recipes[r.recipeId]?.title ?? '',
              ].where((t) => t.isNotEmpty).join(', '),
          'servings': ?meal.servings,
          if (ingredients.isNotEmpty) 'ingredients': ingredients,
        },
      ));
    }
    out.sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final (_, m) in out) m];
  }

  @override
  Future<Map<DateTime, String>> dinners(Iterable<DateTime> dates) async {
    final wanted = dates.toSet();
    return {
      for (final (_, meal) in await _store.watchMeals().first)
        if (meal.date case final d? when wanted.contains(d))
          if (meal.slot == 'dinner' && (meal.title ?? '').isNotEmpty)
            d: meal.title!,
    };
  }

  @override
  Future<String> createEvent(EventDraft draft) => _store.saveEvent(
    EventPayload.write(
      title: draft.title,
      kind: EventKind.appointment,
      localStart: draft.start,
      duration: Duration(minutes: draft.minutes),
      timeZone: _zone,
      participantIds: draft.participants,
      location: draft.location,
      notes: draft.notes,
    ),
  );

  @override
  Future<void> updateEvent(String id, EventChange change) async {
    final payload = await _oneOff(id);
    final old = EventPayload.read(payload);
    final was = old.localStart!;
    final date = change.date ?? was;
    final (hour, minute) = change.time ?? (was.hour, was.minute);
    await _store.saveEvent(
      id: id,
      // From the stored payload, so every field this code does not know
      // about survives (invariant 3).
      EventPayload.write(
        existing: payload,
        title: change.title ?? old.title,
        kind: old.kind,
        localStart: DateTime.utc(date.year, date.month, date.day, hour, minute),
        duration: change.minutes == null
            ? old.duration
            : Duration(minutes: change.minutes!),
        timeZone: old.timeZone,
        status: old.status,
        visibility: old.visibility,
        participantIds: old.participantIds,
        responsibleMemberId: old.responsibleMemberId,
        location: change.location ?? old.location,
        placeId: change.location == null ? old.placeId : null,
        notes: change.notes ?? old.notes,
        reminders: old.reminders,
      ),
    );
  }

  @override
  Future<void> deleteEvent(String id) async {
    await _oneOff(id);
    await _store.softDeleteEvent(id);
  }

  /// The stored payload of a one-off event: a repeating one is changed in
  /// the calendar, where the person chooses which occurrences.
  Future<Payload> _oneOff(String id) async {
    final payload = await _store.payloadOf(id);
    if (payload == null) throw ToolInputError('no event with id $id');
    final event = EventPayload.read(payload);
    if (event.isDeleted) throw ToolInputError('no event with id $id');
    if (event.rule != null) {
      throw const ToolInputError('a repeating event cannot be changed here');
    }
    if (payload.nested('source') != null) {
      throw const ToolInputError(
        'this event comes from a linked calendar and is changed there',
      );
    }
    if (event.localStart == null) {
      throw ToolInputError('the event $id has no start time');
    }
    return payload;
  }

  @override
  Future<void> addMeals(List<MealDraft> meals) async {
    final recipes = await _store.watchRecipes().first;
    final existing = await _store.watchMeals().first;
    for (final m in meals) {
      String? recipeId;
      if (m.ingredients.isNotEmpty) {
        // The same dish again reuses the family's recipe, notes and all,
        // rather than filing a second copy.
        recipeId = recipes
            .where((r) => r.$2.title.toLowerCase() == m.title.toLowerCase())
            .map((r) => r.$1)
            .firstOrNull;
        recipeId ??= await _store.saveRecipe(
          RecipePayload.write(
            title: m.title,
            ingredients: m.ingredients,
            servings: m.servings,
            minutes: m.minutes,
            notes: m.method,
          ),
        );
      }
      final dinner = existing
          .where((e) => e.$2.date == m.date && e.$2.slot == 'dinner')
          .firstOrNull;
      await _store.saveMeal(
        MealPayload.write(
          existing: dinner?.$2.payload,
          date: m.date,
          slot: 'dinner',
          title: m.title,
          servings: m.servings ?? dinner?.$2.servings,
          cookMemberId: dinner?.$2.cookMemberId,
          recipes: [if (recipeId != null) MealRecipe(recipeId: recipeId)],
        ),
        id: dinner?.$1,
      );
    }
  }

  static DateTime _wallClock(DateTime utc, tz.Location location) {
    final t = tz.TZDateTime.from(utc, location);
    return DateTime.utc(t.year, t.month, t.day, t.hour, t.minute);
  }

  Future<List<(String, ShoppingListPayload)>> _lists() async => [
    for (final l in await _store.watchShoppingLists().first)
      if (l.$2.state == ShoppingListState.active) l,
  ];

  @override
  Future<List<Map<String, Object?>>> shopping() async {
    final lists = await _lists();
    final names = await memberNames();
    final items = await _store.watchShoppingItems().first;
    return [
      for (final (id, list) in lists)
        {
          'name': list.name,
          'kind': list.kind.name,
          'still_needed': [
            for (final (_, i) in items)
              if (i.listId == id &&
                  (i.state == ItemState.needed || i.state == ItemState.ordered))
                {
                  'item': i.describe(),
                  if (i.forMember case final m?) 'for': names[m] ?? m,
                  'size': ?i.size,
                  if (i.state == ItemState.ordered) 'ordered': true,
                },
          ],
        },
    ];
  }

  @override
  Future<List<PlannedItem>> planShopping(List<ShoppingAsk> asks) async {
    final lists = await _lists();
    final food = lists
        .where((l) => l.$2.kind == ShoppingListKind.food)
        .firstOrNull;
    final things = lists
        .where((l) => l.$2.kind == ShoppingListKind.things)
        .firstOrNull;
    final members = [
      for (final m in await _repository.watchMembers().first)
        if (m.role != MemberRole.helper && m.endedAt == null)
          (m.id, m.displayName),
    ];
    final cards = {
      for (final (id, p) in await _store.watchProfiles().first)
        if (p.endedAt == null) id: p.sizes,
    };
    final unknown = <String>[];
    final out = <PlannedItem>[];
    for (final ask in asks) {
      String? memberId;
      String? memberName;
      if (ask.forName case final name?) {
        final n = name.toLowerCase();
        final match = members
            .where(
              (m) =>
                  m.$2.toLowerCase() == n ||
                  m.$2.toLowerCase().split(' ').first == n,
            )
            .firstOrNull;
        if (match == null) {
          unknown.add(name);
          continue;
        }
        (memberId, memberName) = match;
      }
      // The same rule as the voice inbox: a thing for someone, or plainly
      // a thing (shoes, a school bag), goes on the things list when the
      // family has one; food goes on the food list.
      final isThing =
          memberId != null ||
          (guessThingCategory(ask.text) != ThingCategory.other &&
              IngredientCatalogue.swedish.match(ask.text) == null);
      final target = isThing && things != null ? things : food;
      if (target == null) {
        throw const ToolInputError(
          'The family has no shopping list yet. Tell the person to make one '
          'under Shopping first.',
        );
      }
      final thing = target.$2.kind == ShoppingListKind.things;
      out.add(
        PlannedItem(
          text: ask.text,
          listId: target.$1,
          listName: target.$2.name,
          thing: thing,
          memberId: memberId,
          memberName: memberName,
          size: thing && memberId != null
              ? sizeFor(ask.text, cards[memberId] ?? const [])?.value
              : null,
        ),
      );
    }
    if (unknown.isNotEmpty) {
      throw ToolInputError(
        'No member called ${unknown.join(', ')}. The members are: '
        '${[for (final m in members) m.$2].join(', ')}.',
      );
    }
    return out;
  }

  @override
  Future<void> addShopping(List<PlannedItem> items) async {
    for (final item in items.where((i) => i.thing)) {
      await _store.saveShoppingItem(
        ShoppingItemPayload.thing(
          listId: item.listId,
          name: item.text,
          category: guessThingCategory(item.text),
          forMember: item.memberId,
          size: item.size,
          sources: [
            ItemSource(type: 'manual', id: 'assistant:${const Uuid().v4()}'),
          ],
        ),
      );
    }
    final food = <String, List<String>>{};
    for (final item in items.where((i) => !i.thing)) {
      (food[item.listId] ??= []).add(item.text);
    }
    for (final MapEntry(key: listId, value: texts) in food.entries) {
      await _store.addToList(
        listId,
        [
          for (final text in texts)
            ShoppingLine.fromIngredient(
              IngredientLine.parse(text),
              IngredientCatalogue.swedish,
            ),
        ],
        source: (l) => ItemSource(
          type: 'manual',
          id: 'assistant:${const Uuid().v4()}',
          quantity: l.quantity,
          unit: l.unit,
        ),
      );
    }
  }

  @override
  Future<MenuPlan> planMenuToList(DateTime from, DateTime to) async {
    final food = (await _lists())
        .where((l) => l.$2.kind == ShoppingListKind.food)
        .firstOrNull;
    if (food == null) {
      throw const ToolInputError(
        'The family has no food shopping list yet. Tell the person to make '
        'one under Shopping first.',
      );
    }
    final recipes = {
      for (final (id, r) in await _store.watchRecipes().first) id: r,
    };
    final meals = <(DateTime, String)>[];
    final without = <(DateTime, String)>[];
    for (final (_, meal) in await _store.watchMeals().first) {
      final date = meal.date;
      if (date == null || date.isBefore(from) || date.isAfter(to)) continue;
      final withRecipe = [
        for (final r in meal.recipes)
          if (recipes[r.recipeId] case final recipe?) r.title ?? recipe.title,
      ];
      final title =
          meal.title ??
          (withRecipe.isEmpty ? null : withRecipe.join(', ')) ??
          '';
      final line = '${EventView.dateText(date)} $title'.trim();
      (withRecipe.isEmpty ? without : meals).add((date, line));
    }
    int byDate((DateTime, String) a, (DateTime, String) b) =>
        a.$1.compareTo(b.$1);
    return MenuPlan(
      listId: food.$1,
      listName: food.$2.name,
      meals: [for (final m in meals..sort(byDate)) m.$2],
      withoutRecipe: [for (final m in without..sort(byDate)) m.$2],
    );
  }

  @override
  Future<void> menuToList(MenuPlan plan, DateTime from, DateTime to) async =>
      _store.menuToList(
        plan.listId,
        from: from,
        // menuToList's end is exclusive; the tool's dates are inclusive.
        until: to.add(const Duration(days: 1)),
        defaultServings: (await memberNames()).length,
      );

  @override
  Future<List<Map<String, Object?>>> actions() async {
    final location = tz.getLocation(_zone);
    final names = await memberNames();
    return [
      for (final (id, a) in await _store.watchActions().first)
        if (a.isOpen)
          {
            'id': id,
            'title': a.title,
            if (a.assignees.isNotEmpty)
              'for': [for (final m in a.assignees) names[m] ?? m],
            if (a.dueAt case final due?)
              'due': EventView(
                id: id,
                title: a.title,
                start: _wallClock(due, location),
                end: _wallClock(due, location),
              ).toJson()['start'],
          },
    ];
  }

  @override
  Future<String> createAction(ActionDraft draft, String? memberId) async {
    final due = draft.due;
    return _store.saveAction(
      ActionPayload.write(
        title: draft.title,
        assignedTo: memberId ?? _me,
        dueAt: due == null
            ? null
            : tz.TZDateTime(
                tz.getLocation(_zone),
                due.year,
                due.month,
                due.day,
                due.hour,
                due.minute,
              ).toUtc(),
      ),
    );
  }
}
