// End-to-end user flows on the real widgets, a real (in-memory) database and
// a fake AI server. Covers what a person does with the app day to day.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart' hide testWidgets;
import 'platform_variant.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nudge_app/data/db.dart';
import 'package:nudge_app/data/models.dart';
import 'package:nudge_app/screens/habits_screen.dart';
import 'package:nudge_app/screens/nudge_chat_screen.dart';
import 'package:nudge_app/screens/shell.dart';
import 'package:nudge_app/screens/stats_screen.dart';
import 'package:nudge_app/screens/voice_note_screen.dart';
import 'package:nudge_app/screens/welcome_screen.dart';
import 'package:nudge_app/state/app_state.dart';
import 'package:nudge_app/theme/app_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final clock = DateTime(2026, 12, 10, 21, 5); // Thursday evening
const today = '2026-12-10';

late AppDb db;
late AppState state;

bool _dbOpen = false;

Future<AppState> _fresh({bool user = true}) async {
  // In-memory databases are shared while open; close the last test's one.
  if (_dbOpen) await db.db.close();
  _dbOpen = true;
  db = await AppDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfiNoIsolate);
  if (user) await db.saveUser(const UserProfile(name: 'Asha', createdAt: 'x'));
  state = await AppState.forTest(db, await SharedPreferences.getInstance(), clock: clock);
  return state;
}

Future<int> _addItem(Item i) async {
  final id = await db.insertItem(i);
  await state.refresh();
  return id;
}

Widget _app(Widget home) => ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(theme: buildTheme(), home: home),
    );

