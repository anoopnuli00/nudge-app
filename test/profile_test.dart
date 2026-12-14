import 'package:flutter_test/flutter_test.dart';
import 'package:nudge_app/data/models.dart';
import 'package:nudge_app/logic/profile_learner.dart';
import 'package:nudge_app/logic/streaks.dart';

void main() {
  final now = DateTime(2026, 12, 10, 9);
  final read = const Item(
      id: 1, type: ItemType.habit, title: 'Read 20 pages', date: '2026-11-01', time: '22:30', repeatRule: 'daily', createdAt: '');
  final walk = const Item(
      id: 2, type: ItemType.habit, title: 'Morning walk', date: '2026-11-01', time: '07:00', repeatRule: 'daily', createdAt: '');

  // Walk done every morning at ~8 AM; reading done only on some days.
  final checkIns = <CheckIn>[];
  for (var i = 1; i <= 30; i++) {
    final d = addDays(DateTime(2026, 12, 10), -i);
    checkIns.add(CheckIn(itemId: 2, date: dateKey(d), done: true, doneAt: DateTime(d.year, d.month, d.day, 8, 10).toIso8601String()));
    if (i % 3 == 0) {
      checkIns.add(CheckIn(itemId: 1, date: dateKey(d), done: true, doneAt: DateTime(d.year, d.month, d.day, 22, 50).toIso8601String()));
    }
  }

  test('learns active hours, late skipping, missed habit, good habit', () {
    final facts = learnFacts([read, walk], checkIns, now);
    expect(facts, contains('Most active 7–10 AM'));
    expect(facts, contains('Skips tasks after 10 PM'));
    expect(facts.any((f) => f.startsWith('Often misses read 20 pages')), isTrue);
    expect(facts, contains('Keeps up morning walk'));
  });

  test('local tip suggests moving a late, missed habit', () {
    final tip = localTip([read, walk], buildDoneIndex(checkIns), now, 'Asha');
    expect(tip, contains('read 20 pages'));
    expect(tip, contains('8:30 PM'));
  });

  test('no data gives a friendly prompt', () {
    expect(learnFacts([], [], now), isEmpty);
    expect(localTip([], {}, now, 'Asha'), contains('Asha'));
  });
}
