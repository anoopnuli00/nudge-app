// Renders every screen with sample data at phone sizes, with real fonts.
// Fails on layout overflow. Run with --update-goldens to write PNGs to
// test/goldens/ for a visual check against docs/screens/.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart' hide testWidgets;
import 'platform_variant.dart';
import 'package:nudge_app/data/db.dart';
import 'package:nudge_app/data/models.dart';
import 'package:nudge_app/screens/habits_screen.dart';
import 'package:nudge_app/screens/new_task_screen.dart';
import 'package:nudge_app/screens/nudge_chat_screen.dart';
import 'package:nudge_app/screens/settings_screen.dart';
import 'package:nudge_app/screens/shell.dart';
import 'package:nudge_app/screens/stats_screen.dart';
import 'package:nudge_app/screens/today_screen.dart';
import 'package:nudge_app/screens/welcome_screen.dart';
import 'package:nudge_app/state/app_state.dart';
import 'package:nudge_app/theme/app_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final clock = DateTime(2026, 12, 10, 21, 5); // Thursday evening, like the designs
final today = DateTime(2026, 12, 10);

Future<void> _loadFonts() async {
  final poppins = FontLoader('Poppins');
  for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
    poppins.addFont(rootBundle.load('assets/fonts/Poppins-$w.ttf'));
  }
  await poppins.load();
  final lucide = FontLoader('packages/lucide_icons_flutter/Lucide')
    ..addFont(rootBundle.load('packages/lucide_icons_flutter/assets/lucide.ttf'));
  await lucide.load();
}

Future<void> _seed(AppDb db) async {
  await db.saveUser(const UserProfile(name: 'Anoop', createdAt: '2026-11-01'));
  Future<int> add(Item i) => db.insertItem(i);
  const c = '2026-11-01';
  final walk = await add(const Item(type: ItemType.habit, title: 'Morning walk, 30 min', date: '2026-11-01', time: '06:30', repeatRule: 'daily', remindBeforeMin: 15, createdAt: c, bestStreak: 34));
  final water = await add(const Item(type: ItemType.habit, title: 'Drink 3 litres of water', date: '2026-11-20', repeatRule: 'daily', createdAt: c, bestStreak: 18));
  final read = await add(const Item(type: ItemType.habit, title: 'Read 20 pages', date: '2026-11-01', time: '22:30', repeatRule: 'daily', remindBeforeMin: 30, createdAt: c, bestStreak: 15));
  final phone = await add(const Item(type: ItemType.habit, title: 'No phone after 11 PM', date: '2026-11-25', time: '23:00', repeatRule: 'daily', createdAt: c, bestStreak: 20));
  await add(const Item(type: ItemType.habit, title: 'Go to the gym', date: '2026-11-01', time: '07:00', repeatRule: 'custom:1,3,5', createdAt: c));
  final stock = await add(const Item(type: ItemType.task, title: 'Review stock watchlist', category: 'Work', date: '2026-12-10', time: '08:45', voiceClipPath: '/tmp/x.m4a', createdAt: c));
  final standup = await add(const Item(type: ItemType.task, title: 'Team stand-up call', category: 'Work', date: '2026-12-10', time: '10:00', createdAt: c));
  await add(const Item(type: ItemType.reminder, title: 'Pay electricity bill', category: 'Bills', date: '2026-12-10', time: '21:30', remindBeforeMin: 15, createdAt: c));
  await add(const Item(type: ItemType.reminder, title: 'Call the bank', date: '2026-12-11', time: '11:00', remindBeforeMin: 15, createdAt: c));

  // History: walk every day since Nov 19 (21-day streak), water since Nov 28,
  // reading done most days but missed Fri 4 and Sat 5, phone with gaps.
  for (var d = DateTime(2026, 11, 1); !d.isAfter(today); d = addDays(d, 1)) {
    final k = dateKey(d);
    if (d.isAfter(DateTime(2026, 11, 18))) await db.setDone(walk, k, true);
    if (d.isAfter(DateTime(2026, 11, 27))) await db.setDone(water, k, true);
    if (!d.isAtSameMomentAs(today) && d.day % 7 != 4 && d.day % 7 != 5) await db.setDone(read, k, true);
    if (d.isAfter(DateTime(2026, 12, 1)) && !d.isAtSameMomentAs(today)) await db.setDone(phone, k, true);
  }
  await db.setDone(stock, '2026-12-10', true);
  await db.setDone(standup, '2026-12-10', true);

  await db.replaceAutoFacts(['Most active 7–10 AM', 'Skips tasks after 10 PM', 'Walks every morning']);
  await db.addFact(const ProfileFact(text: 'Bills due 5th & 20th', source: FactSource.user, createdAt: c));
  await db.addChat(const ChatMessage(role: 'user', text: 'I keep missing my reading habit. What should I do?', createdAt: c));
  await db.addChat(ChatMessage(
    role: 'nudge',
    text: 'You missed reading on 3 of the last 7 days. Each time it was set after 10 PM, when you are usually tired.\n\nTry **8:30 PM**, right after dinner, and start with 10 pages instead of 20.',
    actionsJson: jsonEncode([
      {'type': 'update_task', 'label': 'Move to 8:30 PM', 'id': read, 'changes': {'time': '20:30'}, 'state': 'pending'},
    ]),
    createdAt: c,
  ));
  await db.addChat(const ChatMessage(role: 'user', text: 'Also plan my Saturday. Keep it light.', createdAt: c));
  await db.addChat(ChatMessage(
    role: 'nudge',
    text: 'Here is a light Saturday, 12 Dec. Only 4 things:',
    actionsJson: jsonEncode([
      for (final (t, title) in [('07:00', 'Morning walk'), ('10:30', 'Weekly groceries'), ('17:00', 'Call family'), ('20:30', 'Read 10 pages')])
        {'type': 'create_task', 'label': 'Add', 'item': {'title': title, 'date': '2026-12-12', 'time': t}, 'state': 'pending'},
    ]),
    createdAt: c,
  ));
}