/// Like pumpAndSettle, but works with the app's never-ending ambient
/// animations (glow, sheen): pumps a fixed amount of time.
Future<void> settle(WidgetTester t, [int ms = 1200]) async {
  for (var i = 0; i < ms ~/ 100; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> phone(WidgetTester t) async {
  t.view.physicalSize = const Size(390, 844) * 3;
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
}

/// Fake OpenAI-compatible server returning [reply] as the message content.
http.Client fakeAi(String Function(Map body) reply, {int status = 200}) => MockClient((req) async {
      final body = jsonDecode(req.body) as Map;
      if (status != 200) return http.Response('{"error":"x"}', status);
      return http.Response(
        jsonEncode({
          'choices': [
            {'message': {'content': reply(body)}}
          ]
        }),
        200,
      );
    });

Future<void> _loadFonts() async {
  final poppins = FontLoader('Poppins');
  for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
    poppins.addFont(rootBundle.load('assets/fonts/Poppins-$w.ttf'));
  }
  await poppins.load();
  await (FontLoader('packages/lucide_icons_flutter/Lucide')
        ..addFont(rootBundle.load('packages/lucide_icons_flutter/assets/lucide.ttf')))
      .load();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  setUpAll(_loadFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('welcome: name is saved and the button enables only with text', (t) async {
    await t.runAsync(() => _fresh(user: false));
    await phone(t);
    await t.pumpWidget(_app(const WelcomeScreen()));
    await settle(t);
    expect(state.onboarded, isFalse);
    await t.enterText(find.byType(TextField), 'Asha');
    await settle(t, 400);
    expect(find.text('Nice to meet you, Asha!'), findsOneWidget);
    await t.tap(find.text("Let's start"));
    await settle(t);
    expect(state.name, 'Asha');
    expect((await t.runAsync(() => db.getUser()))!.name, 'Asha');
  });

  testWidgets('today: tick and untick a task, finishing the day celebrates', (t) async {
    await t.runAsync(() async {
      await _fresh();
      await _addItem(const Item(type: ItemType.task, title: 'Pay rent', date: today, time: '22:00', createdAt: 'x'));
    });
    await phone(t);
    await t.pumpWidget(_app(const Shell()));
    await settle(t);
    expect(find.text('Pay rent'), findsOneWidget);
    expect(find.text('Nothing planned'), findsNothing);

    await t.tap(find.bySemanticsLabel('Mark done'));
    await settle(t, 3200); // burst + confetti run out
    final it = state.items.single;
    expect(state.done(it, DateTime(2026, 12, 10)), isTrue);
    expect(find.text('All 1 done!'), findsOneWidget);

    await t.tap(find.bySemanticsLabel('Mark not done'));
    await settle(t);
    expect(state.done(it, DateTime(2026, 12, 10)), isFalse);
  });

  testWidgets('new task: + opens the form, a reminder is saved for today', (t) async {
    await t.runAsync(() => _fresh());
    await phone(t);
    await t.pumpWidget(_app(const Shell()));
    await settle(t);
    await t.tap(find.bySemanticsLabel('Add task'));
    await settle(t);
    await t.tap(find.text('Reminder'));
    await settle(t, 600);
    await t.enterText(find.byType(TextField).first, 'Call the bank');
    await settle(t, 400);
    await t.tap(find.text('Save reminder'));
    await settle(t);
    final it = state.items.singleWhere((i) => i.title == 'Call the bank');
    expect(it.type, ItemType.reminder);
    expect(it.date, today);
    expect(find.text('Call the bank'), findsOneWidget); // back on Today
  });

  testWidgets('new task: an "every 2 hours" reminder shows on Today without a check box', (t) async {
    await t.runAsync(() async {
      await _fresh();
      await _addItem(const Item(type: ItemType.task, title: 'Pay rent', date: today, createdAt: 'x'));
    });
    await phone(t);
    await t.pumpWidget(_app(const Shell()));
    await settle(t);
    await t.tap(find.bySemanticsLabel('Add task'));
    await settle(t);
    await t.tap(find.text('Reminder'));
    await settle(t, 600);
    await t.enterText(find.byType(TextField).first, 'Drink water');
    await settle(t, 400);
    expect(find.text('Between'), findsNothing);
    await t.tap(find.text('Repeat every'));
    await settle(t, 800);
    await t.tap(find.text('Every 2 hours'));
    await settle(t, 800);
    // Time, remind and repeat give way to the wake-to-sleep window.
    expect(find.text('Between'), findsOneWidget);
    expect(find.text('7:00 AM – 11:00 PM'), findsOneWidget);
    expect(find.text('Remind me'), findsNothing);
    expect(find.text('Weekdays'), findsNothing);
    await t.tap(find.text('Save reminder'));
    await settle(t);

    final it = state.items.singleWhere((i) => i.title == 'Drink water');
    expect(it.intervalMin, 120);
    expect(it.time, isNull);
    expect(it.repeatRule, 'daily');
    // On Today as a nudge row, not in the checklist count.
    expect(find.text('Drink water'), findsOneWidget);
    expect(find.text('Every 2 hours · 7:00 AM – 11:00 PM'), findsOneWidget);
    expect(find.text('1 left'), findsOneWidget);
    expect(find.bySemanticsLabel('Mark done'), findsOneWidget); // only Pay rent

    // Tap it to edit: the setting is kept.
    await t.tap(find.text('Drink water'));
    await settle(t);
    expect(find.text('Edit reminder'), findsOneWidget);
    expect(find.text('Every 2 hours'), findsOneWidget);
  });

  testWidgets('today: tapping the Nudge tip opens chat and hides the tip until tomorrow', (t) async {
    await t.runAsync(() async {
      await _fresh();
      await _addItem(const Item(type: ItemType.task, title: 'Pay rent', date: today, createdAt: 'x'));
      await state.loadTip();
    });
    expect(state.showTip, isTrue);
    await phone(t);
    await t.pumpWidget(_app(const Shell()));
    await settle(t);
    final tip = find.textContaining('Nudge: ', findRichText: true);
    expect(tip, findsOneWidget);
    await t.tap(tip);
    await settle(t);
    expect(find.byType(NudgeChatScreen), findsOneWidget);
    await t.pageBack();
    await settle(t);
    expect(find.textContaining('Nudge: ', findRichText: true), findsNothing);
    expect(state.showTip, isFalse);

    // Still hidden after the app restarts today; back tomorrow.
    await t.runAsync(() async {
      final prefs = await SharedPreferences.getInstance();
      final again = await AppState.forTest(db, prefs, clock: clock);
      await again.loadTip();
      expect(again.showTip, isFalse);
      final tomorrow = await AppState.forTest(db, prefs, clock: clock.add(const Duration(days: 1)));
      await tomorrow.loadTip();
      expect(tomorrow.showTip, isTrue);
    });
  });

  testWidgets('today: the day strip has today in the middle', (t) async {
    // A Sunday: a Mon-Sun strip would show only past days.
    await t.runAsync(() async {
      await _fresh();
      state = await AppState.forTest(db, await SharedPreferences.getInstance(), clock: DateTime(2026, 12, 13, 9));
    });
    await phone(t);
    await t.pumpWidget(_app(const Shell()));
    await settle(t);
    // Thu 10 ... Sun 13 (today) ... Wed 16.
    final days = ['10', '11', '12', '13', '14', '15', '16'];
    final xs = [for (final d in days) t.getCenter(find.text(d).first).dx];
    for (var i = 1; i < xs.length; i++) {
      expect(xs[i], greaterThan(xs[i - 1]));
    }
    expect(t.getCenter(find.text('Thu').first).dx, lessThan(xs[1]));
    expect(find.text('7'), findsNothing);
  });

  testWidgets('today: swipe left deletes after confirm, swipe right moves to tomorrow', (t) async {
    await t.runAsync(() async {
      await _fresh();
      await _addItem(const Item(type: ItemType.task, title: 'Old task', date: today, createdAt: 'x'));
      await _addItem(const Item(type: ItemType.task, title: 'Move me', date: today, createdAt: 'x'));
    });
    await phone(t);
    await t.pumpWidget(_app(const Shell()));
    await settle(t);

    await t.drag(find.text('Old task'), const Offset(-500, 0));
    await settle(t);
    await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Delete')));
    await settle(t);
    expect(state.items.any((i) => i.title == 'Old task'), isFalse);

    await t.drag(find.text('Move me'), const Offset(500, 0));
    await settle(t);
    expect(state.items.singleWhere((i) => i.title == 'Move me').date, '2026-12-11');
  });

  testWidgets('habits: check in, streak updates and best streak is stored', (t) async {
    late int id;
    await t.runAsync(() async {
      await _fresh();
      id = await _addItem(const Item(type: ItemType.habit, title: 'Read', date: '2026-12-01', repeatRule: 'daily', createdAt: 'x'));
      for (var d = 1; d <= 9; d++) {
        await db.setDone(id, '2026-12-${d.toString().padLeft(2, '0')}', true);
      }
      await state.refresh();
    });
    await phone(t);
    await t.pumpWidget(_app(const Scaffold(body: HabitsScreen())));
    await settle(t);
    expect(state.habitStreak(state.items.single), 9);

    await t.tap(find.bySemanticsLabel('Check in Read today'));
    await settle(t, 3200);
    final h = state.itemById(id)!;
    expect(state.done(h, DateTime(2026, 12, 10)), isTrue);
    expect(state.habitStreak(h), 10);
    expect(h.bestStreak, 10);
  });

  testWidgets('stats: week and month views render with data', (t) async {
    await t.runAsync(() async {
      await _fresh();
      final id = await _addItem(const Item(type: ItemType.habit, title: 'Walk', date: '2026-11-01', repeatRule: 'daily', createdAt: 'x'));
      await db.setDone(id, '2026-12-08', true);
      await state.refresh();
    });
    await phone(t);
    await t.pumpWidget(_app(const Scaffold(body: StatsScreen())));
    await settle(t);
    expect(find.text('Tasks completed'), findsOneWidget);
    await t.tap(find.text('Month'));
    await settle(t);
    expect(find.text('Dec'), findsWidgets);
    expect(t.takeException(), isNull);
  });

  testWidgets('nudge: plan reply shows a plan card and "Add all" adds the items', (t) async {
    await t.runAsync(() => _fresh());
    state.debugSetAi('test-key');
    late Map lastBody;
    state.httpOverride = fakeAi((body) {
      lastBody = body;
      return jsonEncode({
        'message': 'Here is a light Saturday, 12 Dec.',
        'actions': [
          {'type': 'create_task', 'label': 'Add', 'item': {'title': 'Weekly groceries', 'date': '2026-12-12', 'time': '10:30'}},
          {'type': 'create_task', 'label': 'Add', 'item': {'title': 'Call family', 'date': '2026-12-12', 'time': '17:00'}},
        ],
      });
    });
    await phone(t);
    await t.pumpWidget(_app(const NudgeChatScreen()));
    await settle(t);
    await t.enterText(find.byType(TextField), 'Plan my Saturday');
    await t.testTextInput.receiveAction(TextInputAction.send);
    await settle(t, 1500);

    // The request carried the system prompt and the user's data.
    final msgs = (lastBody['messages'] as List).cast<Map>();
    expect(msgs.first['content'], contains('You are Nudge'));
    expect(msgs.any((m) => (m['content'] as String).contains('USER: Asha')), isTrue);

    expect(find.text('Here is a light Saturday, 12 Dec.'), findsOneWidget);
    expect(state.items, isEmpty); // nothing changes until a tap
    await t.tap(find.textContaining('Add all'));
    await settle(t, 1500);
    expect(state.items.map((i) => i.title), containsAll(['Weekly groceries', 'Call family']));
    expect(state.items.firstWhere((i) => i.title == 'Call family').time, '17:00');
  });

  testWidgets('nudge: "I completed all my tasks" ticks today\'s items after one tap', (t) async {
    late int rent, gym, later, water;
    await t.runAsync(() async {
      await _fresh();
      rent = await _addItem(const Item(type: ItemType.task, title: 'Pay rent', date: today, createdAt: 'x'));
      gym = await _addItem(const Item(
          type: ItemType.habit, title: 'Gym', date: '2026-12-01', repeatRule: 'daily', createdAt: 'x'));
      later = await _addItem(const Item(type: ItemType.task, title: 'Dentist', date: '2026-12-11', createdAt: 'x'));
      water = await _addItem(const Item(
          type: ItemType.reminder, title: 'Drink water', date: today, repeatRule: 'daily', intervalMin: 120,
          createdAt: 'x'));
    });
    state.debugSetAi('test-key');
    late Map lastBody;
    state.httpOverride = fakeAi((body) {
      lastBody = body;
      return jsonEncode({
        'message': 'Brilliant day!',
        'actions': [
          {'type': 'mark_done', 'label': 'Tick all 2', 'date': today, 'all': true},
        ],
      });
    });
    await phone(t);
    await t.pumpWidget(_app(const NudgeChatScreen()));
    await settle(t);
    await t.enterText(find.byType(TextField), 'today I completed all my tasks');
    await t.testTextInput.receiveAction(TextInputAction.send);
    await settle(t, 1500);

    expect((lastBody['messages'] as List).first['content'], contains('mark_done'));
    expect(find.text('Brilliant day!'), findsOneWidget);
    final d = DateTime(2026, 12, 10);
    expect(state.done(state.itemById(rent)!, d), isFalse); // nothing until the tap
    await t.tap(find.text('Tick all 2'));
    await settle(t, 1500);
    expect(state.done(state.itemById(rent)!, d), isTrue);
    expect(state.done(state.itemById(gym)!, d), isTrue);
    expect(state.idx[later], isNull); // tomorrow's task untouched
    expect(state.idx[water], isNull); // "every 2 hours" reminder untouched
    expect(state.itemById(gym)!.bestStreak, greaterThanOrEqualTo(1));
    expect(find.text('Ticked 2 items'), findsOneWidget);
    expect(find.text('Ticked off. Well done!'), findsOneWidget);
  });

  testWidgets('nudge: mark_done with ids ticks only those', (t) async {
    late int rent, gym;
    await t.runAsync(() async {
      await _fresh();
      rent = await _addItem(const Item(type: ItemType.task, title: 'Pay rent', date: today, createdAt: 'x'));
      gym = await _addItem(const Item(
          type: ItemType.habit, title: 'Gym', date: '2026-12-01', repeatRule: 'daily', createdAt: 'x'));
    });
    state.debugSetAi('test-key');
    state.httpOverride = fakeAi((_) => jsonEncode({
          'message': 'Nice, gym done.',
          'actions': [
            {'type': 'mark_done', 'label': 'Tick Gym', 'ids': [gym]},
          ],
        }));
    await phone(t);
    await t.pumpWidget(_app(const NudgeChatScreen()));
    await settle(t);
    await t.enterText(find.byType(TextField), 'done with the gym');
    await t.testTextInput.receiveAction(TextInputAction.send);
    await settle(t, 1500);
    await t.tap(find.text('Tick Gym'));
    await settle(t, 1500);
    final d = DateTime(2026, 12, 10);
    expect(state.done(state.itemById(gym)!, d), isTrue);
    expect(state.done(state.itemById(rent)!, d), isFalse);
  });

  testWidgets('nudge: "Move to 8:30 PM" updates the habit only after the tap', (t) async {
    late int id;
    await t.runAsync(() async {
      await _fresh();
      id = await _addItem(const Item(type: ItemType.habit, title: 'Read', date: '2026-12-01', time: '22:30', repeatRule: 'daily', createdAt: 'x'));
    });
    state.debugSetAi('k');
    state.httpOverride = fakeAi((_) => jsonEncode({
          'message': 'Try 8:30 PM.',
          'actions': [
            {'type': 'update_task', 'label': 'Move to 8:30 PM', 'id': id, 'changes': {'time': '20:30'}},
          ],
        }));
    await phone(t);
    await t.pumpWidget(_app(const NudgeChatScreen()));
    await settle(t);
    await t.enterText(find.byType(TextField), 'I keep missing reading');
    await t.testTextInput.receiveAction(TextInputAction.send);
    await settle(t, 1500);
    expect(state.itemById(id)!.time, '22:30');
    await t.tap(find.text('Move to 8:30 PM'));
    await settle(t, 1500);
    expect(state.itemById(id)!.time, '20:30');
  });

  testWidgets('nudge: no key and rate limit give friendly messages', (t) async {
    await t.runAsync(() => _fresh());
    await phone(t);
    await t.pumpWidget(_app(const NudgeChatScreen()));
    await settle(t);
    await t.enterText(find.byType(TextField), 'hello');
    await t.testTextInput.receiveAction(TextInputAction.send);
    await settle(t, 1500);
    expect(find.text('Add a free AI key in Settings to use Nudge.'), findsOneWidget);

    state.debugSetAi('k');
    state.httpOverride = fakeAi((_) => '', status: 429);
    await t.enterText(find.byType(TextField), 'hello again');
    await t.testTextInput.receiveAction(TextInputAction.send);
    await settle(t, 1500);
    expect(find.text('The free AI limit is used up for now. Try again in a bit.'), findsOneWidget);
  });

  testWidgets('voice note: typed fallback makes items offline and saves them', (t) async {
    await t.runAsync(() => _fresh());
    await phone(t);
    await t.pumpWidget(_app(const VoiceNoteScreen()));
    await settle(t, 9000); // speech engine times out in tests (6 s + 2 s)
    // No speech engine in tests -> the screen offers typing instead.
    // No speech engine in tests: the screen opens the typing box directly
    // (or offers "Type instead" on some paths).
    if (find.text('Type instead').evaluate().isNotEmpty) await t.tap(find.text('Type instead'));
    await settle(t);
    await t.enterText(find.byType(TextField),
        'Remind me to call the bank tomorrow at 11. Add milk and eggs to my shopping list. I want to go to the gym three days a week');
    await t.tap(find.bySemanticsLabel('Make items from text'));
    await settle(t, 1500);
    expect(find.text('Call the bank'), findsOneWidget);
    expect(find.text('Buy milk and eggs'), findsOneWidget);
    expect(find.text('Go to the gym'), findsOneWidget);

    // Skip one, save two.
    await t.tap(find.text('Buy milk and eggs'));
    await settle(t, 600);
    await t.tap(find.text('Save 2'));
    await settle(t, 1500);
    expect(state.items.map((i) => i.title).toSet(), {'Call the bank', 'Go to the gym'});
    expect(state.items.firstWhere((i) => i.title == 'Go to the gym').repeatRule, 'custom:1,3,5');
  });

  testWidgets('voice note: with an AI key, items come from the AI', (t) async {
    await t.runAsync(() => _fresh());
    state.debugSetAi('k');
    state.httpOverride = fakeAi((_) => jsonEncode({
          'items': [
            {'type': 'reminder', 'title': 'Pay the electricity bill', 'date': '2026-12-11', 'time': '09:00'}
          ]
        }));
    await phone(t);
    await t.pumpWidget(_app(const VoiceNoteScreen()));
    await settle(t, 9000); // speech engine times out in tests (6 s + 2 s)
    // No speech engine in tests: the screen opens the typing box directly
    // (or offers "Type instead" on some paths).
    if (find.text('Type instead').evaluate().isNotEmpty) await t.tap(find.text('Type instead'));
    await settle(t);
    await t.enterText(find.byType(TextField), 'electricity bill tomorrow morning');
    await t.tap(find.bySemanticsLabel('Make items from text'));
    await settle(t, 1500);
    expect(find.text('Pay the electricity bill'), findsOneWidget);
    await t.tap(find.text('Save 1'));
    await settle(t, 1500);
    expect(state.items.single.time, '09:00');
    expect(state.items.single.remindBeforeMin, 15);
  });

  testWidgets('screens survive "remove animations" accessibility setting', (t) async {
    await t.runAsync(() async {
      await _fresh();
      await _addItem(const Item(type: ItemType.task, title: 'Pay rent', date: today, createdAt: 'x'));
    });
    await phone(t);
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: buildTheme(),
        builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(disableAnimations: true), child: child!),
        home: const Shell(),
      ),
    ));
    await t.pump();
    expect(find.text('Pay rent'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Mark done'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(state.done(state.items.single, DateTime(2026, 12, 10)), isTrue);
  });
}
