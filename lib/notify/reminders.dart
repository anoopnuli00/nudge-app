import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../data/db.dart';
import '../data/models.dart';
import '../logic/draft_item.dart';
import '../logic/interval.dart';
import '../logic/repeat_rules.dart';
import '../logic/streaks.dart';

const _channelId = 'reminders';
const _channelName = 'Reminders';
const actionDone = 'done';
const actionSnooze = 'snooze';
const _snoozeBase = 1900000000;

/// Ids for "every N hours" reminders: base + item * 64 + slot. Below the
/// snooze ids, far above the 7-day plan's ids.
const _intervalBase = 1800000000;
const _intervalPayload = 'interval';

/// Slots always left for one-off and daily reminders, however many
/// "every N hours" pings there are.
const kMinPlannedSlots = 20;
const _iosCategory = 'reminder';

/// iOS keeps only the 64 most recently scheduled notifications and drops the
/// rest without a word, so the soonest 60 are scheduled (room for snoozes).
const kIosMaxScheduled = 60;

/// Android allows 500 alarms per app; stay well under it.
const kAndroidMaxScheduled = 400;

/// Payload format: "itemId|yyyy-MM-dd".
String _payload(int itemId, String date) => '$itemId|$date';
(int, String)? parsePayload(String? p) {
  if (p == null) return null;
  final parts = p.split('|');
  if (parts.length != 2) return null;
  final id = int.tryParse(parts[0]);
  return id == null ? null : (id, parts[1]);
}

NotificationDetails _details() => const NotificationDetails(
  android: AndroidNotificationDetails(
    _channelId,
    _channelName,
    channelDescription: 'Reminders before your tasks and habits',
    icon: 'ic_stat_nudge',
    importance: Importance.high,
    priority: Priority.high,
    color: Color(0xFF6C6CF0),
    actions: [AndroidNotificationAction(actionDone, 'Done'), AndroidNotificationAction(actionSnooze, 'Snooze 15 min')],
  ),
  iOS: DarwinNotificationDetails(
    categoryIdentifier: _iosCategory,
    presentAlert: true,
    presentBanner: true,
    presentList: true,
    presentSound: true,
  ),
);

/// "Every N hours" pings have nothing to tick or snooze, so no buttons.
NotificationDetails _intervalDetails() => const NotificationDetails(
  android: AndroidNotificationDetails(
    _channelId,
    _channelName,
    channelDescription: 'Reminders before your tasks and habits',
    icon: 'ic_stat_nudge',
    importance: Importance.high,
    priority: Priority.high,
    color: Color(0xFF6C6CF0),
  ),
  iOS: DarwinNotificationDetails(presentAlert: true, presentBanner: true, presentList: true, presentSound: true),
);

/// The Done / Snooze buttons on iOS. They run in the background without
/// opening the app, like on Android.
final _iosSettings = DarwinInitializationSettings(
  // Asked for on the Welcome screen / in Settings, not at first launch.
  requestAlertPermission: false,
  requestBadgePermission: false,
  requestSoundPermission: false,
  notificationCategories: [
    DarwinNotificationCategory(
      _iosCategory,
      actions: [
        DarwinNotificationAction.plain(actionDone, 'Done'),
        DarwinNotificationAction.plain(actionSnooze, 'Snooze 15 min'),
      ],
    ),
  ],
);

/// One reminder to schedule.
class PlannedReminder {
  final int id;
  final DateTime at;
  final String title;
  final String body;
  final String payload;
  const PlannedReminder(this.id, this.at, this.title, this.body, this.payload);
}

/// Reminders for the next 7 days, soonest first, at most [limit].
List<PlannedReminder> planReminders(List<Item> items, DoneIndex idx, DateTime now, {int? limit}) {
  final out = <PlannedReminder>[];
  final today = dayOnly(now);
  for (final it in items) {
    if (it.id == null || it.time == null || it.remindBeforeMin == null) continue;
    final parts = it.time!.split(':');
    final h = int.tryParse(parts[0]) ?? 9;
    final m = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
    final rule = RepeatRule.parse(it.repeatRule);
    for (var i = 0; i < 7; i++) {
      final d = addDays(today, i);
      if (!isDueOn(it, d) || isDone(idx, it, d)) continue;
      final at = DateTime(d.year, d.month, d.day, h, m).subtract(Duration(minutes: it.remindBeforeMin!));
      if (!at.isAfter(now)) continue;
      final when = it.remindBeforeMin == 0 ? 'Now' : 'In ${_beforeLabel(it.remindBeforeMin!)}';
      out.add(
        PlannedReminder(
          (it.id! * 8 + i) % _snoozeBase,
          at,
          it.title,
          '$when · ${formatTime12(it.time!)}${rule.repeats ? ' · ${rule.label}' : ''}',
          _payload(it.id!, dateKey(d)),
        ),
      );
    }
  }
  out.sort((a, b) => a.at.compareTo(b.at));
  return limit != null && out.length > limit ? out.sublist(0, limit) : out;
}

