import 'dart:convert';

import 'package:domain/domain.dart';

import 'assistant_tools.dart';
import 'claude_client.dart';

/// One line in the conversation as the screen draws it.
sealed class ChatEntry {
  const ChatEntry();
}

class UserEntry extends ChatEntry {
  const UserEntry(this.text);
  final String text;
}

class ReplyEntry extends ChatEntry {
  const ReplyEntry(this.text);
  final String text;
}

enum Decision { pending, approved, declined, failed }

/// A change the assistant wants to make, shown as a card the person says
/// yes or no to. Nothing is written before they do.
class ProposalEntry extends ChatEntry {
  ProposalEntry({
    required this.toolUseId,
    required this.call,
    this.before,
    this.replaces = const {},
    this.who = const [],
  });

  final String toolUseId;
  final AssistantCall call;

  /// A new event's participants, by name, as the family knows them.
  final List<String> who;

  /// The event as it stands, for a change or a removal.
  final EventView? before;

  /// For meals: what each date has for dinner now.
  final Map<DateTime, String> replaces;

  Decision decision = Decision.pending;
  String? error;
}

/// A pasted week menu, read on the phone and never sent anywhere: the
/// person ticks it and it is saved.
class MenuEntry extends ChatEntry {
  MenuEntry({required this.meals, this.replaces = const {}});

  final List<MealDraft> meals;
  final Map<DateTime, String> replaces;

  Decision decision = Decision.pending;
  String? error;
}

enum NoticeKind { noKey, failed, refused, cutShort, tooManySteps }

class NoticeEntry extends ChatEntry {
  const NoticeEntry(this.kind, {this.failure, this.message});
  final NoticeKind kind;
  final ClaudeFailure? failure;
  final String? message;
}

/// A conversation with the assistant: the API's own message list, kept
/// exactly as sent and received, and the entries the screen draws.
///
/// Reads run at once. A change pauses the loop on a [ProposalEntry] until
/// [decide] has an answer for every change in that turn; then the results
/// go back together, as the API wants them, and the loop carries on.
class AssistantSession {
  AssistantSession({
    required this.agenda,
    required this.client,
    required this.now,
    required this.timeZone,
    this.onChange,
  });

  final FamilyAgenda agenda;

  /// Null until the family has given this phone a key; a pasted menu
  /// still works without one.
  ClaudeClient? client;
  final DateTime Function() now;
  final String timeZone;
  void Function()? onChange;

  /// Calls to the API for one thing the person said, at most: a runaway
  /// loop costs the family money.
  static const maxSteps = 8;

  final entries = <ChatEntry>[];
  final _messages = <Map<String, Object?>>[];
  bool busy = false;

  /// The turn waiting on decisions: every tool call in order, with the
  /// results known so far.
  List<ToolUse>? _waitingUses;
  final _results = <String, Map<String, Object?>>{};

  bool get waiting => _waitingUses != null;

  /// What the person wrote.
  Future<void> send(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || busy) return;
    entries.add(UserEntry(trimmed));

