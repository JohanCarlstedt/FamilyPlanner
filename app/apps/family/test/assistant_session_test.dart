import 'dart:convert';
import 'dart:io';

import 'package:family/src/assistant/assistant_session.dart';
import 'package:family/src/assistant/assistant_tools.dart';
import 'package:family/src/assistant/claude_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// The assistant's loop against a fake API and a fake family: reads run at
/// once, changes wait for a yes, and a pasted menu never leaves the phone.
void main() {
  final today = DateTime.utc(2026, 12, 6, 18);

  late _Agenda agenda;
  late List<Map<String, Object?>> requests;

  /// A session whose API answers with [replies] in turn.
  AssistantSession session(List<Object> replies, {bool key = true}) {
    requests = [];
    var i = 0;
    final client = MockClient((request) async {
      expect(request.headers['x-api-key'], 'sk-test');
      expect(request.headers['anthropic-version'], ClaudeClient.apiVersion);
      requests.add(jsonDecode(request.body) as Map<String, Object?>);
      final reply = replies[i++];
      if (reply is http.Response) return reply;
      return http.Response(jsonEncode(reply), 200, headers: _json);
    });
    return AssistantSession(
      agenda: agenda,
      client: key ? ClaudeClient(apiKey: 'sk-test', client: client) : null,
      now: () => today,
      timeZone: 'Europe/Stockholm',
    );
  }

  setUp(() => agenda = _Agenda());

  test('a pasted week menu is read on the phone and sent nowhere', () async {
    final menu = File('../../packages/domain/test/fixtures/week-menu-v50.txt')
        .readAsStringSync();
    final s = session(const []);
    await s.send(menu);

    expect(requests, isEmpty);
    final card = s.entries.last as MenuEntry;
    expect(card.meals, hasLength(5));
    expect(card.replaces, {DateTime.utc(2026, 12, 8): 'Tacos'});
    expect(agenda.planned, isEmpty, reason: 'nothing before a yes');

    await s.decide(card, yes: true);
    expect(card.decision, Decision.approved);
    expect(agenda.planned.first.title, 'Laxbowl med edamame och avokado');
    expect(agenda.planned.first.date, DateTime.utc(2026, 12, 7));
    expect(agenda.planned.first.ingredients, hasLength(20));
    expect(agenda.planned.first.method, startsWith('1. Skär laxen'));
  });

  test('a pasted menu works without a key', () async {
    final s = session(const [], key: false);
    await s.send('Måndag – Soppa\nTisdag – Pasta\nOnsdag – Fisk');
    expect(s.entries.last, isA<MenuEntry>());
  });

  test('a question without a key asks for one, and sends nothing', () async {
    final s = session(const [], key: false);
    await s.send('Vad händer på torsdag?');
    expect((s.entries.last as NoticeEntry).kind, NoticeKind.noKey);
  });

  test(
    'a question is answered from the calendar, the turn kept whole',
    () async {
      final thinking = {'type': 'thinking', 'thinking': '', 'signature': 'sig'};
      final s = session([
        _reply([
          thinking,
          _use('t1', 'list_events', {'from': '2026-12-10', 'to': '2026-12-10'}),
        ], stop: 'tool_use'),
        _reply([_text('På torsdag har Lisa fotboll 17:30.')]),
      ]);
      await s.send('Vad händer på torsdag?');

      expect(requests, hasLength(2));
      final first = requests.first;
      expect(first['model'], ClaudeClient.model);
      expect(first['fallbacks'], 'default');
      expect((first['system']! as List).single['text'], contains('2026-12-06'));
      expect((first['system']! as List).single['text'], contains('Lisa'));

      final messages = requests.last['messages']! as List;
      // The assistant's turn goes back exactly as it came, thinking included.
      expect(messages[1]['content'][0], thinking);
      final result = messages[2]['content'][0] as Map;
      expect(result['tool_use_id'], 't1');
      final events = jsonDecode(result['content'] as String)['events'] as List;
      expect(events.single['title'], 'Fotboll');
      expect(events.single['start'], '2026-12-10 17:30');
      expect(agenda.asked, [
        (DateTime.utc(2026, 12, 10), DateTime.utc(2026, 12, 10)),
      ]);

      expect((s.entries.last as ReplyEntry).text, contains('fotboll'));
      expect(s.busy, isFalse);
    },
  );

  test('a new event waits for a yes, then is saved for who it names', () async {
    final s = session([
      _reply([
        _text('Jag lägger in det.'),
        _use('t1', 'create_event', {
          'title': 'Tandläkare',
          'date': '2026-12-09',
          'start_time': '15:00',
          'minutes': 30,
          'participants': ['lisa'],
        }),
      ], stop: 'tool_use'),
      _reply([_text('Klart!')]),
    ]);
    await s.send('Boka tandläkaren för Lisa onsdag 15');

    expect(requests, hasLength(1), reason: 'paused on the card');
    expect(s.waiting, isTrue);
    final card = s.entries.last as ProposalEntry;
    expect(card.who, ['Lisa Andersson']);
    expect(agenda.created, isEmpty);

    await s.decide(card, yes: true);
    final draft = agenda.created.single;
    expect(draft.start, DateTime.utc(2026, 12, 9, 15));
    expect(draft.minutes, 30);
    expect(draft.participants, ['m-lisa']);

    final result = (requests.last['messages']! as List).last['content'][0];
    expect(jsonDecode(result['content'] as String), {
      'saved': true,
      'event_id': 'new-1',
    });
    expect((s.entries.last as ReplyEntry).text, 'Klart!');
    expect(s.waiting, isFalse);
  });

  test('a second tap on Save while the first is writing saves once', () async {
    final s = session([
      _reply([
        _use('t1', 'create_event', {
          'title': 'Tandläkare',
          'date': '2026-12-09',
          'start_time': '15:00',
        }),
      ], stop: 'tool_use'),
      _reply([_text('Klart!')]),
    ]);
    await s.send('Boka tandläkaren onsdag 15');
    final card = s.entries.last as ProposalEntry;
    await Future.wait([s.decide(card, yes: true), s.decide(card, yes: true)]);
    expect(agenda.created, hasLength(1));
  });

  test('a no saves nothing and says so to the model', () async {
    final s = session([
      _reply([
        _use('t1', 'delete_event', {'event_id': 'e-dentist'}),
      ], stop: 'tool_use'),
      _reply([_text('Okej, jag låter den vara.')]),
    ]);
    await s.send('Ta bort tandläkaren');
    final card = s.entries.last as ProposalEntry;
    expect(card.before?.title, 'Tandläkare');

    await s.decide(card, yes: false);
    expect(agenda.deleted, isEmpty);
    final result = (requests.last['messages']! as List).last['content'][0];
    expect(result['content'], contains('declined'));
  });

  test('two changes in one turn go back together', () async {
    final s = session([
      _reply([
        _use('t1', 'delete_event', {'event_id': 'e-dentist'}),
        _use('t2', 'add_meals', {
          'meals': [
            {'date': '2026-12-08', 'title': 'Pizza'},
          ],
        }),
      ], stop: 'tool_use'),
      _reply([_text('Klart.')]),
    ]);
    await s.send('Ta bort tandläkaren och ha pizza på tisdag');
    final cards = s.entries.whereType<ProposalEntry>().toList();
    expect(cards, hasLength(2));
    expect(cards.last.replaces, {DateTime.utc(2026, 12, 8): 'Tacos'});

    await s.decide(cards.first, yes: true);
    expect(requests, hasLength(1), reason: 'the second card is still open');
    await s.decide(cards.last, yes: true);

    expect(requests, hasLength(2));
    final results =
        (requests.last['messages']! as List).last['content'] as List;
    expect([for (final r in results) r['tool_use_id']], ['t1', 't2']);
    expect(agenda.deleted, ['e-dentist']);
    expect(agenda.planned.single.title, 'Pizza');
  });

  test('a repeating event is refused before any card', () async {
    final s = session([
      _reply([
        _use('t1', 'update_event', {
          'event_id': 'e-football',
          'start_time': '18:00',
        }),
      ], stop: 'tool_use'),
      _reply([_text('Öppna händelsen i kalendern för att ändra den.')]),
    ]);
    await s.send('Flytta fotbollen till 18');

    expect(s.entries.whereType<ProposalEntry>(), isEmpty);
    final result = (requests.last['messages']! as List).last['content'][0];
    expect(result['is_error'], isTrue);
    expect(result['content'], contains('repeats'));
  });

  test('an event from a linked calendar is refused before any card', () async {
    final s = session([
      _reply([
        _use('t1', 'delete_event', {'event_id': 'e-match'}),
      ], stop: 'tool_use'),
      _reply([_text('Den kommer från klubbens kalender.')]),
    ]);
    await s.send('Ta bort matchen');
    expect(s.entries.whereType<ProposalEntry>(), isEmpty);
    final result = (requests.last['messages']! as List).last['content'][0];
    expect(result['is_error'], isTrue);
    expect(result['content'], contains('linked calendar'));
  });

  test('an unknown name goes back with the family\'s names', () async {
    final s = session([
      _reply([
        _use('t1', 'create_event', {
          'title': 'Simning',
          'date': '2026-12-09',
          'start_time': '17:00',
          'participants': ['Kalle'],
        }),
      ], stop: 'tool_use'),
      _reply([_text('Vem menar du?')]),
    ]);
    await s.send('Simning för Kalle onsdag 17');
    final result = (requests.last['messages']! as List).last['content'][0];
    expect(result['is_error'], isTrue);
    expect(result['content'], contains('Lisa Andersson'));
    expect(s.entries.whereType<ProposalEntry>(), isEmpty);
  });

  test('a refused key says so, and trying again works', () async {
    final s = session([
      http.Response('{"error":{"message":"invalid x-api-key"}}', 401),
      _reply([_text('Hej!')]),
    ]);
    await s.send('Hej');
    final notice = s.entries.last as NoticeEntry;
    expect(notice.failure, ClaudeFailure.badKey);

    await s.retry();
    expect((s.entries.last as ReplyEntry).text, 'Hej!');
    // Still one user turn: the retry resent it, nothing doubled.
    final messages = requests.last['messages']! as List;
    expect(messages, hasLength(1));
  });

  test('saying something instead of answering the card declines it', () async {
    final s = session([
      _reply([
        _use('t1', 'delete_event', {'event_id': 'e-dentist'}),
      ], stop: 'tool_use'),
      _reply([_text('Då väntar vi.')]),
    ]);
    await s.send('Ta bort tandläkaren');
    await s.send('Vänta, inte än');

    final card = s.entries.whereType<ProposalEntry>().single;
    expect(card.decision, Decision.declined);
    final content =
        (requests.last['messages']! as List).last['content'] as List;
    expect(content.first['type'], 'tool_result');
    expect(content.last, {'type': 'text', 'text': 'Vänta, inte än'});
    expect(agenda.deleted, isEmpty);
  });
}

