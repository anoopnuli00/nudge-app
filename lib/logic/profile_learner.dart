import '../data/models.dart';
import 'draft_item.dart';
import 'repeat_rules.dart';
import 'streaks.dart';

const _weekdayPlural = ['Mondays', 'Tuesdays', 'Wednesdays', 'Thursdays', 'Fridays', 'Saturdays', 'Sundays'];

String _hourLabel(int h) {
  final h12 = h % 12 == 0 ? 12 : h % 12;
  return '$h12 ${h < 12 || h == 24 ? 'AM' : 'PM'}';
}

String _rangeLabel(int start, int end) {
  // "7–10 AM" when both ends share AM/PM, else "11 AM–2 PM"
  final a = _hourLabel(start);
  final b = _hourLabel(end % 24);
  final sameHalf = (start < 12) == ((end % 24) < 12) && end < 24;
  if (sameHalf) return '${a.split(' ').first}–$b';
  return '$a–$b';
}

/// Time-based facts worked out from the last 30 days of history by simple
/// counting (no AI). Run once a day.
List<String> learnFacts(List<Item> items, List<CheckIn> checkIns, DateTime now) {
  final today = dayOnly(now);
  final from = addDays(today, -30);
  final facts = <String>[];

  // 1. Most active 3-hour window, from when things were ticked.
  final hours = List.filled(24, 0);
  var total = 0;
  for (final c in checkIns) {
    if (!c.done || c.doneAt == null) continue;
    final t = DateTime.tryParse(c.doneAt!);
    if (t == null || t.isBefore(from)) continue;
    hours[t.hour]++;
    total++;
  }
  if (total >= 8) {
    var best = 0;
    var bestStart = 0;
    for (var h = 5; h <= 21; h++) {
      final s = hours[h] + hours[h + 1] + hours[h + 2];
      // On a tie, prefer the window centred on the busiest hour.
      if (s > best || (s == best && hours[h + 1] > hours[bestStart + 1])) {
        best = s;
        bestStart = h;
      }
    }
    if (best >= total * 0.35) facts.add('Most active ${_rangeLabel(bestStart, bestStart + 3)}');
  }

  // 2. Late items get skipped.
  final idx = buildDoneIndex(checkIns);
  var lateDue = 0;
  var lateDone = 0;
  var otherDue = 0;
  var otherDone = 0;
  for (var d = from; d.isBefore(today); d = addDays(d, 1)) {
    for (final it in items) {
      if (it.time == null || !isDueOn(it, d)) continue;
      final h = int.tryParse(it.time!.split(':').first) ?? 0;
      final done = isDone(idx, it, d);
      if (h >= 22) {
        lateDue++;
        if (done) lateDone++;
      } else {
        otherDue++;
        if (done) otherDone++;
      }
    }
  }
  if (lateDue >= 4) {
    final lateRate = lateDone / lateDue;
    final otherRate = otherDue == 0 ? 1.0 : otherDone / otherDue;
    if (lateRate < 0.5 && lateRate < otherRate - 0.15) facts.add('Skips tasks after 10 PM');
  }

  // 3. Most-missed habit and its worst weekday.
  final missedByHabit = <int, List<int>>{};
  for (var d = from; d.isBefore(today); d = addDays(d, 1)) {
    for (final it in items.where((i) => i.type == ItemType.habit)) {
      if (isDueOn(it, d) && !isDone(idx, it, d)) {
        missedByHabit.putIfAbsent(it.id!, () => []).add(d.weekday);
      }
    }
  }
  if (missedByHabit.isNotEmpty) {
    final worst = missedByHabit.entries.reduce((a, b) => a.value.length >= b.value.length ? a : b);
    if (worst.value.length >= 3) {
      final counts = List.filled(8, 0);
      for (final w in worst.value) {
        counts[w]++;
      }
      var wd = 1;
      for (var i = 2; i <= 7; i++) {
        if (counts[i] > counts[wd]) wd = i;
      }
      final title = items.firstWhere((i) => i.id == worst.key).title;
      facts.add(counts[wd] >= 2 ? 'Often misses ${title.toLowerCase()} on ${_weekdayPlural[wd - 1]}' : 'Often misses ${title.toLowerCase()}');
    }
  }

  // 4. Habits that are going well.
  for (final it in items.where((i) => i.type == ItemType.habit)) {
    final s = currentStreak(it, idx[it.id] ?? const {}, today);
    if (s >= 14) {
      facts.add('Keeps up ${it.title.toLowerCase()}');
      break;
    }
  }
  return facts;
}

/// A tip without AI, for when there is no key or no internet.
String localTip(List<Item> items, DoneIndex idx, DateTime now, String name) {
  final today = dayOnly(now);
  // A habit missed at least twice in the last week at a late time -> move it.
  for (final it in items.where((i) => i.type == ItemType.habit)) {
    var missed = 0;
    for (var i = 1; i <= 7; i++) {
      final d = addDays(today, -i);
      if (isDueOn(it, d) && !isDone(idx, it, d)) missed++;
    }
    if (missed >= 2) {
      final h = it.time == null ? null : int.tryParse(it.time!.split(':').first);
      if (h != null && h >= 21) {
        return 'You missed ${it.title.toLowerCase()} $missed times this week. Try moving it to ${formatTime12('20:30')}, before you get tired.';
      }
      return 'You missed ${it.title.toLowerCase()} $missed times this week. Start small today, even 5 minutes counts.';
    }
  }
  // Cheer the longest streak.
  Item? bestItem;
  var best = 0;
  for (final it in items.where((i) => i.type == ItemType.habit)) {
    final s = currentStreak(it, idx[it.id] ?? const {}, today);
    if (s > best) {
      best = s;
      bestItem = it;
    }
  }
  if (bestItem != null && best >= 3) {
    return '${bestItem.title} is on a $best-day streak. Keep it going today!';
  }
  final due = items.where((i) => isDueOn(i, today)).length;
  if (due == 0) {
    return name.isEmpty ? 'Nothing planned yet. Tap the mic and tell me what is on your mind.' : 'Nothing planned yet, $name. Tap the mic and tell me what is on your mind.';
  }
  if (items.every((i) => i.type != ItemType.habit)) {
    return 'Add one small habit, like a 10-minute walk. Small daily wins build streaks.';
  }
  return 'You have $due things today. Start with the quickest one to get going.';
}
