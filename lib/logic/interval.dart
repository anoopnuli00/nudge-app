import 'draft_item.dart';

/// "Every N hours" reminders, such as "Drink water". They ping at fixed
/// steps between the user's wake and sleep times, every day.

/// Choices offered on the reminder screen, in minutes.
const intervalChoices = [30, 60, 90, 120, 180];

/// The nearest offered choice, so any spoken or AI value fits the picker.
int snapInterval(int min) =>
    intervalChoices.reduce((a, b) => (a - min).abs() <= (b - min).abs() ? a : b);

/// 30 -> "Every 30 min", 60 -> "Every hour", 90 -> "Every 1.5 hours".
String intervalLabel(int min) {
  if (min < 60) return 'Every $min min';
  if (min == 60) return 'Every hour';
  if (min % 60 == 0) return 'Every ${min ~/ 60} hours';
  final h = (min / 60).toStringAsFixed(1).replaceAll(RegExp(r'\.0$'), '');
  return 'Every $h hours';
}

int _minutes(String hhmm, int fallback) {
  final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(hhmm);
  if (m == null) return fallback;
  final h = int.parse(m.group(1)!);
  final mi = int.parse(m.group(2)!);
  if (h > 23 || mi > 59) return fallback;
  return h * 60 + mi;
}

String _hhmm(int minutes) {
  final m = minutes % (24 * 60);
  return '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
}

/// Times of day ("HH:mm") to ping: from [wake], every [everyMin] minutes,
/// while before [sleep]. A sleep time at or before the wake time means the
/// day runs past midnight (wake 10:00, sleep 01:00).
List<String> intervalSlots(String wake, String sleep, int everyMin) {
  if (everyMin < 15) everyMin = 15;
  final start = _minutes(wake, 7 * 60);
  var end = _minutes(sleep, 23 * 60);
  if (end <= start) end += 24 * 60;
  return [for (var t = start; t < end; t += everyMin) _hhmm(t)];
}

/// "Every 2 hours · 7:00 AM – 11:00 PM"
String intervalSummary(int everyMin, String wake, String sleep) =>
    '${intervalLabel(everyMin)} · ${formatTime12(wake)} – ${formatTime12(sleep)}';