const _json = {'content-type': 'application/json; charset=utf-8'};

Map<String, Object?> _reply(
  List<Map<String, Object?>> content, {
  String stop = 'end_turn',
}) => {
  'id': 'msg',
  'type': 'message',
  'role': 'assistant',
  'model': ClaudeClient.model,
  'content': content,
  'stop_reason': stop,
};

Map<String, Object?> _text(String text) => {'type': 'text', 'text': text};

Map<String, Object?> _use(String id, String name, Map<String, Object?> input) =>
    {'type': 'tool_use', 'id': id, 'name': name, 'input': input};

class _Agenda implements FamilyAgenda {
  final created = <EventDraft>[];
  final deleted = <String>[];
  final planned = <MealDraft>[];
  final asked = <(DateTime, DateTime)>[];

  static final _football = EventView(
    id: 'e-football',
    title: 'Fotboll',
    start: DateTime.utc(2026, 12, 10, 17, 30),
    end: DateTime.utc(2026, 12, 10, 19),
    repeats: true,
    who: const ['Lisa Andersson'],
  );
  static final _dentist = EventView(
    id: 'e-dentist',
    title: 'Tandläkare',
    start: DateTime.utc(2026, 12, 9, 15),
    end: DateTime.utc(2026, 12, 9, 15, 30),
  );

