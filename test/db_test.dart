import 'package:flutter_test/flutter_test.dart';
import 'package:nudge_app/data/db.dart';
import 'package:nudge_app/data/models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  late AppDb db;
  setUp(() async {
    db = await AppDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfiNoIsolate);
  });
  tearDown(() => db.db.close());

  test('user round trip', () async {
    expect(await db.getUser(), isNull);
    await db.saveUser(const UserProfile(name: 'Asha', createdAt: 'x'));
    expect((await db.getUser())!.name, 'Asha');
  });

  test('items, check-ins and cascade delete', () async {
    final id = await db.insertItem(const Item(
        type: ItemType.habit, title: 'Read', date: '2026-12-01', time: '20:30', repeatRule: 'daily', createdAt: 'x'));
    await db.setDone(id, '2026-12-09', true);
    await db.setDone(id, '2026-12-09', true); // idempotent
    await db.setDone(id, '2026-12-10', true);
    expect((await db.allCheckIns()).length, 2);
    await db.setDone(id, '2026-12-10', false);
    expect((await db.allCheckIns()).single.date, '2026-12-09');

    final item = (await db.allItems()).single;
    expect(item.repeatRule, 'daily');
    expect(item.time, '20:30');
    await db.updateItem(item.copyWith(bestStreak: 9, clearTime: true));
    final again = (await db.getItem(id))!;
    expect(again.bestStreak, 9);
    expect(again.time, isNull);

    await db.deleteItem(id);
    expect(await db.allItems(), isEmpty);
    expect(await db.allCheckIns(), isEmpty); // ON DELETE CASCADE
  });

  test('auto facts are replaced, user facts kept', () async {
    await db.addFact(const ProfileFact(text: 'Gym Mon Wed Fri', source: FactSource.user, createdAt: 'x'));
    await db.replaceAutoFacts(['Most active 7–10 AM']);
    await db.replaceAutoFacts(['Skips tasks after 10 PM']);
    final facts = (await db.facts()).map((f) => f.text).toList();
    expect(facts, ['Gym Mon Wed Fri', 'Skips tasks after 10 PM']);
  });

  test('chat and kv', () async {
    final id = await db.addChat(const ChatMessage(role: 'nudge', text: 'hi', createdAt: 'x'));
    await db.updateChatActions(id, '[]');
    expect((await db.chat()).single.actionsJson, '[]');
    await db.setKv('a', '1');
    expect(await db.getKv('a'), '1');
    await db.setKv('a', null);
    expect(await db.getKv('a'), isNull);
  });
}
