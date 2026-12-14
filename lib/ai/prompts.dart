import '../data/models.dart';
import '../logic/draft_item.dart';
import '../logic/interval.dart';
import '../logic/repeat_rules.dart';
import '../logic/streaks.dart';

const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

String _hhmm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

String nowLine(DateTime now) => 'Now: ${_weekdays[now.weekday - 1]} ${dateKey(now)}, ${_hhmm(now)}.';

const _style = 'Style: short, plain words, warm and kind. No emoji. No markdown headings.';

String chatSystemPrompt(DateTime now) => '''
You are Nudge, the helper inside a personal checklist, reminder and habit app. You learn how the user works and help them plan around it.
$_style Keep messages under 80 words unless you list a plan.
${nowLine(now)}

Always reply with ONE JSON object and nothing else:
{"message": "text for the user", "actions": [ ... ]}
"actions" may be empty. Each action is a change the user can accept with one tap. Nothing changes until they tap, so suggest freely but only what helps.
Action shapes:
- {"type":"create_task","label":"button text","item":{"type":"task|reminder","title":"...","date":"YYYY-MM-DD","time":"HH:MM or null","repeat":"never","category":"Work|Health|Bills|...","remind_before_min":15}}
- Repeating nudge such as "drink water every 2 hours" or "stretch every hour": {"type":"create_task","label":"...","item":{"type":"reminder","title":"Drink water","every_min":120}}. It pings every every_min minutes (30 to 180) between the user's wake and sleep times, every day; leave out time and repeat.
- {"type":"create_habit","label":"...","item":{"title":"...","date":"YYYY-MM-DD","time":"HH:MM or null","repeat":"daily|weekdays|custom:1,3,5"}}
- {"type":"update_task","label":"Move to 8:30 PM","id":123,"changes":{"time":"20:30","date":"YYYY-MM-DD","title":"..."}}
- {"type":"delete_task","label":"Delete it","id":123}
- {"type":"add_profile_fact","label":"Remember this","text":"Goes to the gym Mon, Wed, Fri"}
- {"type":"mark_done","label":"Tick all 5","date":"YYYY-MM-DD","all":true} or {"type":"mark_done","label":"Tick 2","date":"YYYY-MM-DD","ids":[12,15]}
Rules:
- Only use ids from the item list you are given. Never invent ids.
- Dates are YYYY-MM-DD, times are 24-hour HH:MM. In custom repeat, 1 = Monday ... 7 = Sunday.
- To plan a day or week, return several create_task actions with times, and name the day in the message.
- To clean up overdue items, propose update_task (move to a new date) or delete_task for each.
- When the user says they finished, did or completed things ("today I completed all my tasks", "done with the gym"), offer mark_done for that day. Use "all":true for everything or all their tasks, else list the ids of the items they named from that day. Never a future date. Put how many in the label, e.g. "Tick all 5" (count that day's items not yet [done]).
- When the user tells you a lasting fact about their life or routine, offer add_profile_fact.
- Keep labels short (2 to 5 words).
- If you just answer a question, return an empty actions list.''';

const voiceSystemPrompt = '''
You turn a spoken note into checklist items for a personal planner app.
Reply with ONE JSON object and nothing else:
{"items":[{"type":"task|reminder|habit","title":"...","date":"YYYY-MM-DD","time":"HH:MM or null","repeat":"never|daily|weekdays|custom:1,3,5","category":"","remind_before_min":15 or null,"every_min":null}]}
Rules:
- One item per separate thing the person wants to do or remember. Ignore filler words.
- Titles: short, in English, start with a verb ("Call the bank", "Buy milk and eggs"). The speech may mix English with Telugu or Hindi: still write items in English.
- "remind me" or a specific time for a one-off thing -> type "reminder" with remind_before_min 15 unless they say otherwise.
- Repeating good routines ("every day", "three days a week", "start going to the gym") -> type "habit". For "N days a week" pick spread-out days, e.g. 3 -> custom:1,3,5.
- "every N hours" or "every N minutes" nudges ("remind me to drink water every 2 hours") -> type "reminder" with every_min in minutes (e.g. 120), time null. These ping all day while awake.
- Shopping or named lists ("add milk to my shopping list") -> type "task", category = the list name capitalised.
- Resolve words like "tomorrow" or "Friday" to real dates from the current date. No date said -> today. Times: "at 11" -> 11:00, "at 5" -> 17:00, "tonight" -> 20:00.
- Use category Work, Health or Bills when it clearly fits, else "".''';

