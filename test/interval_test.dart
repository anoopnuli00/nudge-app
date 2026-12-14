import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nudge_app/data/db.dart';
import 'package:nudge_app/data/models.dart';
import 'package:nudge_app/logic/draft_item.dart';
import 'package:nudge_app/logic/interval.dart';
import 'package:nudge_app/logic/offline_parser.dart';
import 'package:nudge_app/logic/repeat_rules.dart';
import 'package:nudge_app/logic/streaks.dart';
import 'package:nudge_app/notify/reminders.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// Thursday 10 Dec 2026, 13:30.
final now = DateTime(2026, 12, 10, 13, 30);

Item water({int id = 1, String start = '2026-12-01', int every = 120}) => Item(
      id: id,
      type: ItemType.reminder,
      title: 'Drink water',
      date: start,
      repeatRule: 'daily',
      intervalMin: every,
      createdAt: '',
    );

void main() {
  group('interval slots', () {
    test('every 2 hours from wake, stopping before sleep', () {
      expect(intervalSlots('07:00', '23:00', 120), ['07:00', '09:00', '11:00', '13:00', '15:00', '17:00', '19:00', '21:00']);
    });

    test('a day that runs past midnight', () {
      expect(intervalSlots('10:00', '01:00', 180), ['10:00', '13:00', '16:00', '19:00', '22:00']);
      expect(intervalSlots('22:00', '02:00', 60), ['22:00', '23:00', '00:00', '01:00']);
    });

    test('labels and snapping', () {
      expect(intervalLabel(30), 'Every 30 min');
      expect(intervalLabel(60), 'Every hour');
      expect(intervalLabel(90), 'Every 1.5 hours');
      expect(intervalLabel(120), 'Every 2 hours');
      expect(snapInterval(100), 90);
      expect(snapInterval(240), 180);
      expect(snapInterval(45), 30);
      expect(intervalSummary(120, '07:00', '23:00'), 'Every 2 hours · 7:00 AM – 11:00 PM');
    });
  });

  group('stays out of the checklist', () {
    test('never due, so no progress, streak or stats effect', () {
      final w = water();
      expect(isDueOn(w, now), isFalse);
      expect(intervalActiveOn(w, now), isTrue);
      expect(intervalActiveOn(w, DateTime(2026, 11, 30)), isFalse); // before start
      expect(dayResult([w], {}, now).due, 0);
      expect(itemsDueOn([w], now), isEmpty);
    });

    test('not in the 7-day one-off plan', () {
      expect(planReminders([water()], {}, now), isEmpty);
    });
  });

  group('planIntervalReminders', () {
    test('one daily-repeating ping per slot, next one first in time', () {
      final plan = planIntervalReminders([water()], '07:00', '23:00', now);
      expect(plan.length, 8);
      // 07:00 .. 13:00 have passed today, so they start tomorrow.
      expect(plan.first.at, DateTime(2026, 12, 11, 7));
      expect(plan[4].at, DateTime(2026, 12, 10, 15));
      expect(plan.map((r) => r.id).toSet().length, 8);
      expect(plan.first.body, 'Every 2 hours');
      expect(plan.first.payload, '1|interval');
    });

    test('a future start date waits for that day', () {
      final plan = planIntervalReminders([water(start: '2026-12-20')], '07:00', '23:00', now);
      expect(plan.first.at, DateTime(2026, 12, 20, 7));
    });

    test('respects the limit', () {
      final plan = planIntervalReminders(
        [water(id: 1, every: 30), water(id: 2, every: 30)],
        '07:00',
        '23:00',
        now,
        limit: 40,
      );
      expect(plan.length, 40);
    });
  });

  group('creating from speech and AI', () {
    test('offline parser understands every N hours', () {
      final d = parseSpeechOffline('remind me to drink water every 2 hours', now).single;
      expect(d.type, ItemType.reminder);
      expect(d.title, 'Drink water');
      expect(d.intervalMin, 120);
      expect(d.time, isNull);
      expect(d.repeatRule, 'daily');
      expect(parseSpeechOffline('stretch every hour', now).single.intervalMin, 60);
      expect(parseSpeechOffline('stand up every half an hour', now).single.intervalMin, 30);
      expect(parseSpeechOffline('drink water every 45 minutes', now).single.intervalMin, 30);
    });

    test('ordinary phrases are unchanged', () {
      final d = parseSpeechOffline('remind me to call the bank tomorrow at 11', now).single;
      expect(d.intervalMin, isNull);
      expect(d.time, '11:00');
    });

    test('AI JSON with every_min', () {
      final d = DraftItem.fromJson({'type': 'reminder', 'title': 'drink water', 'every_min': 120, 'time': '09:00'}, now)!;
      expect(d.intervalMin, 120);
      expect(d.time, isNull);
      expect(d.details(now), 'Every 2 hours · while awake');
      expect(d.toItem('x').intervalMin, 120);
      expect(DraftItem.fromJson({'title': 'x', 'every_min': 5}, now)!.intervalMin, isNull);
    });
  });

  group('database', () {
    sqfliteFfiInit();

    test('round trip', () async {
      final db = await AppDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfiNoIsolate);
      final id = await db.insertItem(water().copyWith());
      expect((await db.getItem(id))!.intervalMin, 120);
      final cleared = (await db.getItem(id))!.copyWith(clearInterval: true);
      await db.updateItem(cleared);
      expect((await db.getItem(id))!.intervalMin, isNull);
      await db.db.close();
    });

    test('a version 1 database upgrades and keeps its items', () async {
      final f = databaseFactoryFfiNoIsolate;
      final path = '${(await Directory.systemTemp.createTemp('nudge')).path}/v1.db';
      final v1 = await f.openDatabase(path,
          options: OpenDatabaseOptions(
            version: 1,
            onCreate: (db, _) async {
              await db.execute('''CREATE TABLE user(
            id INTEGER PRIMARY KEY, name TEXT NOT NULL, wake_time TEXT, sleep_time TEXT, created_at TEXT)''');
              await db.execute('''CREATE TABLE item(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            type TEXT NOT NULL, title TEXT NOT NULL, notes TEXT, category TEXT,
            date TEXT NOT NULL, time TEXT, repeat_rule TEXT NOT NULL DEFAULT 'never',
            remind_before_min INTEGER, smart_timing INTEGER NOT NULL DEFAULT 0,
            voice_clip_path TEXT, created_at TEXT,
            best_streak INTEGER NOT NULL DEFAULT 0, archived INTEGER NOT NULL DEFAULT 0)''');
              await db.insert('item', {'type': 'task', 'title': 'Old task', 'date': '2026-12-01'});
            },
          ));
      await v1.close();

      final db = await AppDb.open(path: path, factory: f);
      final items = await db.allItems();
      expect(items.single.title, 'Old task');
      expect(items.single.intervalMin, isNull);
      await db.insertItem(water());
      expect((await db.allItems()).last.intervalMin, 120);
      await db.db.close();
    });
  });
}
