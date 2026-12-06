import 'claude_client.dart';

/// What the assistant may look at and change, and nothing else. Reading is
/// done at once; every change is shown to the person first and happens only
/// if they say yes (docs/assistant.md).
///
/// Deliberately short, like the command allowlist: a tool added here is
/// something a model can now ask this phone to do with the family's data.
const assistantTools = <Map<String, Object?>>[
  {
    'name': 'list_events',
    'description':
        'The family calendar between two dates, inclusive, as the person '
        'using the app may see it. Repeating events appear once per '
        'occurrence. Times are wall-clock times in the family\'s zone.',
    'strict': true,
    'input_schema': {
      'type': 'object',
      'properties': {
        'from': {'type': 'string', 'format': 'date'},
        'to': {'type': 'string', 'format': 'date'},
      },
      'required': ['from', 'to'],
      'additionalProperties': false,
    },
  },
  {
    'name': 'list_meals',
    'description':
        'Planned meals between two dates, inclusive: date, slot (dinner, '
        'lunch, breakfast), title, and the ingredients of any recipe.',
    'strict': true,
    'input_schema': {
      'type': 'object',
      'properties': {
        'from': {'type': 'string', 'format': 'date'},
        'to': {'type': 'string', 'format': 'date'},
      },
      'required': ['from', 'to'],
      'additionalProperties': false,
    },
  },
  {
    'name': 'create_event',
    'description':
        'Proposes a new one-off event. The person sees it and confirms '
        'before it is saved. Participants are member names as listed in the '
        'system prompt; leave them out for an event for the whole family.',
    'strict': true,
    'input_schema': {
      'type': 'object',
      'properties': {
        'title': {'type': 'string'},
        'date': {'type': 'string', 'format': 'date'},
        'start_time': {
          'type': 'string',
          'description': '24-hour wall-clock time, HH:MM',
        },
        'minutes': {'type': 'integer', 'description': 'Length; 60 if unsure'},
        'participants': {
          'type': 'array',
          'items': {'type': 'string'},
        },
        'location': {'type': 'string'},
        'notes': {'type': 'string'},
      },
      'required': ['title', 'date', 'start_time'],
      'additionalProperties': false,
    },
  },
  {
    'name': 'update_event',
    'description':
        'Proposes a change to a one-off event found with list_events: only '
        'the fields given change. Repeating events cannot be changed here.',
    'strict': true,
    'input_schema': {
      'type': 'object',
      'properties': {
        'event_id': {'type': 'string'},
        'title': {'type': 'string'},
        'date': {'type': 'string', 'format': 'date'},
        'start_time': {'type': 'string', 'description': 'HH:MM'},
        'minutes': {'type': 'integer'},
        'location': {'type': 'string'},
        'notes': {'type': 'string'},
      },
      'required': ['event_id'],
      'additionalProperties': false,
    },
  },
  {
    'name': 'delete_event',
    'description':
        'Proposes removing a one-off event found with list_events. It goes '
        'to Recently deleted and can be restored for a while.',
    'strict': true,
    'input_schema': {
      'type': 'object',
      'properties': {
        'event_id': {'type': 'string'},
      },
      'required': ['event_id'],
      'additionalProperties': false,
    },
  },
  {
    'name': 'add_meals',
    'description':
        'Proposes dinners on the menu, one per date, replacing a dinner '
        'already planned that day. Give ingredients as the recipe lists '
        'them ("800 g laxfilé") when known: they can go on the shopping '
        'list later.',
    'strict': true,
    'input_schema': {
      'type': 'object',
      'properties': {
        'meals': {
          'type': 'array',
          'items': {
            'type': 'object',
            'properties': {
              'date': {'type': 'string', 'format': 'date'},
              'title': {'type': 'string'},
              'servings': {'type': 'integer'},
              'ingredients': {
                'type': 'array',
                'items': {'type': 'string'},
              },
            },
            'required': ['date', 'title'],
            'additionalProperties': false,
          },
        },
      },
      'required': ['meals'],
      'additionalProperties': false,
    },
  },
];

