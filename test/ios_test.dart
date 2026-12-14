// iPhone-specific rules: the 64-notification limit, the iOS microphone level
// scale, no clip during speech, and no "exact timing" setting.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nudge_app/audio/clip_recorder.dart';
import 'package:nudge_app/data/models.dart';
import 'package:nudge_app/notify/reminders.dart';

Item _habit(int id, String time, {int before = 15}) => Item(
      id: id,
      type: ItemType.habit,
      title: 'Habit $id',
      date: '2026-12-01',
      time: time,
      repeatRule: 'daily',
      remindBeforeMin: before,
      createdAt: '2026-12-01',
    );

void main() {
  final now = DateTime(2026, 12, 10, 12, 0);

  tearDown(() => debugDefaultTargetPlatformOverride = null);

  group('planReminders', () {
    test('7 days ahead, soonest first, skips past and done', () {
      final items = [_habit(1, '20:00'), _habit(2, '09:00')];
      final idx = <int, Set<String>>{
        1: {'2026-12-11'},
      };
      final plan = planReminders(items, idx, now);
      // Habit 2 today at 8:45 is already past, so days 1-6 only (6).
      // Habit 1: 7 days minus the done one (6).
      expect(plan.length, 12);
      expect(plan.first.title, 'Habit 1');
      expect(plan.first.at, DateTime(2026, 12, 10, 19, 45));
      for (var i = 1; i < plan.length; i++) {
        expect(plan[i].at.isBefore(plan[i - 1].at), isFalse);
      }
      expect(plan.any((r) => r.payload == '1|2026-12-11'), isFalse);
      expect(plan.map((r) => r.id).toSet().length, plan.length, reason: 'ids are unique');
    });

    test('a limit keeps the soonest reminders, not the first items', () {
      // 20 daily habits x 7 days = 140 reminders, more than iOS keeps.
      final items = [for (var i = 1; i <= 20; i++) _habit(i, '${(23 - i).toString().padLeft(2, '0')}:00')];
      final all = planReminders(items, {}, now);
      final capped = planReminders(items, {}, now, limit: kIosMaxScheduled);
      expect(all.length, greaterThan(64));
      expect(capped.length, kIosMaxScheduled);
      expect(capped.last.at.isAfter(all[kIosMaxScheduled].at), isFalse);
      // Every reminder in the next day is kept.
      final tomorrowEnd = DateTime(2026, 12, 12);
      expect(capped.where((r) => r.at.isBefore(tomorrowEnd)).length,
          all.where((r) => r.at.isBefore(tomorrowEnd)).length);
    });

    test('items without a time or reminder are skipped', () {
      const noTime = Item(id: 5, type: ItemType.task, title: 'x', date: '2026-12-11', remindBeforeMin: 15, createdAt: '');
      const noRemind = Item(id: 6, type: ItemType.task, title: 'y', date: '2026-12-11', time: '10:00', createdAt: '');
      expect(planReminders([noTime, noRemind], {}, now), isEmpty);
    });
  });

  test('phone limits', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(maxScheduledReminders, kIosMaxScheduled);
    expect(maxScheduledReminders, lessThan(64));
    expect(hasExactTimingSetting, isFalse);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(maxScheduledReminders, kAndroidMaxScheduled);
    expect(hasExactTimingSetting, isTrue);
  });

  test('iOS sound level: dBFS scale maps to 0..1', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(normaliseSoundLevel(-80), 0);
    expect(normaliseSoundLevel(-50), 0);
    expect(normaliseSoundLevel(-31), closeTo(0.5, 1e-9));
    expect(normaliseSoundLevel(-12), 1);
    expect(normaliseSoundLevel(0), 1);
    expect(normaliseSoundLevel(double.negativeInfinity), 0);
  });

  test('no clip during speech: the recorder can starve Android speech of the mic', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(recordClipDuringSpeech, isFalse);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(recordClipDuringSpeech, isFalse);
    debugDefaultTargetPlatformOverride = null;
  });
}
