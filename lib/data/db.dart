import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'models.dart';

/// SQLite storage on the phone. Five tables from the spec plus a small
/// key/value table for app state (last tip, last profile run...).
class AppDb {
  final Database db;
  AppDb._(this.db);

  static Future<AppDb> open({String? path, DatabaseFactory? factory}) async {
    final f = factory ?? databaseFactory;
    final dbPath = path ?? p.join(await f.getDatabasesPath(), 'nudge.db');
    final db = await f.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 2,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onUpgrade: (db, from, to) async {
          // v2: "every N hours" reminders.
          if (from < 2) await db.execute('ALTER TABLE item ADD COLUMN interval_min INTEGER');
        },
        onCreate: (db, v) async {
          final b = db.batch();
          b.execute('''CREATE TABLE user(
            id INTEGER PRIMARY KEY, name TEXT NOT NULL, wake_time TEXT, sleep_time TEXT, created_at TEXT)''');
          b.execute('''CREATE TABLE item(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            type TEXT NOT NULL, title TEXT NOT NULL, notes TEXT, category TEXT,
            date TEXT NOT NULL, time TEXT, repeat_rule TEXT NOT NULL DEFAULT 'never',
            remind_before_min INTEGER, interval_min INTEGER, smart_timing INTEGER NOT NULL DEFAULT 0,
            voice_clip_path TEXT, created_at TEXT,
            best_streak INTEGER NOT NULL DEFAULT 0, archived INTEGER NOT NULL DEFAULT 0)''');
          b.execute('''CREATE TABLE check_in(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            item_id INTEGER NOT NULL REFERENCES item(id) ON DELETE CASCADE,
            date TEXT NOT NULL, done INTEGER NOT NULL, done_at TEXT,
            UNIQUE(item_id, date))''');
          b.execute('CREATE INDEX check_in_date ON check_in(date)');
          b.execute('''CREATE TABLE profile_fact(
            id INTEGER PRIMARY KEY AUTOINCREMENT, text TEXT NOT NULL, source TEXT NOT NULL,
            active INTEGER NOT NULL DEFAULT 1, created_at TEXT)''');
          b.execute('''CREATE TABLE chat_message(
            id INTEGER PRIMARY KEY AUTOINCREMENT, role TEXT NOT NULL, text TEXT NOT NULL,
            actions_json TEXT, created_at TEXT)''');
          b.execute('CREATE TABLE kv(key TEXT PRIMARY KEY, value TEXT)');
          await b.commit(noResult: true);
        },
      ),
    );
    return AppDb._(db);
  }

  static String nowIso() => DateTime.now().toIso8601String();

  // ---- user ----
  Future<UserProfile?> getUser() async {
    final r = await db.query('user', where: 'id = 1');
    return r.isEmpty ? null : UserProfile.fromMap(r.first);
  }

  Future<void> saveUser(UserProfile u) =>
      db.insert('user', u.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);

  // ---- items ----
  Future<List<Item>> allItems() async =>
      (await db.query('item', where: 'archived = 0', orderBy: 'id')).map(Item.fromMap).toList();

  Future<Item?> getItem(int id) async {
    final r = await db.query('item', where: 'id = ?', whereArgs: [id]);
    return r.isEmpty ? null : Item.fromMap(r.first);
  }

  Future<int> insertItem(Item i) => db.insert('item', i.toMap()..remove('id'));

  Future<void> updateItem(Item i) => db.update('item', i.toMap(), where: 'id = ?', whereArgs: [i.id]);

  Future<void> deleteItem(int id) => db.delete('item', where: 'id = ?', whereArgs: [id]);

  // ---- check-ins ----
  Future<List<CheckIn>> allCheckIns() async => (await db.query('check_in')).map(CheckIn.fromMap).toList();

  Future<void> setDone(int itemId, String date, bool done) async {
    if (done) {
      await db.insert(
        'check_in',
        CheckIn(itemId: itemId, date: date, done: true, doneAt: nowIso()).toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } else {
      await db.delete('check_in', where: 'item_id = ? AND date = ?', whereArgs: [itemId, date]);
    }
  }

  // ---- profile facts ----
  Future<List<ProfileFact>> facts() async =>
      (await db.query('profile_fact', where: 'active = 1', orderBy: 'id')).map(ProfileFact.fromMap).toList();

  Future<int> addFact(ProfileFact f) => db.insert('profile_fact', f.toMap()..remove('id'));

  Future<void> updateFact(ProfileFact f) =>
      db.update('profile_fact', f.toMap(), where: 'id = ?', whereArgs: [f.id]);

  Future<void> deleteFact(int id) => db.delete('profile_fact', where: 'id = ?', whereArgs: [id]);

  /// Replaces all auto-learned facts with [texts].
  Future<void> replaceAutoFacts(List<String> texts) async {
    await db.transaction((tx) async {
      await tx.delete('profile_fact', where: "source = 'auto'");
      for (final t in texts) {
        await tx.insert('profile_fact',
            ProfileFact(text: t, source: FactSource.auto, createdAt: nowIso()).toMap()..remove('id'));
      }
    });
  }

  // ---- chat ----
  Future<List<ChatMessage>> chat({int limit = 200}) async {
    final r = await db.query('chat_message', orderBy: 'id DESC', limit: limit);
    return r.map(ChatMessage.fromMap).toList().reversed.toList();
  }

  Future<int> addChat(ChatMessage m) => db.insert('chat_message', m.toMap()..remove('id'));

  Future<void> updateChatActions(int id, String actionsJson) =>
      db.update('chat_message', {'actions_json': actionsJson}, where: 'id = ?', whereArgs: [id]);

  Future<void> clearChat() => db.delete('chat_message');

  // ---- key/value ----
  Future<String?> getKv(String key) async {
    final r = await db.query('kv', where: 'key = ?', whereArgs: [key]);
    return r.isEmpty ? null : r.first['value'] as String?;
  }

  Future<void> setKv(String key, String? value) async {
    if (value == null) {
      await db.delete('kv', where: 'key = ?', whereArgs: [key]);
    } else {
      await db.insert('kv', {'key': key, 'value': value}, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }
}