/// "Every N hours" reminders: one daily-repeating notification per time slot,
/// [at] being its first time. They need no top-up, so they keep going even
/// if the app is not opened for days. At most [limit] in all.
List<PlannedReminder> planIntervalReminders(List<Item> items, String wake, String sleep, DateTime now, {int? limit}) {
  final out = <PlannedReminder>[];
  final today = dayOnly(now);
  for (final it in items) {
    if (it.id == null || !it.isInterval || it.archived) continue;
    final start = parseDateKey(it.date);
    final from = start.isAfter(today) ? start : today;
    final slots = intervalSlots(wake, sleep, it.intervalMin!);
    for (var j = 0; j < slots.length && j < 64; j++) {
      final p = slots[j].split(':');
      var at = DateTime(from.year, from.month, from.day, int.parse(p[0]), int.parse(p[1]));
      if (!at.isAfter(now)) at = DateTime(at.year, at.month, at.day + 1, at.hour, at.minute);
      out.add(
        PlannedReminder(
          _intervalBase + (it.id! % 1000000) * 64 + j,
          at,
          it.title,
          it.notes.isNotEmpty ? it.notes : intervalLabel(it.intervalMin!),
          _payload(it.id!, _intervalPayload),
        ),
      );
      if (limit != null && out.length >= limit) return out;
    }
  }
  return out;
}

/// The phone's limit on scheduled reminders.
int get maxScheduledReminders => defaultTargetPlatform == TargetPlatform.iOS ? kIosMaxScheduled : kAndroidMaxScheduled;

/// Only Android has a separate "exact alarms" permission; iOS is always exact.
bool get hasExactTimingSetting => defaultTargetPlatform == TargetPlatform.android;

/// Handles the Done / Snooze buttons while the app is closed. Runs in a
/// background isolate, so it opens its own database connection.
@pragma('vm:entry-point')
void notificationBackgroundHandler(NotificationResponse r) async {
  WidgetsFlutterBinding.ensureInitialized();
  await _handleAction(r, inForeground: false);
}

Future<void> _handleAction(NotificationResponse r, {required bool inForeground}) async {
  final p = parsePayload(r.payload);
  if (p == null) return;
  final (itemId, date) = p;
  if (date == _intervalPayload) return; // nothing to tick or snooze
  if (r.actionId == actionDone) {
    final db = await AppDb.open();
    await db.setDone(itemId, date, true);
    if (!inForeground) await db.db.close();
    Reminders.instance._changes.add(itemId);
  } else if (r.actionId == actionSnooze) {
    final db = await AppDb.open();
    final item = await db.getItem(itemId);
    if (!inForeground) await db.db.close();
    if (item == null) return;
    await Reminders.instance._ensureTz();
    await Reminders.instance.plugin.zonedSchedule(
      id: _snoozeBase + (itemId % 100000000),
      scheduledDate: tz.TZDateTime.now(tz.local).add(const Duration(minutes: 15)),
      notificationDetails: _details(),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      title: item.title,
      body: 'Snoozed reminder',
      payload: r.payload,
    );
  }
}

class Reminders {
  Reminders._();
  static final instance = Reminders._();

  final plugin = FlutterLocalNotificationsPlugin();
  bool _tzReady = false;
  bool _ready = false;
  bool exactAllowed = false;

  /// Item ids changed from a notification (Done tapped).
  final _changes = StreamController<int>.broadcast();
  Stream<int> get changes => _changes.stream;

  /// Item id to highlight on Today after tapping a notification.
  final highlight = ValueNotifier<int?>(null);