/// A new event as the assistant proposed it.
class EventDraft {
  const EventDraft({
    required this.title,
    required this.start,
    this.minutes = 60,
    this.participants = const [],
    this.location,
    this.notes,
  });

  final String title;

  /// Wall clock, as `DateTime.utc` fields.
  final DateTime start;
  final int minutes;

  /// Member names as the model wrote them; resolved against the family.
  final List<String> participants;
  final String? location;
  final String? notes;
}

/// What changes on an existing event: null keeps the field as it is.
class EventChange {
  const EventChange({
    this.title,
    this.date,
    this.time,
    this.minutes,
    this.location,
    this.notes,
  });

  final String? title;

  /// As `DateTime.utc` date fields.
  final DateTime? date;
  final (int, int)? time;
  final int? minutes;
  final String? location;
  final String? notes;
}

/// A dinner to plan.
class MealDraft {
  const MealDraft({
    required this.date,
    required this.title,
    this.servings,
    this.minutes,
    this.ingredients = const [],
    this.method,
  });

  /// As `DateTime.utc` date fields.
  final DateTime date;
  final String title;
  final int? servings;
  final int? minutes;
  final List<String> ingredients;

  /// The family's own method and notes, kept with the recipe.
  final String? method;
}

/// One tool call, read and checked.
sealed class AssistantCall {
  const AssistantCall();

  /// Reads a call, or throws [ToolInputError] with a message the model can
  /// act on. Strict tools make a malformed call rare, not impossible.
  static AssistantCall parse(ToolUse use) {
    final i = use.input;
    return switch (use.name) {
      'list_events' => ListEvents(_date(i, 'from')!, _date(i, 'to')!),
      'list_meals' => ListMeals(_date(i, 'from')!, _date(i, 'to')!),
      'create_event' => CreateEvent(
        EventDraft(
          title: _text(i, 'title')!,
          start: _at(_date(i, 'date')!, _time(i, 'start_time')!),
          minutes: _int(i, 'minutes') ?? 60,
          participants: _texts(i, 'participants'),
          location: _text(i, 'location', required: false),
          notes: _text(i, 'notes', required: false),
        ),
      ),
      'update_event' => UpdateEvent(
        _text(i, 'event_id')!,
        EventChange(
          title: _text(i, 'title', required: false),
          date: _date(i, 'date', required: false),
          time: _time(i, 'start_time', required: false),
          minutes: _int(i, 'minutes'),
          location: _text(i, 'location', required: false),
          notes: _text(i, 'notes', required: false),
        ),
      ),
      'delete_event' => DeleteEvent(_text(i, 'event_id')!),
      'add_meals' => AddMeals([
        for (final m in i['meals'] as List? ?? const [])
          if (m is Map<String, Object?>)
            MealDraft(
              date: _date(m, 'date')!,
              title: _text(m, 'title')!,
              servings: _int(m, 'servings'),
              ingredients: _texts(m, 'ingredients'),
            )
          else
            throw const ToolInputError('each meal must be an object'),
      ]),
      _ => throw ToolInputError('no tool called ${use.name}'),
    };
  }

  /// Whether the person has to say yes first.
  bool get changes => this is! ListEvents && this is! ListMeals;

  static String? _text(
    Map<String, Object?> i,
    String key, {
    bool required = true,
  }) {
    final v = i[key];
    if (v is String && v.trim().isNotEmpty) return v.trim();
    if (v == null && !required) return null;
    throw ToolInputError('$key must be a non-empty string');
  }

  static List<String> _texts(Map<String, Object?> i, String key) => [
    for (final v in i[key] as List? ?? const [])
      if (v is String && v.trim().isNotEmpty) v.trim(),
  ];

  static int? _int(Map<String, Object?> i, String key) {
    final v = i[key];
    if (v == null) return null;
    if (v is int && v > 0 && v < 60 * 24 * 14) return v;
    throw ToolInputError('$key must be a positive whole number');
  }

  static final _isoDate = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
  static final _clock = RegExp(r'^([01]?\d|2[0-3])[:.]([0-5]\d)$');

