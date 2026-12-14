import '../data/models.dart';
import 'draft_item.dart';
import 'interval.dart';
import 'repeat_rules.dart';

/// Rule-based speech -> items parser. Works with no internet and no AI key.
/// Handles phrases like "remind me to call the bank tomorrow at 11",
/// "add milk and eggs to my shopping list", "go to the gym three days a week".
List<DraftItem> parseSpeechOffline(String text, DateTime now) {
  final clauses = _splitClauses(text);
  final out = <DraftItem>[];
  for (final c in clauses) {
    final d = _parseClause(c, now);
    if (d != null) out.add(d);
  }
  if (out.isEmpty && text.trim().isNotEmpty) {
    // Spec fallback: keep the words as one plain task.
    out.add(DraftItem(type: ItemType.task, title: _capFirst(_tidy(text)), date: dayOnly(now)));
  }
  return out;
}

const _weekdayWords = {
  'monday': 1, 'mon': 1, 'tuesday': 2, 'tue': 2, 'tues': 2, 'wednesday': 3, 'wed': 3,
  'thursday': 4, 'thu': 4, 'thurs': 4, 'friday': 5, 'fri': 5, 'saturday': 6, 'sat': 6,
  'sunday': 7, 'sun': 7,
};
const _fullWeekday = r'(monday|tuesday|wednesday|thursday|friday|saturday|sunday)';
const _numberWords = {
  'one': 1, 'once': 1, 'two': 2, 'twice': 2, 'three': 3, 'thrice': 3, 'four': 4, 'five': 5,
  'six': 6, 'seven': 7, 'eight': 8, 'nine': 9, 'ten': 10, 'eleven': 11, 'twelve': 12,
  'fifteen': 15, 'twenty': 20, 'thirty': 30,
};

List<String> _splitClauses(String text) {
  final t = text.replaceAll(RegExp(r'[“”"]'), ' ');
  final parts = t.split(RegExp(r'[.!?;\n]+|\s+(?:and then|and also|also|then)\s+', caseSensitive: false));
  return parts.map((p) => p.trim()).where((p) => p.isNotEmpty).toList();
}

int? _num(String s) => int.tryParse(s) ?? _numberWords[s.toLowerCase()];