    if (await _readMenu(trimmed) case final menu?) {
      entries.add(menu);
      _changed();
      return;
    }
    if (client == null) {
      entries.add(const NoticeEntry(NoticeKind.noKey));
      _changed();
      return;
    }
    if (waiting) {
      // Saying something instead of answering the cards: the open changes
      // are declined, and what was said goes with the results.
      for (final e in entries.whereType<ProposalEntry>()) {
        if (e.decision == Decision.pending) e.decision = Decision.declined;
      }
      _addUserContent([
        ..._resultsInOrder(declineRest: true),
        {'type': 'text', 'text': trimmed},
      ]);
      _waitingUses = null;
      _results.clear();
    } else {
      _addUserContent([
        {'type': 'text', 'text': trimmed},
      ]);
    }
    await _run();
  }

  /// Tries the last step again after a failure.
  Future<void> retry() async {
    if (busy || client == null || _messages.isEmpty) return;
    if (_messages.last['role'] != 'user') return;
    await _run();
  }

  /// The person's answer to a card.
  Future<void> decide(ChatEntry entry, {required bool yes}) async {
    // One answer at a time: a second tap on Save while the first is still
    // writing would save the same thing twice.
    if (busy) return;
    switch (entry) {
      case MenuEntry() when entry.decision == Decision.pending:
        if (!yes) {
          entry.decision = Decision.declined;
          _changed();
          return;
        }
        busy = true;
        _changed();
        try {
          await agenda.addMeals(entry.meals);
          entry.decision = Decision.approved;
        } on Object catch (e) {
          entry
            ..decision = Decision.failed
            ..error = '$e';
        } finally {
          busy = false;
        }
        _changed();
      case ProposalEntry() when entry.decision == Decision.pending:
        if (yes) {
          busy = true;
          _changed();
          try {
            _results[entry.toolUseId] = _result(
              entry.toolUseId,
              await _apply(entry.call),
            );
            entry.decision = Decision.approved;
          } on Object catch (e) {
            entry
              ..decision = Decision.failed
              ..error = '$e';
            _results[entry.toolUseId] = _result(
              entry.toolUseId,
              'Saving failed: $e',
              error: true,
            );
          } finally {
            busy = false;
          }
        } else {
          entry.decision = Decision.declined;
          _results[entry.toolUseId] = _result(
            entry.toolUseId,
            'The person declined this change. Nothing was saved.',
          );
        }
        _changed();
        final uses = _waitingUses;
        if (uses != null && uses.every((u) => _results.containsKey(u.id))) {
          _addUserContent(_resultsInOrder());
          _waitingUses = null;
          _results.clear();
          await _run();
        }
      default:
        return;
    }
  }

  Future<void> _run() async {
    final client = this.client!;
    busy = true;
    _changed();
    try {
      for (var step = 0; step < maxSteps; step++) {
        final ClaudeReply reply;
        try {
          reply = await client.create(
            system: await _system(),
            tools: assistantTools,
            messages: _messages,
          );
        } on ClaudeException catch (e) {
          entries.add(
            NoticeEntry(
              NoticeKind.failed,
              failure: e.failure,
              message: e.message,
            ),
          );
          return;
        }
        _messages.add({'role': 'assistant', 'content': reply.content});
        if (reply.text.isNotEmpty) entries.add(ReplyEntry(reply.text));

        if (reply.stopReason == 'refusal') {
          entries.add(const NoticeEntry(NoticeKind.refused));
          return;
        }
        final uses = reply.toolUses;
        if (uses.isEmpty) {
          if (reply.stopReason == 'max_tokens') {
            entries.add(const NoticeEntry(NoticeKind.cutShort));
          }
          return;
        }
        var asking = false;
        for (final use in uses) {
          if (await _prepare(use)) asking = true;
        }
        if (asking) {
          _waitingUses = uses;
          return;
        }
        _addUserContent(_resultsInOrder());
        _results.clear();
      }
      entries.add(const NoticeEntry(NoticeKind.tooManySteps));
    } finally {
      busy = false;
      _changed();
    }
  }

  /// Runs a read, or puts a change on a card. True when it is a card.
  Future<bool> _prepare(ToolUse use) async {
    try {
      final call = AssistantCall.parse(use);
      switch (call) {
        case ListEvents(:final from, :final to):
          _results[use.id] = _result(use.id, {
            'events': [
              for (final e in await agenda.events(from, to)) e.toJson(),
            ],
          });
          return false;
        case ListMeals(:final from, :final to):
          _results[use.id] = _result(use.id, {
            'meals': await agenda.meals(from, to),
          });
          return false;
        case CreateEvent(:final draft):
          final members = await _members(draft.participants);
          entries.add(
            ProposalEntry(
              toolUseId: use.id,
              who: members.values.toList(),
              call: CreateEvent(
                EventDraft(
                  title: draft.title,
                  start: draft.start,
                  minutes: draft.minutes,
                  participants: members.keys.toList(),
                  location: draft.location,
                  notes: draft.notes,
                ),
              ),
            ),
          );
          return true;
        case UpdateEvent(:final eventId) || DeleteEvent(:final eventId):
          final before = await agenda.event(eventId);
          if (before == null) {
            throw ToolInputError('no event with id $eventId');
          }
          if (before.linked) {
            throw const ToolInputError(
              'This event comes from a linked calendar (a club feed or a '
              'phone calendar). It can only be changed where it comes from; '
              'the next import would undo a change made here.',
            );
          }
          if (before.repeats) {
            throw const ToolInputError(
              'This event repeats. Repeating events cannot be changed from '
              'the assistant; tell the person to open it in the calendar, '
              'where they can choose one occurrence or the whole series.',
            );
          }
          entries.add(
            ProposalEntry(toolUseId: use.id, call: call, before: before),
          );
          return true;
        case ListActions():
          _results[use.id] = _result(use.id, {
            'actions': await agenda.actions(),
          });
          return false;
        case CreateAction(:final draft):
          final who = await _members([?draft.forName]);
          entries.add(
            ProposalEntry(
              toolUseId: use.id,
              who: who.values.toList(),
              call: CreateAction(
                draft,
                memberId: who.keys.firstOrNull,
                memberName: who.values.firstOrNull,
              ),
            ),
          );
          return true;
        case ListShopping():
          _results[use.id] = _result(use.id, {
            'lists': await agenda.shopping(),
          });
          return false;
        case AddShoppingItems(:final asks):
          if (asks.isEmpty) throw const ToolInputError('no items given');
          entries.add(
            ProposalEntry(
              toolUseId: use.id,
              call: AddShoppingItems(
                asks,
                planned: await agenda.planShopping(asks),
              ),
            ),
          );
          return true;
        case MenuToList(:final from, :final to):
          final plan = await agenda.planMenuToList(from, to);
          if (plan.meals.isEmpty) {
            throw ToolInputError(
              plan.withoutRecipe.isEmpty
                  ? 'No meals are planned between those dates.'
                  : 'None of the meals between those dates has a recipe, so '
                        'there is nothing to put on the list: '
                        '${plan.withoutRecipe.join(', ')}.',
            );
          }
          entries.add(
            ProposalEntry(
              toolUseId: use.id,
              call: MenuToList(from, to, plan: plan),
            ),
          );
          return true;
        case AddMeals(:final meals):
          if (meals.isEmpty) throw const ToolInputError('no meals given');
          entries.add(
            ProposalEntry(
              toolUseId: use.id,
              call: call,
              replaces: await agenda.dinners([for (final m in meals) m.date]),
            ),
          );
          return true;
      }
    } on ToolInputError catch (e) {
      _results[use.id] = _result(use.id, e.message, error: true);
      return false;
    }
  }

  Future<Object?> _apply(AssistantCall call) async {
    switch (call) {
      case CreateEvent(:final draft):
        return {'saved': true, 'event_id': await agenda.createEvent(draft)};
      case UpdateEvent(:final eventId, :final change):
        await agenda.updateEvent(eventId, change);
        return {'saved': true};
      case DeleteEvent(:final eventId):
        await agenda.deleteEvent(eventId);
        return {'removed': true, 'restorable': true};
      case AddMeals(:final meals):
        await agenda.addMeals(meals);
        return {'saved': meals.length};
      case AddShoppingItems(:final planned):
        await agenda.addShopping(planned);
        return {'saved': planned.length};
      case MenuToList(:final from, :final to, :final plan):
        await agenda.menuToList(plan!, from, to);
        return {
          'saved': true,
          'list': plan.listName,
          if (plan.withoutRecipe.isNotEmpty)
            'meals_without_recipe': plan.withoutRecipe,
        };
      case CreateAction(:final draft, :final memberId):
        return {
          'saved': true,
          'action_id': await agenda.createAction(draft, memberId),
        };
      case ListEvents() || ListMeals() || ListShopping() || ListActions():
        throw StateError('reads are never confirmed');
    }
  }

  /// Names to members, id to name. An unknown name is the model's to sort
  /// out, with the family's names in hand.
  Future<Map<String, String>> _members(List<String> names) async {
    if (names.isEmpty) return const {};
    final members = await agenda.memberNames();
    final found = <String, String>{};
    final unknown = <String>[];
    for (final name in names) {
      final n = name.toLowerCase();
      final match = members.entries
          .where(
            (m) =>
                m.value.toLowerCase() == n ||
                m.value.toLowerCase().split(' ').first == n,
          )
          .firstOrNull;
      if (match == null) {
        unknown.add(name);
      } else {
        found[match.key] = match.value;
      }
    }
    if (unknown.isNotEmpty) {
      throw ToolInputError(
        'No member called ${unknown.join(', ')}. The members are: '
        '${members.values.join(', ')}.',
      );
    }
    return found;
  }

  Future<String> _system() async {
    final today = now();
    final names = await agenda.memberNames();
    final date = DateTime.utc(today.year, today.month, today.day);
    const weekdays = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    return '''
You are the assistant inside a family organiser app, talking with a parent on their own phone. You help them with the family calendar, the dinner menu, the shopping lists and the family's to-dos.

Today is ${weekdays[date.weekday - 1]} ${EventView.dateText(date)}, ISO week ${isoWeekNumber(date)}. Times are wall-clock times in $timeZone.
The family's members: ${names.values.join(', ')}.

Answer in the language the person writes in, briefly: this is read on a phone.
Look things up with the tools before answering about the calendar, the menu or the lists; never guess what is planned.
To shop for the menu, use menu_to_list rather than adding the ingredients one by one: the phone merges amounts with what is already on the list.
To change anything, call the tool that proposes it. The app shows each proposal as a card the person confirms, so do not ask for permission in text first, and do not say a change is done until the tool result says it was saved.
When asked how the week looks, read the calendar, the menu and the to-dos and say what needs a decision: clashes, events with no one responsible for a child, days with no dinner planned.
Repeating events cannot be changed or removed here; say so and suggest opening the event in the calendar.''';
  }

  Future<MenuEntry?> _readMenu(String text) async {
    final menu = WeekMenu.read(text, today: now());
    final dishes = menu.dishes;
    // A real menu, not a sentence that names a day: several days, or
    // ingredients for one.
    final looksLikeMenu =
        dishes.length >= 3 ||
        (dishes.length >= 2 && dishes.any((d) => d.ingredients.isNotEmpty));
    if (!looksLikeMenu) return null;
    final meals = [
      for (final d in dishes)
        MealDraft(
          date: d.date,
          title: d.title,
          servings: d.servings,
          minutes: d.minutes,
          ingredients: d.ingredients,
          method: d.methodText.isEmpty ? null : d.methodText,
        ),
    ];
    return MenuEntry(
      meals: meals,
      replaces: await agenda.dinners([for (final m in meals) m.date]),
    );
  }

  List<Map<String, Object?>> _resultsInOrder({bool declineRest = false}) => [
    for (final u in _waitingUses ?? _resultsUses())
      _results[u.id] ??
          _result(
            u.id,
            declineRest
                ? 'The person did not confirm this change. Nothing was saved.'
                : 'No result.',
          ),
  ];

  /// The tool calls of the last assistant turn, when nothing is waiting.
  List<ToolUse> _resultsUses() {
    final last = _messages.lastWhere(
      (m) => m['role'] == 'assistant',
      orElse: () => const {},
    );
    return [
      for (final b in last['content'] as List? ?? const [])
        if (b case {'type': 'tool_use', 'id': final String id})
          ToolUse(id, '', const {}),
    ];
  }

  Map<String, Object?> _result(String id, Object? body, {bool error = false}) =>
      {
        'type': 'tool_result',
        'tool_use_id': id,
        'content': body is String ? body : jsonEncode(body),
        if (error) 'is_error': true,
      };

  /// User turns alternate with assistant turns: a second user turn in a
  /// row (after a failed call) joins the first.
  void _addUserContent(List<Map<String, Object?>> blocks) {
    if (_messages.isNotEmpty && _messages.last['role'] == 'user') {
      final content = _messages.last['content']! as List;
      content.addAll(blocks);
    } else {
      _messages.add({
        'role': 'user',
        'content': [...blocks],
      });
    }
  }

  void _changed() => onChange?.call();
}