  @override
  Future<Map<String, String>> memberNames() async => {
    'm-anna': 'Anna',
    'm-lisa': 'Lisa Andersson',
  };

  @override
  Future<List<EventView>> events(DateTime from, DateTime to) async {
    asked.add((from, to));
    return [_football];
  }

  static final _match = EventView(
    id: 'e-match',
    title: 'Match',
    start: DateTime.utc(2026, 12, 12, 10),
    end: DateTime.utc(2026, 12, 12, 11),
    linked: true,
  );

  @override
  Future<EventView?> event(String id) async =>
      {'e-football': _football, 'e-dentist': _dentist, 'e-match': _match}[id];

  @override
  Future<List<Map<String, Object?>>> meals(DateTime from, DateTime to) async =>
      const [];

  @override
  Future<Map<DateTime, String>> dinners(Iterable<DateTime> dates) async => {
    for (final d in dates)
      if (d == DateTime.utc(2026, 12, 8)) d: 'Tacos',
  };

  @override
  Future<String> createEvent(EventDraft draft) async {
    created.add(draft);
    return 'new-${created.length}';
  }

  @override
  Future<void> updateEvent(String id, EventChange change) async {}

  @override
  Future<void> deleteEvent(String id) async => deleted.add(id);

  @override
  Future<void> addMeals(List<MealDraft> meals) async => planned.addAll(meals);
}
