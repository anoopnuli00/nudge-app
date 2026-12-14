import '../data/models.dart';
import 'repeat_rules.dart';

/// Done check-ins indexed by item id -> set of date keys.
typedef DoneIndex = Map<int, Set<String>>;

DoneIndex buildDoneIndex(Iterable<CheckIn> checkIns) {
  final idx = <int, Set<String>>{};
  for (final c in checkIns) {
    if (c.done) idx.putIfAbsent(c.itemId, () => <String>{}).add(c.date);
  }
  return idx;
}

bool isDone(DoneIndex idx, Item item, DateTime day) =>
    item.id != null && (idx[item.id!]?.contains(dateKey(day)) ?? false);

/// How far back streak scans go. Older history is covered by best_streak.
const maxLookbackDays = 800;

/// A habit's current streak: days in a row, ending today or yesterday, with a
/// done check-in on every day the habit was due.
/// - Days the habit is not due do not break the streak (and do not count).
/// - If today is due but not done yet, the streak still counts up to yesterday.
/// - It breaks when a due day before today has no check-in.
int currentStreak(Item item, Set<String> doneDates, DateTime today) {
  final t = dayOnly(today);
  final start = parseDateKey(item.date);
  var streak = 0;
  for (var i = 0; i < maxLookbackDays; i++) {
    final d = addDays(t, -i);
    if (d.isBefore(start)) break;
    if (!isDueOn(item, d)) continue;
    final done = doneDates.contains(dateKey(d));
    if (done) {
      streak++;
    } else if (i == 0) {
      continue; // today not done yet: does not break
    } else {
      break;
    }
  }
  return streak;
}

/// Longest run ever, from the start date up to today. Today counts only if
/// done (an unfinished today never breaks a run).
int longestStreak(Item item, Set<String> doneDates, DateTime today) {
  final t = dayOnly(today);
  var d = parseDateKey(item.date);
  final earliest = addDays(t, -maxLookbackDays);
  if (d.isBefore(earliest)) d = earliest;
  var best = 0;
  var run = 0;
  while (!d.isAfter(t)) {
    if (isDueOn(item, d)) {
      if (doneDates.contains(dateKey(d))) {
        run++;
        if (run > best) best = run;
      } else if (!sameDay(d, t)) {
        run = 0;
      }
    }
    d = addDays(d, 1);
  }
  return best;
}

/// Best streak to show: the stored value or the freshly worked out one.
int bestStreak(Item item, Set<String> doneDates, DateTime today) {
  final computed = longestStreak(item, doneDates, today);
  final cur = currentStreak(item, doneDates, today);
  return [item.bestStreak, computed, cur].reduce((a, b) => a > b ? a : b);
}

/// Due and done counts for one day across all items.
class DayResult {
  final int due;
  final int done;
  const DayResult(this.due, this.done);
  double get ratio => due == 0 ? 0 : done / due;
}

DayResult dayResult(Iterable<Item> items, DoneIndex idx, DateTime day, {ItemType? onlyType}) {
  var due = 0;
  var done = 0;
  for (final it in items) {
    if (onlyType != null && it.type != onlyType) continue;
    if (!isDueOn(it, day)) continue;
    due++;
    if (isDone(idx, it, day)) done++;
  }
  return DayResult(due, done);
}

/// A day is "good" when at least [threshold] of its items were done.
bool isGoodDay(DayResult r, {double threshold = 0.8}) => r.due > 0 && r.ratio >= threshold - 1e-9;

/// Overall streak (Today screen): days in a row where at least 80% of that
/// day's items were done. Days with nothing due are skipped. Today counts only
/// once it reaches the threshold; until then the streak counts to yesterday.
int overallStreak(Iterable<Item> items, DoneIndex idx, DateTime today, {double threshold = 0.8}) {
  final t = dayOnly(today);
  DateTime? earliest;
  for (final it in items) {
    final s = parseDateKey(it.date);
    if (earliest == null || s.isBefore(earliest)) earliest = s;
  }
  if (earliest == null) return 0;
  var streak = 0;
  for (var i = 0; i < maxLookbackDays; i++) {
    final d = addDays(t, -i);
    if (d.isBefore(earliest)) break;
    final r = dayResult(items, idx, d);
    if (r.due == 0) continue;
    if (isGoodDay(r, threshold: threshold)) {
      streak++;
    } else if (i == 0) {
      continue;
    } else {
      break;
    }
  }
  return streak;
}

/// State of one of the 7 small bars on a habit card.
enum DayMark { done, missed, pending, notDue, beforeStart }

/// Marks for the last 7 days ending today (oldest first).
List<DayMark> lastSevenDays(Item item, Set<String> doneDates, DateTime today) {
  final t = dayOnly(today);
  final start = parseDateKey(item.date);
  return List.generate(7, (i) {
    final d = addDays(t, i - 6);
    if (d.isBefore(start)) return DayMark.beforeStart;
    if (!isDueOn(item, d)) return DayMark.notDue;
    if (doneDates.contains(dateKey(d))) return DayMark.done;
    return sameDay(d, t) ? DayMark.pending : DayMark.missed;
  });
}
