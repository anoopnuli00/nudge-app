import '../data/models.dart';
import 'repeat_rules.dart';
import 'streaks.dart';

/// Totals for a period. Future days never count.
class PeriodStats {
  final int due;
  final int done;
  const PeriodStats(this.due, this.done);
  int get open => due - done;

  /// Done % (0-100, rounded). Null when nothing was due.
  int? get percent => due == 0 ? null : (done * 100 / due).round();
}

PeriodStats periodStats(Iterable<Item> items, DoneIndex idx, DateTime from, DateTime to, DateTime today) {
  final t = dayOnly(today);
  var due = 0;
  var done = 0;
  for (var d = dayOnly(from); !d.isAfter(to); d = addDays(d, 1)) {
    if (d.isAfter(t)) break;
    final r = dayResult(items, idx, d);
    due += r.due;
    done += r.done;
  }
  return PeriodStats(due, done);
}

/// Change line value: this period's % minus last period's %. Null if either
/// period has nothing due.
int? percentChange(PeriodStats current, PeriodStats previous) {
  final a = current.percent;
  final b = previous.percent;
  if (a == null || b == null) return null;
  return a - b;
}

/// One bar in the "Tasks completed" chart.
class Bar {
  final String label;
  final int? percent; // null = future / nothing due
  final bool current;
  final bool future;
  const Bar(this.label, this.percent, {this.current = false, this.future = false});
}

const _dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const monthNames = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const monthLongNames = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December'
];

/// Week view: one bar per day Mon-Sun for the week starting [monday].
List<Bar> weekBars(Iterable<Item> items, DoneIndex idx, DateTime monday, DateTime today) {
  final t = dayOnly(today);
  return List.generate(7, (i) {
    final d = addDays(monday, i);
    if (d.isAfter(t)) return Bar(_dayNames[i], null, future: true);
    final r = dayResult(items, idx, d);
    return Bar(_dayNames[i], r.due == 0 ? null : (r.done * 100 / r.due).round(), current: sameDay(d, t));
  });
}

/// Month view: one bar per month for the 6 months ending with [month].
List<Bar> monthBars(Iterable<Item> items, DoneIndex idx, DateTime month, DateTime today) {
  final t = dayOnly(today);
  return List.generate(6, (i) {
    final m = DateTime(month.year, month.month - 5 + i, 1);
    final end = DateTime(m.year, m.month + 1, 0);
    if (m.isAfter(t)) return Bar(monthNames[m.month - 1], null, future: true);
    final s = periodStats(items, idx, m, end, t);
    final isCur = m.year == t.year && m.month == t.month;
    return Bar(monthNames[m.month - 1], s.percent, current: isCur);
  });
}

/// Habit map shade for a day: 0 = none done (lightest) then 1-33%, 34-66%,
/// 67-100% of that day's habits. -1 = future day or no habits due.
int habitShade(Iterable<Item> items, DoneIndex idx, DateTime day, DateTime today) {
  if (dayOnly(day).isAfter(dayOnly(today))) return -1;
  final r = dayResult(items, idx, day, onlyType: ItemType.habit);
  if (r.due == 0) return -1;
  if (r.done == 0) return 0;
  final pct = r.done * 100 / r.due;
  if (pct <= 33.34) return 1;
  if (pct <= 66.67) return 2;
  return 3;
}

/// "8 of 10 days good" for the habit map header: good days / past days with
/// anything due, within [month] up to today.
(int, int) goodDaysInMonth(Iterable<Item> items, DoneIndex idx, DateTime month, DateTime today) {
  final t = dayOnly(today);
  final end = DateTime(month.year, month.month + 1, 0);
  var good = 0;
  var counted = 0;
  for (var d = DateTime(month.year, month.month, 1); !d.isAfter(end) && !d.isAfter(t); d = addDays(d, 1)) {
    final r = dayResult(items, idx, d);
    if (r.due == 0) continue;
    counted++;
    if (isGoodDay(r)) good++;
  }
  return (good, counted);
}

/// Plain insight line without AI: best day of the week and most-missed habit.
String localInsight(Iterable<Item> items, DoneIndex idx, DateTime from, DateTime to, DateTime today) {
  final t = dayOnly(today);
  DateTime? bestDay;
  double bestRatio = -1;
  final missed = <int, int>{};
  for (var d = dayOnly(from); !d.isAfter(to) && !d.isAfter(t); d = addDays(d, 1)) {
    final r = dayResult(items, idx, d);
    if (r.due > 0 && r.ratio > bestRatio) {
      bestRatio = r.ratio;
      bestDay = d;
    }
    if (sameDay(d, t)) continue;
    for (final it in items) {
      if (it.type == ItemType.habit && isDueOn(it, d) && !isDone(idx, it, d)) {
        missed[it.id!] = (missed[it.id!] ?? 0) + 1;
      }
    }
  }
  if (bestDay == null) return 'Add a few tasks and tick them off to see insights here.';
  final names = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
  var s = '${names[bestDay.weekday - 1]} was your best day.';
  if (missed.isNotEmpty) {
    final worst = missed.entries.reduce((a, b) => a.value >= b.value ? a : b);
    final item = items.firstWhere((i) => i.id == worst.key);
    s += ' ${item.title} is the habit you miss most.';
  } else if (items.any((i) => i.type == ItemType.habit)) {
    s += ' No habits missed. Lovely.';
  }
  return s;
}
