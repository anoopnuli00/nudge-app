import 'package:flutter_test/flutter_test.dart';
import 'package:nudge_app/data/models.dart';
import 'package:nudge_app/logic/offline_parser.dart';
import 'package:nudge_app/logic/repeat_rules.dart';
import 'package:nudge_app/logic/stats.dart';
import 'package:nudge_app/logic/streaks.dart';

// Thursday 10 Dec 2026, like the designs.
final today = DateTime(2026, 12, 10);

Item habit(int id, {String start = '2026-11-01', String repeat = 'daily', int best = 0}) => Item(
      id: id,
      type: ItemType.habit,
      title: 'Habit $id',
      date: start,
      repeatRule: repeat,
      createdAt: '',
      bestStreak: best,
    );

Set<String> days(List<int> decDays) => decDays.map((d) => dateKey(DateTime(2026, 12, d))).toSet();

void main() {
  group('repeat rules', () {
    test('parse and print', () {
      expect(RepeatRule.parse('custom:5,1,3').toString(), 'custom:1,3,5');
      expect(RepeatRule.parse('custom:1,2,3,4,5').toString(), 'weekdays');
      expect(RepeatRule.parse('custom:1,2,3,4,5,6,7').toString(), 'daily');
      expect(RepeatRule.parse('garbage').toString(), 'never');
      expect(RepeatRule.parse('custom:1,3,5').label, 'Mon, Wed, Fri');
    });

    test('due days', () {
      final once = Item(type: ItemType.task, title: 't', date: '2026-12-10', createdAt: '');
      expect(isDueOn(once, today), isTrue);
      expect(isDueOn(once, DateTime(2026, 12, 11)), isFalse);
      final wk = habit(1, start: '2026-12-01', repeat: 'weekdays');
      expect(isDueOn(wk, DateTime(2026, 12, 12)), isFalse); // Saturday
      expect(isDueOn(wk, DateTime(2026, 12, 11)), isTrue); // Friday
      expect(isDueOn(wk, DateTime(2026, 11, 30)), isFalse); // before start
    });
  });

  group('habit streaks', () {
    test('today not done still counts up to yesterday', () {
      final h = habit(1);
      expect(currentStreak(h, days([7, 8, 9]), today), 3);
    });

    test('today done adds one', () {
      expect(currentStreak(habit(1), days([7, 8, 9, 10]), today), 4);
    });

    test('a missed due day breaks it', () {
      expect(currentStreak(habit(1), days([5, 6, 8, 9]), today), 2);
      expect(currentStreak(habit(1), days([5, 6, 7, 8]), today), 0); // missed yesterday
    });

    test('days the habit is not due do not break the streak', () {
      // Mon/Wed/Fri habit. Dec 2026: Mon 7, Wed 9, Fri 4, Wed 2, Mon 30 Nov.
      final h = habit(1, repeat: 'custom:1,3,5');
      expect(currentStreak(h, days([2, 4, 7, 9]), today), 4);
      // Thursday today is not due, so streak still holds.
      expect(currentStreak(h, days([7, 9]), today), 2);
    });

    test('best streak is the longest run and never shrinks', () {
      final h = habit(1, start: '2026-12-01');
      // run of 4 (1-4), break on 5, run of 3 (7-9)
      final done = days([1, 2, 3, 4, 6, 7, 8, 9]);
      expect(longestStreak(h, done, today), 4);
      expect(currentStreak(h, done, today), 4); // 6,7,8,9
      expect(bestStreak(habit(1, start: '2026-12-01', best: 34), done, today), 34);
    });

    test('last seven days marks', () {
      final h = habit(1);
      final marks = lastSevenDays(h, days([4, 5, 7, 8, 9]), today);
      expect(marks, [
        DayMark.done, DayMark.done, DayMark.missed, DayMark.done, DayMark.done, DayMark.done, DayMark.pending,
      ]);
    });
  });

  group('overall streak and stats', () {
    final a = habit(1, start: '2026-12-07');
    final b = habit(2, start: '2026-12-07');
    final c = habit(3, start: '2026-12-07');
    final d = habit(4, start: '2026-12-07');
    final e = habit(5, start: '2026-12-07');
    final items = [a, b, c, d, e];

    test('80% rule', () {
      // Mon 7: 5/5, Tue 8: 4/5, Wed 9: 4/5, Thu 10 (today): 1/5.
      final idx = <int, Set<String>>{
        1: days([7, 8, 9, 10]),
        2: days([7, 8, 9]),
        3: days([7, 8, 9]),
        4: days([7, 8, 9]),
        5: days([7]),
      };
      expect(overallStreak(items, idx, today), 3);
      // Tuesday drops to 3/5 = 60% -> breaks.
      idx[4] = days([7, 9]);
      expect(overallStreak(items, idx, today), 1);
    });

    test('done % ignores future days and change line', () {
      final idx = <int, Set<String>>{1: days([7, 8]), 2: days([7])};
      final s = periodStats(items, idx, DateTime(2026, 12, 7), DateTime(2026, 12, 13), today);
      expect(s.due, 20); // 4 days x 5 habits, Fri-Sun are future
      expect(s.done, 3);
      expect(s.percent, 15);
      expect(percentChange(const PeriodStats(10, 8), const PeriodStats(10, 7)), 10);
      expect(percentChange(const PeriodStats(0, 0), const PeriodStats(10, 7)), isNull);
    });

    test('week bars mark today and future', () {
      final bars = weekBars(items, {1: days([7])}, DateTime(2026, 12, 7), today);
      expect(bars[0].percent, 20);
      expect(bars[3].current, isTrue);
      expect(bars[4].future, isTrue);
    });

    test('habit map shades', () {
      final idx = <int, Set<String>>{
        1: days([7, 8, 9]),
        2: days([8, 9]),
        3: days([9]),
        4: days([9]),
      };
      expect(habitShade(items, idx, DateTime(2026, 12, 6), today), -1); // nothing due
      expect(habitShade(items, idx, DateTime(2026, 12, 10), today), 0); // none done
      expect(habitShade(items, idx, DateTime(2026, 12, 7), today), 1); // 20%
      expect(habitShade(items, idx, DateTime(2026, 12, 8), today), 2); // 40%
      expect(habitShade(items, idx, DateTime(2026, 12, 9), today), 3); // 80%
      expect(habitShade(items, idx, DateTime(2026, 12, 11), today), -1); // future
    });
  });

  group('offline parser', () {
    final now = DateTime(2026, 12, 10, 21, 0);

    test('the spec voice example makes 3 items', () {
      final items = parseSpeechOffline(
          'Remind me to call the bank tomorrow at 11. Add milk and eggs to my shopping list. '
          'And I want to start going to the gym three days a week',
          now);
      expect(items.length, 3);
      expect(items[0].type, ItemType.reminder);
      expect(items[0].title, 'Call the bank');
      expect(dateKey(items[0].date), '2026-12-11');
      expect(items[0].time, '11:00');
      expect(items[0].remindBeforeMin, 15);

      expect(items[1].type, ItemType.task);
      expect(items[1].title, 'Buy milk and eggs');
      expect(items[1].category, 'Shopping');

      expect(items[2].type, ItemType.habit);
      expect(items[2].title, 'Go to the gym');
      expect(items[2].repeatRule, 'custom:1,3,5');
    });

    test('times and days', () {
      final a = parseSpeechOffline('pay electricity bill on friday at 6:30 pm', now).single;
      expect(a.title, 'Pay electricity bill');
      expect(dateKey(a.date), '2026-12-11');
      expect(a.time, '18:30');
      expect(a.category, 'Bills');

      final b = parseSpeechOffline('call mom at 5', now).single;
      expect(b.time, '17:00');
      expect(b.title, 'Call mom');

      final c = parseSpeechOffline('read 20 pages every day at 8:30 in the evening', now).single;
      expect(c.type, ItemType.habit);
      expect(c.repeatRule, 'daily');
      expect(c.time, '20:30');
      expect(c.title, 'Read 20 pages');

      final d = parseSpeechOffline('meditate every monday and wednesday morning', now).single;
      expect(d.repeatRule, 'custom:1,3');
      expect(d.time, '09:00');
      expect(d.title, 'Meditate');

      final e = parseSpeechOffline('team standup on thursday at 10 am, remind me 30 minutes before', now);
      expect(e.first.time, '10:00');
      expect(dateKey(e.first.date), '2026-12-17'); // today is Thursday -> next week
    });

    test('nothing understood becomes one plain task', () {
      final x = parseSpeechOffline('hmm', now);
      expect(x.single.title, 'Hmm');
    });
  });
}