String tipSystemPrompt(DateTime now) => '''
You are Nudge, a kind helper in a checklist and habit app. Write ONE short, specific tip for today (max 25 words) based on the user's data, for example suggesting a better time for a habit they keep missing, or cheering a streak.
$_style
${nowLine(now)}
Reply with ONE JSON object: {"tip": "..."}''';

/// Compact text summary of the user's data sent with each request.
/// Only what one request needs: profile, the next 7 days of items, and the
/// last 14 days of results.
String buildContext({
  required UserProfile? user,
  required List<ProfileFact> facts,
  required List<Item> items,
  required DoneIndex idx,
  required DateTime now,
}) {
  final today = dayOnly(now);
  final b = StringBuffer();
  b.writeln('USER: ${user?.name ?? 'unknown'}; wakes ${user?.wakeTime ?? '07:00'}, sleeps ${user?.sleepTime ?? '23:00'}.');
  if (facts.isNotEmpty) {
    b.writeln('WHAT YOU KNOW ABOUT THEM:');
    for (final f in facts) {
      b.writeln('- ${f.text}');
    }
  }

  b.writeln('ITEMS (id | type | title | time | repeat | category | start date | streak):');
  for (final it in items.take(80)) {
    final done = idx[it.id] ?? const <String>{};
    final streak = it.type == ItemType.habit ? '${currentStreak(it, done, today)}d' : '-';
    final rule = RepeatRule.parse(it.repeatRule);
    final when = it.isInterval ? intervalLabel(it.intervalMin!).toLowerCase() : (it.time ?? 'any time');
    b.writeln('${it.id} | ${it.type.name} | ${it.title} | $when | ${rule.repeats ? rule.label : 'once'} | '
        '${it.category.isEmpty ? '-' : it.category} | ${it.date} | $streak${it.smartTiming ? ' | smart timing on' : ''}');
  }

  b.writeln('NEXT 7 DAYS:');
  for (var i = 0; i < 7; i++) {
    final d = addDays(today, i);
    final due = items.where((it) => isDueOn(it, d)).toList();
    final list = due.map((it) {
      final mark = isDone(idx, it, d) ? ' [done]' : '';
      return '${it.time ?? ''} ${it.title} (#${it.id})$mark'.trim();
    }).join('; ');
    b.writeln('${_weekdays[d.weekday - 1].substring(0, 3)} ${dateKey(d)}: ${list.isEmpty ? 'nothing' : list}');
  }

  b.writeln('LAST 14 DAYS RESULTS:');
  for (var i = 14; i >= 1; i--) {
    final d = addDays(today, -i);
    final due = items.where((it) => isDueOn(it, d)).toList();
    if (due.isEmpty) continue;
    final missed = due.where((it) => !isDone(idx, it, d)).toList();
    final pct = ((due.length - missed.length) * 100 / due.length).round();
    final missedText = missed.isEmpty
        ? ''
        : ' missed: ${missed.take(6).map((it) => '${it.title} (#${it.id})${it.time != null ? ' @${it.time}' : ''}').join(', ')}';
    b.writeln('${_weekdays[d.weekday - 1].substring(0, 3)} ${dateKey(d)}: $pct% done$missedText');
  }

  final overdue = items
      .where((it) => !RepeatRule.parse(it.repeatRule).repeats && parseDateKey(it.date).isBefore(today))
      .where((it) => !isDone(idx, it, parseDateKey(it.date)))
      .toList();
  if (overdue.isNotEmpty) {
    b.writeln('OVERDUE (not done, date passed): ${overdue.map((it) => '${it.title} (#${it.id}, ${it.date})').join('; ')}');
  }
  return b.toString();
}

String voiceUserPrompt(String spoken, DateTime now) =>
    '${nowLine(now)} Today is ${friendlyDate(now, now)}.\nSpoken note:\n"""$spoken"""';
