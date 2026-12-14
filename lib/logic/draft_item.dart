import '../data/models.dart';
import 'interval.dart';
import 'repeat_rules.dart';

/// An item suggested from speech or by Nudge, before the user saves it.
class DraftItem {
  ItemType type;
  String title;
  String notes;
  String category;
  DateTime date;
  String? time; // HH:mm
  String repeatRule;
  int? remindBeforeMin;
  int? intervalMin; // reminders: every N minutes between wake and sleep
  bool keep;

  DraftItem({
    required this.type,
    required this.title,
    this.notes = '',
    this.category = '',
    required this.date,
    this.time,
    this.repeatRule = 'never',
    this.remindBeforeMin,
    this.intervalMin,
    this.keep = true,
  });

  Item toItem(String createdAt, {String? voiceClipPath}) => Item(
        type: type,
        title: title,
        notes: notes,
        category: category,
        date: dateKey(date),
        time: time,
        repeatRule: repeatRule,
        remindBeforeMin: remindBeforeMin,
        intervalMin: intervalMin,
        voiceClipPath: voiceClipPath,
        createdAt: createdAt,
      );

  /// Builds a draft from a JSON map (AI output). Unknown or bad values fall
  /// back to safe defaults. Returns null when there is no title.
  static DraftItem? fromJson(Map<String, dynamic> m, DateTime today) {
    final title = (m['title'] ?? '').toString().trim();
    if (title.isEmpty) return null;
    final typeStr = (m['type'] ?? 'task').toString().toLowerCase();
    final type = typeStr == 'habit'
        ? ItemType.habit
        : typeStr == 'reminder'
            ? ItemType.reminder
            : ItemType.task;
    DateTime date = dayOnly(today);
    final ds = m['date']?.toString();
    if (ds != null && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(ds)) {
      try {
        date = parseDateKey(ds);
      } catch (_) {}
    }
    String? time;
    final ts = m['time']?.toString();
    if (ts != null) {
      final tm = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(ts);
      if (tm != null) {
        final h = int.parse(tm.group(1)!);
        final mi = int.parse(tm.group(2)!);
        if (h < 24 && mi < 60) time = '${h.toString().padLeft(2, '0')}:${mi.toString().padLeft(2, '0')}';
      }
    }
    final repeat = RepeatRule.parse(m['repeat']?.toString() ?? m['repeat_rule']?.toString()).toString();
    int? remind;
    final r = m['remind_before_min'];
    if (r is num) remind = r.toInt();
    if (r is String) remind = int.tryParse(r);
    // "Every N hours" reminder: always daily, no fixed time.
    int? every;
    final e = m['every_min'] ?? m['interval_min'];
    if (e is num) every = e.toInt();
    if (e is String) every = int.tryParse(e);
    if (every != null) every = every < 15 || every > 720 ? null : snapInterval(every);
    if (every != null) {
      return DraftItem(
        type: ItemType.reminder,
        title: _cap(title),
        notes: (m['notes'] ?? '').toString(),
        category: _cap((m['category'] ?? m['list'] ?? '').toString()),
        date: date,
        repeatRule: 'daily',
        intervalMin: every,
      );
    }
    if (remind == null && type == ItemType.reminder && time != null) remind = 15;
    return DraftItem(
      type: type,
      title: _cap(title),
      notes: (m['notes'] ?? '').toString(),
      category: _cap((m['category'] ?? m['list'] ?? '').toString()),
      date: date,
      time: time,
      repeatRule: repeat,
      remindBeforeMin: remind,
    );
  }

  /// Details line, e.g. "Tomorrow, Fri 11 Dec · 11:00 AM · remind 15 min before".
  String details(DateTime today) {
    final parts = <String>[];
    final rule = RepeatRule.parse(repeatRule);
    if (intervalMin != null) {
      parts.add(intervalLabel(intervalMin!));
      parts.add('while awake');
    } else if (rule.repeats) {
      parts.add(rule.label);
    } else {
      parts.add(friendlyDate(date, today));
    }
    if (time != null && intervalMin == null) parts.add(formatTime12(time!));
    if (remindBeforeMin != null && time != null) parts.add('remind $remindBeforeMin min before');
    if (category.isNotEmpty && type != ItemType.habit) parts.add(category);
    return parts.join(' · ');
  }
}

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

const _wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _mo = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String shortDate(DateTime d) => '${_wd[d.weekday - 1]} ${d.day} ${_mo[d.month - 1]}';

String friendlyDate(DateTime d, DateTime today) {
  final t = dayOnly(today);
  if (sameDay(d, t)) return 'Today, ${d.day} ${_mo[d.month - 1]}';
  if (sameDay(d, addDays(t, 1))) return 'Tomorrow, ${shortDate(d)}';
  return shortDate(d);
}

/// '18:30' -> '6:30 PM'
String formatTime12(String hhmm) {
  final p = hhmm.split(':');
  final h = int.tryParse(p[0]) ?? 0;
  final m = p.length > 1 ? p[1].padLeft(2, '0') : '00';
  final h12 = h % 12 == 0 ? 12 : h % 12;
  return '$h12:$m ${h < 12 ? 'AM' : 'PM'}';
}