late AppState state;

Widget _app(Widget home) => ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(debugShowCheckedModeBanner: false, theme: buildTheme(), home: home),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  setUpAll(() async {
    await _loadFonts();
    SharedPreferences.setMockInitialValues({});
    final db = await AppDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfiNoIsolate);
    await _seed(db);
    state = await AppState.forTest(db, await SharedPreferences.getInstance(), clock: clock);
    state.tip = 'You often skip reading on Thursdays. Move it to 8:30 PM, before you get tired?';
  });

  final sizes = {
    'phone': const Size(390, 844),
    'small': const Size(360, 640),
    // iPhone mode also renders real iPhone shapes: notch + home indicator,
    // and the small home-button iPhone SE.
    if (kTestPlatform == TargetPlatform.iOS) ...{'iphone': const Size(393, 852), 'iphone se': const Size(375, 667)},
  };
  final insets = {393.0: (59.0, 34.0), 375.0: (20.0, 0.0)};

  Future<void> shot(WidgetTester t, String name, Widget home, Size size, {Future<void> Function()? before}) async {
    t.view.physicalSize = size * 3;
    t.view.devicePixelRatio = 3;
    final inset = insets[size.width];
    if (inset != null) {
      final pad = FakeViewPadding(top: inset.$1 * 3, bottom: inset.$2 * 3);
      t.view.padding = pad;
      t.view.viewPadding = pad;
    }
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(home));
    if (before != null) await before();
    // Let entrances, count-ups and bar growth finish before capturing.
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/${name}_${size.width.toInt()}$goldenSuffix.png'));
  }

  for (final e in sizes.entries) {
    final size = e.value;
    testWidgets('today ${e.key}', (t) async => shot(t, 'today', const Shell(), size));
    testWidgets('stats ${e.key}', (t) async => shot(t, 'stats', const Scaffold(body: StatsScreen()), size));
    testWidgets('habits ${e.key}', (t) async => shot(t, 'habits', const Scaffold(body: HabitsScreen()), size));
    testWidgets('nudge ${e.key}', (t) async => shot(t, 'nudge', const NudgeChatScreen(), size));
    testWidgets('settings ${e.key}', (t) async => shot(t, 'settings', const SettingsScreen(), size));
    testWidgets('new task ${e.key}', (t) async => shot(t, 'new_task', const NewTaskScreen(initialType: ItemType.habit), size));
    testWidgets('edit habit ${e.key}', (t) async => shot(t, 'edit_habit', NewTaskScreen(item: state.habits[2]), size));
    testWidgets('welcome ${e.key}', (t) async => shot(t, 'welcome', const WelcomeScreen(), size));
  }

  // Keep TodayScreen import used for the shell's first tab.
  test('today screen type', () => expect(const TodayScreen(), isA<StatefulWidget>()));
}