  Future<void> _ensureTz() async {
    if (_tzReady) return;
    tzdata.initializeTimeZones();
    try {
      final info = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(info.identifier));
    } catch (_) {
      // Fall back to UTC offset matching; times stay correct for the device.
    }
    _tzReady = true;
  }

  Future<void> init() async {
    if (_ready) return;
    await _ensureTz();
    await plugin.initialize(
      settings: InitializationSettings(
        android: const AndroidInitializationSettings('ic_stat_nudge'),
        iOS: _iosSettings,
      ),
      onDidReceiveNotificationResponse: (r) async {
        if (r.actionId == actionDone || r.actionId == actionSnooze) {
          await _handleAction(r, inForeground: true);
        } else {
          highlight.value = parsePayload(r.payload)?.$1;
        }
      },
      onDidReceiveBackgroundNotificationResponse: notificationBackgroundHandler,
    );
    final launch = await plugin.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp ?? false) {
      highlight.value = parsePayload(launch!.notificationResponse?.payload)?.$1;
    }
    _ready = true;
  }

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  IOSFlutterLocalNotificationsPlugin? get _ios =>
      plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();

  /// Asks for notification permission (Android 13+ / iOS) and, on Android,
  /// reads the exact alarms setting. Returns whether notifications are
  /// allowed. iOS asks only once; after that it answers from Settings.
  Future<bool> requestPermissions() async {
    final i = _ios;
    if (i != null) {
      exactAllowed = true;
      return await i.requestPermissions(alert: true, badge: true, sound: true) ?? false;
    }
    final a = _android;
    if (a == null) return false;
    final ok = await a.requestNotificationsPermission() ?? await a.areNotificationsEnabled() ?? false;
    exactAllowed = await a.canScheduleExactNotifications() ?? false;
    return ok;
  }

  Future<void> requestExactAlarms() async {
    final a = _android;
    if (a == null) return;
    await a.requestExactAlarmsPermission();
    exactAllowed = await a.canScheduleExactNotifications() ?? false;
  }

  /// Cancels everything and schedules reminders for the next 7 days, plus the
  /// daily-repeating "every N hours" pings between [wake] and [sleep]. Called
  /// when items change and each time the app opens (the "top up").
  Future<void> rescheduleAll(List<Item> items, DoneIndex idx, {String wake = '07:00', String sleep = '23:00'}) async {
    if (!_ready) return;
    try {
      final a = _android;
      if (a != null) exactAllowed = await a.canScheduleExactNotifications() ?? false;
      if (_ios != null) exactAllowed = true;
      final pending = await plugin.pendingNotificationRequests();
      for (final p in pending) {
        if (p.id < _snoozeBase) await plugin.cancel(id: p.id);
      }
      final now = DateTime.now();
      final pings = planIntervalReminders(items, wake, sleep, now, limit: maxScheduledReminders - kMinPlannedSlots);
      for (final r in pings) {
        await plugin.zonedSchedule(
          id: r.id,
          scheduledDate: tz.TZDateTime.from(r.at, tz.local),
          notificationDetails: _intervalDetails(),
          androidScheduleMode: exactAllowed
              ? AndroidScheduleMode.exactAllowWhileIdle
              : AndroidScheduleMode.inexactAllowWhileIdle,
          matchDateTimeComponents: DateTimeComponents.time,
          title: r.title,
          body: r.body,
          payload: r.payload,
        );
      }
      for (final r in planReminders(items, idx, now, limit: maxScheduledReminders - pings.length)) {
        await plugin.zonedSchedule(
          id: r.id,
          scheduledDate: tz.TZDateTime.from(r.at, tz.local),
          notificationDetails: _details(),
          androidScheduleMode: exactAllowed
              ? AndroidScheduleMode.exactAllowWhileIdle
              : AndroidScheduleMode.inexactAllowWhileIdle,
          title: r.title,
          body: r.body,
          payload: r.payload,
        );
      }
    } catch (e) {
      debugPrint('reschedule failed: $e');
    }
  }

  /// Number of reminders still waiting today (for the bell's red dot).
  Future<int> pendingCount() async {
    if (!_ready) return 0;
    try {
      return (await plugin.pendingNotificationRequests()).length;
    } catch (_) {
      return 0;
    }
  }
}

String _beforeLabel(int min) {
  if (min >= 60 && min % 60 == 0) return min == 60 ? '1 hour' : '${min ~/ 60} hours';
  return '$min min';
}
