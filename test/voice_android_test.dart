// The Voice note screen on Android, against a fake speech engine that acts
// like the real Android plugin: it silently refuses to start (no status, no
// sound, no error) while it still thinks the last session is running.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nudge_app/data/db.dart';
import 'package:nudge_app/data/models.dart';
import 'package:nudge_app/screens/voice_note_screen.dart';
import 'package:nudge_app/state/app_state.dart';
import 'package:nudge_app/theme/app_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:speech_to_text_platform_interface/speech_to_text_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class FakeAndroidSpeech extends SpeechToTextPlatform {
  bool nativeListening = false;
  int refuseNext = 0; // refuse this many starts even when not "listening"
  int listens = 0;
  int started = 0;
  int cancels = 0;
  final pauseFors = <Duration?>[];

  void reset() {
    nativeListening = false;
    refuseNext = 0;
    listens = started = cancels = 0;
    pauseFors.clear();
  }

  @override
  Future<bool> initialize({debugLogging = false, List<SpeechConfigOption>? options}) async => true;

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<List<dynamic>> locales() async => const [];

  @override
  Future<bool> listen({
    String? localeId,
    partialResults = true,
    onDevice = false,
    int listenMode = 0,
    sampleRate = 0,
    SpeechListenOptions? options,
  }) async {
    listens++;
    pauseFors.add(options?.pauseFor);
    if (nativeListening || refuseNext > 0) {
      if (refuseNext > 0) refuseNext--;
      return false; // like SpeechToTextPlugin.startListening: no status, no error
    }
    nativeListening = true;
    started++;
    onStatus?.call(SpeechToText.listeningStatus);
    return true;
  }

  @override
  Future<void> stop() async => _end();

  @override
  Future<void> cancel() async {
    cancels++;
    _end();
  }

  void _end() {
    if (!nativeListening) return;
    nativeListening = false;
    onStatus?.call(SpeechToText.notListeningStatus);
  }

  void say(String words) {
    onSoundLevel?.call(8);
    onTextRecognition?.call(jsonEncode({
      'alternates': [
        {'recognizedWords': words, 'confidence': 0.9}
      ],
      'resultType': 0,
    }));
  }
}

final fake = FakeAndroidSpeech();
late AppDb db;
late AppState state;

Future<void> settle(WidgetTester t, [int ms = 1200]) async {
  for (var i = 0; i < ms ~/ 100; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> openVoiceNote(WidgetTester t) async {
  await t.runAsync(() async {
    db = await AppDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfiNoIsolate);
    await db.saveUser(const UserProfile(name: 'Asha', createdAt: 'x'));
    state = await AppState.forTest(db, await SharedPreferences.getInstance(), clock: DateTime(2026, 12, 13, 10));
  });
  t.view.physicalSize = const Size(390, 844) * 3;
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
    value: state,
    child: MaterialApp(theme: buildTheme(), home: const VoiceNoteScreen()),
  ));
}

Future<void> close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await settle(t, 600);
  await t.runAsync(() => db.db.close());
}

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
  SpeechToTextPlatform.instance = fake;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    fake.reset();
  });
  final android = TargetPlatformVariant.only(TargetPlatform.android);

  testWidgets('a session left running elsewhere no longer blocks listening', (t) async {
    fake.nativeListening = true; // e.g. still flagged from the last session
    await openVoiceNote(t);
    await settle(t);
    expect(fake.cancels, greaterThanOrEqualTo(1));
    expect(fake.started, 1);
    fake.say('buy milk tomorrow');
    await settle(t, 600);
    expect(find.textContaining('buy milk tomorrow'), findsWidgets);
    await close(t);
  }, variant: android);

  testWidgets('a refused start is retried until the engine really listens', (t) async {
    fake.refuseNext = 2;
    await openVoiceNote(t);
    await settle(t, 5000);
    expect(fake.listens, 3);
    expect(fake.started, 1);
    fake.say('call the bank');
    await settle(t, 600);
    expect(find.textContaining('call the bank'), findsWidgets);
    await close(t);
  }, variant: android);

  testWidgets('no long pause handed to Android, so its session ends cleanly', (t) async {
    await openVoiceNote(t);
    await settle(t);
    expect(fake.pauseFors, isNotEmpty);
    expect(fake.pauseFors.every((p) => p == null), isTrue);
    await close(t);
  }, variant: android);

  testWidgets('gives up with a message when the engine never starts', (t) async {
    fake.refuseNext = 100;
    await openVoiceNote(t);
    await settle(t, 9000);
    expect(fake.listens, 4); // first try + 3 retries
    expect(fake.started, 0);
    expect(find.textContaining('Try again'), findsWidgets); // a way out, not a dead screen
    await close(t);
  }, variant: android);
}