  static DateTime? _date(
    Map<String, Object?> i,
    String key, {
    bool required = true,
  }) {
    final v = i[key];
    if (v == null && !required) return null;
    if (v is String) {
      if (_isoDate.firstMatch(v.trim()) case final m?) {
        final d = DateTime.utc(
          int.parse(m.group(1)!),
          int.parse(m.group(2)!),
          int.parse(m.group(3)!),
        );
        // 2026-02-31 parses as 3 March; refuse it rather than move it.
        if (d.month == int.parse(m.group(2)!)) return d;
      }
    }
    throw ToolInputError('$key must be a date written YYYY-MM-DD');
  }

  static (int, int)? _time(
    Map<String, Object?> i,
    String key, {
    bool required = true,
  }) {
    final v = i[key];
    if (v == null && !required) return null;
    if (v is String) {
      if (_clock.firstMatch(v.trim()) case final m?) {
        return (int.parse(m.group(1)!), int.parse(m.group(2)!));
      }
    }
    throw ToolInputError('$key must be a 24-hour time written HH:MM');
  }

  static DateTime _at(DateTime date, (int, int) time) =>
      DateTime.utc(date.year, date.month, date.day, time.$1, time.$2);
}

class ListEvents extends AssistantCall {
  const ListEvents(this.from, this.to);
  final DateTime from;
  final DateTime to;
}

class ListMeals extends AssistantCall {
  const ListMeals(this.from, this.to);
  final DateTime from;
  final DateTime to;
}

class CreateEvent extends AssistantCall {
  const CreateEvent(this.draft);
  final EventDraft draft;
}

class UpdateEvent extends AssistantCall {
  const UpdateEvent(this.eventId, this.change);
  final String eventId;
  final EventChange change;
}

class DeleteEvent extends AssistantCall {
  const DeleteEvent(this.eventId);
  final String eventId;
}

class AddMeals extends AssistantCall {
  const AddMeals(this.meals);
  final List<MealDraft> meals;
}

/// A tool call that can't be carried out as written; told to the model,
/// which can usually correct itself.
class ToolInputError implements Exception {
  const ToolInputError(this.message);
  final String message;

  @override
  String toString() => message;
}

/// One occurrence as the assistant and the confirm card see it.
class EventView {
  const EventView({
    required this.id,
    required this.title,
    required this.start,
    required this.end,
    this.repeats = false,
    this.linked = false,
    this.who = const [],
    this.where,
  });

  final String id;
  final String title;

  /// Wall clock, as `DateTime.utc` fields.
  final DateTime start;
  final DateTime end;
  final bool repeats;

  /// Imported from a linked or phone calendar: changed there, since the
  /// next import would put it back.
  final bool linked;
  final List<String> who;
  final String? where;

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'start': _stamp(start),
    'end': _stamp(end),
    if (repeats) 'repeats': true,
    if (linked) 'from_linked_calendar': true,
    if (who.isNotEmpty) 'who': who,
    'where': ?where,
  };

  static String _stamp(DateTime t) =>
      '${dateText(t)} ${_pad(t.hour)}:${_pad(t.minute)}';

  /// YYYY-MM-DD, as the tools take dates.
  static String dateText(DateTime d) =>
      '${d.year}-${_pad(d.month)}-${_pad(d.day)}';
  static String _pad(int n) => n.toString().padLeft(2, '0');
}

/// The family's data as the assistant reaches it: one implementation over
/// the encrypted store, and fakes in tests.
abstract interface class FamilyAgenda {
  /// The members' names, by id, for the system prompt and for reading
  /// participants back.
  Future<Map<String, String>> memberNames();

  Future<List<EventView>> events(DateTime from, DateTime to);

  /// One event as it stands now, for the confirm card; null if gone.
  Future<EventView?> event(String id);

  Future<List<Map<String, Object?>>> meals(DateTime from, DateTime to);

  /// What is planned for dinner on each of [dates], by date, so the card
  /// can say what a new dinner replaces.
  Future<Map<DateTime, String>> dinners(Iterable<DateTime> dates);

  Future<String> createEvent(EventDraft draft);
  Future<void> updateEvent(String id, EventChange change);
  Future<void> deleteEvent(String id);
  Future<void> addMeals(List<MealDraft> meals);
}
