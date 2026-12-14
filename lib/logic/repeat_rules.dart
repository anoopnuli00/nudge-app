import '../data/models.dart';

/// Repeat rules are stored as strings:
///   'never'            one-off, due only on the item's date
///   'daily'            every day from the start date
///   'weekdays'         Monday to Friday
///   'custom:1,3,5'     ISO weekdays (1 = Monday ... 7 = Sunday)
class RepeatRule {
  final String kind; // never, daily, weekdays, custom
  final Set<int> days; // only for custom

  const RepeatRule._(this.kind, [this.days = const {}]);

  static const never = RepeatRule._('never');
  static const daily = RepeatRule._('daily');
  static const weekdays = RepeatRule._('weekdays');
  factory RepeatRule.custom(Iterable<int> days) {
    final s = days.where((d) => d >= 1 && d <= 7).toSet();
    if (s.isEmpty) return never;
    if (s.length == 7) return daily;
    if (s.length == 5 && s.containsAll([1, 2, 3, 4, 5])) return weekdays;
    return RepeatRule._('custom', s);
  }

  factory RepeatRule.parse(String? s) {
    if (s == null || s.isEmpty || s == 'never') return never;
    if (s == 'daily') return daily;
    if (s == 'weekdays') return weekdays;
    if (s.startsWith('custom:')) {
      final days = s.substring(7).split(',').map((e) => int.tryParse(e.trim())).whereType<int>();
      return RepeatRule.custom(days);
    }
    return never;
  }

  bool get repeats => kind != 'never';

  @override
  String toString() {
    if (kind == 'custom') return 'custom:${(days.toList()..sort()).join(',')}';
    return kind;
  }

  bool matchesWeekday(int weekday) {
    switch (kind) {
      case 'daily':
        return true;
      case 'weekdays':
        return weekday <= 5;
      case 'custom':
        return days.contains(weekday);
      default:
        return false;
    }
  }

  static const _short = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  /// Human label, e.g. "Daily", "Mon, Wed, Fri".
  String get label {
    switch (kind) {
      case 'daily':
        return 'Daily';
      case 'weekdays':
        return 'Weekdays';
      case 'custom':
        return (days.toList()..sort()).map((d) => _short[d - 1]).join(', ');
      default:
        return 'Never';
    }
  }
}

/// Is [item] due on [day], to be ticked off? Repeating items are due from
/// their start date on every matching weekday. One-off items are due only on
/// their date. "Every N hours" reminders are never due: they have nothing to
/// tick and stay out of progress, streaks and stats (see [intervalActiveOn]).
bool isDueOn(Item item, DateTime day) {
  if (item.archived || item.isInterval) return false;
  final start = parseDateKey(item.date);
  final d = dayOnly(day);
  if (d.isBefore(start)) return false;
  final rule = RepeatRule.parse(item.repeatRule);
  if (!rule.repeats) return sameDay(d, start);
  return rule.matchesWeekday(d.weekday);
}

/// Does an "every N hours" reminder ping on [day]? Every day from its start.
bool intervalActiveOn(Item item, DateTime day) =>
    item.isInterval && !item.archived && !dayOnly(day).isBefore(parseDateKey(item.date));

List<Item> itemsDueOn(Iterable<Item> items, DateTime day) {
  final list = items.where((i) => isDueOn(i, day)).toList();
  list.sort((a, b) {
    final ta = a.time ?? '';
    final tb = b.time ?? '';
    // All-day items after the first timed ones would look odd; put them by
    // creation order among themselves and before timed items with no time.
    if (ta.isEmpty && tb.isEmpty) return (a.id ?? 0).compareTo(b.id ?? 0);
    if (ta.isEmpty) return -1;
    if (tb.isEmpty) return 1;
    return ta.compareTo(tb);
  });
  return list;
}
