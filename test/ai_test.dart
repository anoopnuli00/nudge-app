import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nudge_app/ai/llm_client.dart';
import 'package:nudge_app/ai/nudge_actions.dart';
import 'package:nudge_app/ai/prompts.dart';
import 'package:nudge_app/data/models.dart';

final today = DateTime(2026, 12, 10);

void main() {
  group('extractJsonObject', () {
    test('plain, fenced and wrapped', () {
      expect(extractJsonObject('{"a":1}'), {'a': 1});
      expect(extractJsonObject('```json\n{"a":2}\n```'), {'a': 2});
      expect(extractJsonObject('Sure! Here it is: {"a":3} hope that helps'), {'a': 3});
      expect(extractJsonObject('no json here'), isNull);
      expect(extractJsonObject('{"a": broken'), isNull);
    });
  });

  group('parseNudgeReply', () {
    test('keeps valid actions, drops unknown types and unknown ids', () {
      final raw = jsonEncode({
        'message': 'Try 8:30 PM.',
        'actions': [
          {'type': 'update_task', 'label': 'Move to 8:30 PM', 'id': 3, 'changes': {'time': '20:30'}},
          {'type': 'update_task', 'label': 'Bad id', 'id': 99, 'changes': {'time': '20:30'}},
          {'type': 'launch_rocket', 'label': 'nope'},
          {'type': 'create_task', 'label': 'Add', 'item': {'title': 'Groceries', 'date': '2026-12-12', 'time': '10:30'}},
          {'type': 'create_task', 'label': 'Empty', 'item': {'title': ''}},
          {'type': 'delete_task', 'id': 3},
          {'type': 'add_profile_fact', 'text': 'Goes to the gym Mon, Wed, Fri'},
        ],
      });
      final r = parseNudgeReply(raw, {3});
      expect(r.message, 'Try 8:30 PM.');
      expect(r.actions.map((a) => a.type).toList(), ['update_task', 'create_task', 'delete_task', 'add_profile_fact']);
      expect(r.actions[2].label, 'Delete it'); // default label
      final d = r.actions[1].draft(today)!;
      expect(d.title, 'Groceries');
      expect(dateKey(d.date), '2026-12-12');
      expect(d.time, '10:30');
    });

    test('mark_done: "all" and "ids" forms, unknown ids filtered, bad date ignored', () {
      final raw = jsonEncode({
        'message': 'Nice work!',
        'actions': [
          {'type': 'mark_done', 'label': 'Tick all 5', 'date': '2026-12-10', 'all': true},
          {'type': 'mark_done', 'label': 'Tick 2', 'ids': [3, 99, '4']},
          {'type': 'mark_done', 'label': 'Only unknown', 'ids': [99]},
          {'type': 'mark_done', 'label': 'Nothing'},
          {'type': 'mark_done', 'id': 3, 'date': 'tomorrow'},
        ],
      });
      final r = parseNudgeReply(raw, {3, 4});
      expect(r.actions.length, 3);
      final all = r.actions[0];
      expect(all.all, isTrue);
      expect(all.date, '2026-12-10');
      expect(all.label, 'Tick all 5');
      expect(r.actions[1].ids, [3, 4]);
      expect(r.actions[1].date, ''); // = today when applied
      expect(r.actions[2].ids, [3]);
      expect(r.actions[2].date, '');
      expect(r.actions[2].label, 'Tick them off');
      // Survives being stored and read back with its state.
      final back = actionsFromJson(r.copyWithApplied().actionsJson()).first;
      expect(back.all, isTrue);
      expect(back.state, ActionState.applied);
    });

    test('non-JSON reply becomes plain message', () {
      final r = parseNudgeReply('You are doing great.', {});
      expect(r.message, 'You are doing great.');
      expect(r.actions, isEmpty);
    });

    test('fields at top level of a create action still work', () {
      final r = parseNudgeReply('{"message":"ok","actions":[{"type":"create_habit","title":"Stretch","repeat":"daily"}]}', {});
      final d = r.actions.single.draft(today)!;
      expect(d.type, ItemType.habit);
      expect(d.repeatRule, 'daily');
    });

    test('action state round-trips through JSON', () {
      final r = parseNudgeReply('{"message":"m","actions":[{"type":"delete_task","id":1}]}', {1});
      final applied = r.actions.map((a) => a.withState(ActionState.applied)).toList();
      final back = actionsFromJson(jsonEncode(applied.map((a) => a.toJson()).toList()));
      expect(back.single.state, ActionState.applied);
      expect(back.single.id, 1);
    });
  });

  group('parseVoiceItems', () {
    test('builds drafts and defaults reminders to 15 min', () {
      final raw = jsonEncode({
        'items': [
          {'type': 'reminder', 'title': 'call the bank', 'date': '2026-12-11', 'time': '11:00'},
          {'type': 'task', 'title': 'Buy milk and eggs', 'category': 'shopping'},
          {'type': 'habit', 'title': 'Go to the gym', 'repeat': 'custom:1,3,5', 'time': '7:00'},
          {'type': 'task', 'title': '   '},
        ]
      });
      final items = parseVoiceItems(raw, today);
      expect(items.length, 3);
      expect(items[0].title, 'Call the bank');
      expect(items[0].remindBeforeMin, 15);
      expect(items[1].category, 'Shopping');
      expect(dateKey(items[1].date), '2026-12-10');
      expect(items[2].time, '07:00');
      expect(items[2].details(today), 'Mon, Wed, Fri · 7:00 AM');
    });
  });

  group('LlmClient', () {
    const cfg = AiConfig(provider: AiProvider('t', 'T', 'https://x.test/v1', 'm', '', ''), apiKey: 'k', model: 'm');

    test('returns content and sends JSON mode', () async {
      late Map body;
      final client = LlmClient(cfg, httpClient: MockClient((req) async {
        body = jsonDecode(req.body);
        expect(req.headers['Authorization'], 'Bearer k');
        return http.Response(jsonEncode({'choices': [{'message': {'content': '{"ok":true}'}}]}), 200);
      }));
      expect(await client.complete([{'role': 'user', 'content': 'hi'}]), '{"ok":true}');
      expect(body['response_format'], {'type': 'json_object'});
    });

    test('retries without JSON mode on 400', () async {
      var calls = 0;
      final client = LlmClient(cfg, httpClient: MockClient((req) async {
        calls++;
        final b = jsonDecode(req.body) as Map;
        if (b.containsKey('response_format')) return http.Response('{"error":"response_format unsupported"}', 400);
        return http.Response(jsonEncode({'choices': [{'message': {'content': 'hi'}}]}), 200);
      }));
      expect(await client.complete([{'role': 'user', 'content': 'hi'}]), 'hi');
      expect(calls, 2);
    });

    test('maps 429 and 401', () async {
      for (final (code, kind) in [(429, LlmErrorKind.rateLimited), (401, LlmErrorKind.badKey)]) {
        final client = LlmClient(cfg, httpClient: MockClient((_) async => http.Response('err', code)));
        await expectLater(
          client.complete([{'role': 'user', 'content': 'x'}]),
          throwsA(isA<LlmException>().having((e) => e.kind, 'kind', kind)),
        );
      }
    });

    test('no key -> noKey', () async {
      const noKey = AiConfig(provider: AiProvider('t', 'T', 'https://x.test', 'm', '', ''), apiKey: ' ', model: 'm');
      await expectLater(LlmClient(noKey).complete([]), throwsA(isA<LlmException>()));
    });
  });

  test('context summary lists items with ids and results', () {
    final items = [
      const Item(id: 1, type: ItemType.habit, title: 'Read', date: '2026-12-01', time: '22:30', repeatRule: 'daily', createdAt: ''),
      const Item(id: 2, type: ItemType.task, title: 'Pay rent', date: '2026-12-05', createdAt: ''),
    ];
    final ctx = buildContext(
      user: const UserProfile(name: 'Asha', createdAt: ''),
      facts: const [ProfileFact(text: 'Most active 7–10 AM', source: FactSource.auto, createdAt: '')],
      items: items,
      idx: {1: {'2026-12-08'}},
      now: DateTime(2026, 12, 10, 9),
    );
    expect(ctx, contains('USER: Asha'));
    expect(ctx, contains('Most active 7–10 AM'));
    expect(ctx, contains('1 | habit | Read | 22:30 | Daily'));
    expect(ctx, contains('OVERDUE'));
    expect(ctx, contains('Pay rent (#2, 2026-12-05)'));
    // Missed items carry their id so "yesterday I did it" can be ticked.
    expect(ctx, contains('missed: Read (#1) @22:30'));
  });
}

extension on NudgeReply {
  NudgeReply copyWithApplied() =>
      NudgeReply(message, [for (final a in actions) a.withState(ActionState.applied)]);
}
