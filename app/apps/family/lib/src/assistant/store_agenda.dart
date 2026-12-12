import 'package:domain/domain.dart';
import 'package:family_data/family_data.dart';
import 'package:timezone/timezone.dart' as tz;

import '../data/family_repository.dart';
import 'assistant_tools.dart';

/// The assistant's tools over the family's encrypted store: what this phone
/// may decrypt, it may tell the assistant; what it may write, it may write
/// once the person has confirmed.
class StoreAgenda implements FamilyAgenda {
  StoreAgenda(this._store, this._repository);

  final FamilyStore _store;
  final FamilyRepository _repository;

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
}