DraftItem? _parseClause(String clause, DateTime now) {
  var s = ' ${clause.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim()} ';
  final today = dayOnly(now);

  // ---- every N hours / minutes ("drink water every 2 hours") ----
  int? every;
  final ev = RegExp(r'\bevery (half an? |half )?(?:(\w+) )?(hours?|hrs?|minutes?|mins?)\b').firstMatch(s);
  if (ev != null) {
    final n = ev.group(1) != null ? 1 : (ev.group(2) == null ? 1 : _num(ev.group(2)!));
    if (n != null) {
      final hours = ev.group(3)!.startsWith('h');
      final min = ev.group(1) != null ? 30 : (hours ? n * 60 : n);
      if (min >= 15 && min <= 720) {
        every = snapInterval(min);
        s = s.replaceFirst(ev.group(0)!, ' ');
      }
    }
  }

  // ---- repeat ----
  String repeat = 'never';
  bool habitHint = false;
  final daysAWeek = RegExp(r'\b(\w+) (?:days|times) a week\b|\b(once|twice|thrice) a week\b').firstMatch(s);
  if (RegExp(r'\b(every ?day|daily|each day|every (?:morning|evening|night))\b').hasMatch(s)) {
    repeat = 'daily';
    s = s.replaceAll(RegExp(r'\b(every ?day|daily|each day)\b'), ' ');
    s = s.replaceAll(RegExp(r'\bevery (morning|evening|night)\b'), r' in the $1 ');
  } else if (RegExp(r'\b(on |every )?weekdays\b').hasMatch(s)) {
    repeat = 'weekdays';
    s = s.replaceAll(RegExp(r'\b(on |every )?weekdays\b'), ' ');
  } else if (RegExp(r'\bevery ' + _fullWeekday).hasMatch(s)) {
    final m = RegExp(r'\bevery ((?:' + _fullWeekday + r'(?:,? (?:and )?)?)+)').firstMatch(s)!;
    final days = RegExp(_fullWeekday).allMatches(m.group(1)!).map((e) => _weekdayWords[e.group(1)!]!);
    repeat = RepeatRule.custom(days).toString();
    s = s.replaceFirst(m.group(0)!, ' ');
  } else if (daysAWeek != null) {
    final n = _num(daysAWeek.group(1) ?? daysAWeek.group(2) ?? '') ?? 0;
    const spread = {
      1: [1], 2: [2, 4], 3: [1, 3, 5], 4: [1, 2, 4, 5], 5: [1, 2, 3, 4, 5], 6: [1, 2, 3, 4, 5, 6],
    };
    repeat = n >= 7 ? 'daily' : RepeatRule.custom(spread[n] ?? const [1, 3, 5]).toString();
    s = s.replaceFirst(daysAWeek.group(0)!, ' ');
  }
  if (repeat != 'never') habitHint = true;
  if (RegExp(r'\b(habit|i want to start|start (?:going|doing|to)|build a habit)\b').hasMatch(s)) habitHint = true;

  final isReminder = RegExp(r'\bremind(?:er)?\b').hasMatch(s);

  // ---- remind before ----
  int? remindBefore;
  final rb = RegExp(r'\b(\w+|an?) (minutes?|mins?|hours?) (?:before|early|earlier)\b').firstMatch(s);
  if (rb != null) {
    final w = rb.group(1)!;
    final n = (w == 'a' || w == 'an') ? 1 : (_num(w) ?? 15);
    remindBefore = rb.group(2)!.startsWith('h') ? n * 60 : n;
    s = s.replaceFirst(rb.group(0)!, ' ');
  }

  // ---- date ----
  DateTime date = today;
  bool explicitDate = false;
  if (RegExp(r'\bday after tomorrow\b').hasMatch(s)) {
    date = addDays(today, 2);
    explicitDate = true;
    s = s.replaceAll(RegExp(r'\b(the )?day after tomorrow\b'), ' ');
  } else if (RegExp(r'\btomorrow\b').hasMatch(s)) {
    date = addDays(today, 1);
    explicitDate = true;
    s = s.replaceAll(RegExp(r'\btomorrow\b'), ' ');
  } else if (RegExp(r'\btoday\b').hasMatch(s)) {
    explicitDate = true;
    s = s.replaceAll(RegExp(r'\btoday\b'), ' ');
  } else {
    final inDays = RegExp(r'\bin (\w+) days?\b').firstMatch(s);
    final wd = RegExp(r'\b(on |next |this |coming )?' + _fullWeekday + r'\b').firstMatch(s);
    if (inDays != null && _num(inDays.group(1)!) != null) {
      date = addDays(today, _num(inDays.group(1)!)!);
      explicitDate = true;
      s = s.replaceFirst(inDays.group(0)!, ' ');
    } else if (wd != null && repeat == 'never') {
      final target = _weekdayWords[wd.group(2)!]!;
      var ahead = (target - today.weekday + 7) % 7;
      final prefix = (wd.group(1) ?? '').trim();
      // "next friday" is read as the coming Friday, like most people mean it.
      if (ahead == 0 && prefix != 'this') ahead = 7;
      date = addDays(today, ahead);
      explicitDate = true;
      s = s.replaceFirst(wd.group(0)!, ' ');
    }
  }

  // ---- time ----
  String? time;
  final partOfDay = RegExp(r'\b(?:in the )?(morning|afternoon|evening|tonight|at night|night)\b').firstMatch(s);
  final pm = partOfDay != null && RegExp(r'afternoon|evening|tonight|night').hasMatch(partOfDay.group(1)!);
  if (partOfDay != null && partOfDay.group(1) == 'tonight') explicitDate = true;

  final tm = RegExp(r'\b(?:at |by |around )?(\d{1,2})(?:[:.](\d{2}))?\s*(a\.?m\.?|p\.?m\.?|o\s?clock|o.clock)(?=\W)').firstMatch(s) ??
      RegExp(r'\b(?:at |by |around )(\d{1,2})(?:[:.](\d{2}))?\b').firstMatch(s) ??
      RegExp(r'\b(\d{1,2})[:.](\d{2})\b').firstMatch(s);
  if (tm != null) {
    var h = int.parse(tm.group(1)!);
    final mi = int.tryParse(tm.group(2) ?? '') ?? 0;
    final suffix = (tm.groupCount >= 3 ? tm.group(3) : null)?.replaceAll('.', '') ?? '';
    if (suffix.startsWith('p') && h < 12) h += 12;
    if (suffix.startsWith('a') && h == 12) h = 0;
    if (!suffix.startsWith('a') && !suffix.startsWith('p')) {
      if (pm && h < 12) {
        h += 12;
      } else if (h >= 1 && h <= 6) {
        h += 12; // "at 5" almost always means 5 PM
      }
    }
    if (h < 24 && mi < 60) {
      time = '${h.toString().padLeft(2, '0')}:${mi.toString().padLeft(2, '0')}';
      s = s.replaceFirst(tm.group(0)!, ' ');
    }
  } else if (RegExp(r'\bnoon\b').hasMatch(s)) {
    time = '12:00';
    s = s.replaceAll(RegExp(r'\b(at )?noon\b'), ' ');
  } else if (partOfDay != null) {
    time = switch (partOfDay.group(1)) {
      'morning' => '09:00',
      'afternoon' => '14:00',
      'evening' => '18:00',
      _ => '20:00',
    };
  }
  if (partOfDay != null) s = s.replaceFirst(partOfDay.group(0)!, ' ');

  // ---- category / list ----
  String category = '';
  String? listName;
  final list = RegExp(r'\b(?:to|on|in) (?:my |the )?([a-z]+) list\b').firstMatch(s);
  if (list != null) {
    listName = list.group(1)!;
    s = s.replaceFirst(list.group(0)!, ' ');
  }

  // ---- title ----
  var title = s;
  final fillers = [
    r'^\s*(and|also|then|so|okay|ok|please|um|uh|hey nudge|nudge)\b',
    r"\b(can you |could you |please )?remind me (to |that i need to |that |about |of )?",
    r'\b(set|create|add|make) (a |an )?(reminder|task|habit|note)( to| for| that)?\b',
    r"\b(i want to start|i want to|i'd like to|i would like to|i need to|i have to|i've got to|i got to|i should|i must|i will|i'll|don't let me forget to|don't forget to|dont forget to|i'm going to|i am going to)\b",
    r'\bbuild a habit of\b',
    r'\b(start)\b(?= \w+ing)',
  ];
  for (final f in fillers) {
    for (var i = 0; i < 2; i++) {
      title = title.replaceFirst(RegExp(f), ' ');
    }
  }
  title = _tidy(title);
  // "going to the gym" -> "go to the gym"
  title = title.replaceFirstMapped(RegExp(r'^(\w+?)ing\b'), (m) {
    const map = {'go': 'go', 'read': 'read', 'walk': 'walk', 'call': 'call', 'drink': 'drink', 'meditat': 'meditate', 'runn': 'run', 'writ': 'write', 'study': 'study', 'cook': 'cook', 'swimm': 'swim', 'exercis': 'exercise', 'stretch': 'stretch', 'pay': 'pay', 'clean': 'clean', 'journal': 'journal'};
    return map[m.group(1)!] ?? m.group(0)!;
  });
  if (RegExp(r'^add ').hasMatch(title) && listName != null) {
    title = title.substring(4);
    if (listName == 'shopping' || listName == 'grocery' || listName == 'groceries') title = 'buy $title';
  } else if (title.startsWith('add ')) {
    title = title.substring(4);
  }
  title = _tidy(title);
  if (title.isEmpty || RegExp(r'^(and|the|a|to|it|that|this)$').hasMatch(title)) return null;

  if (every != null) {
    return DraftItem(
      type: ItemType.reminder,
      title: _capFirst(title),
      date: today,
      repeatRule: 'daily',
      intervalMin: every,
    );
  }

  // ---- type ----
  ItemType type;
  if (isReminder) {
    type = ItemType.reminder;
  } else if (habitHint) {
    type = ItemType.habit;
  } else if (time != null && explicitDate) {
    type = ItemType.reminder;
  } else {
    type = ItemType.task;
  }
  if (type == ItemType.reminder && time != null) remindBefore ??= 15;

  if (listName != null) {
    category = _capFirst(listName == 'grocery' || listName == 'groceries' ? 'shopping' : listName);
  } else if (type != ItemType.habit) {
    category = _guessCategory(title);
  }

  return DraftItem(
    type: type,
    title: _capFirst(title),
    category: category,
    date: type == ItemType.habit && !explicitDate ? today : date,
    time: time,
    repeatRule: repeat,
    remindBeforeMin: remindBefore,
  );
}

String _guessCategory(String title) {
  if (RegExp(r'\b(bill|rent|emi|pay|recharge|electricity|insurance|tax)\b').hasMatch(title)) return 'Bills';
  if (RegExp(r'\b(gym|walk|run|yoga|water|workout|exercise|meditat\w*|doctor|medicine|pills?)\b').hasMatch(title)) {
    return 'Health';
  }
  if (RegExp(r'\b(meeting|email|mail|report|client|office|deck|standup|stand-up|review|deadline|boss|team)\b')
      .hasMatch(title)) {
    return 'Work';
  }
  return '';
}

String _tidy(String s) {
  var t = s.replaceAll(RegExp(r'[,]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  // strip dangling joiners at either end
  for (var i = 0; i < 3; i++) {
    t = t
        .replaceFirst(RegExp(r'^(and|to|at|on|for|by|so|that|the day)\s+'), '')
        .replaceFirst(RegExp(r'\s+(and|to|at|on|for|by|so|that|please|ok|okay)$'), '')
        .trim();
  }
  return t;
}

String _capFirst(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
