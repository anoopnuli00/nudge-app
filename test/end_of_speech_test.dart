import 'package:flutter_test/flutter_test.dart';
import 'package:nudge_app/logic/end_of_speech.dart';

void main() {
  final t0 = DateTime(2026, 12, 13, 9);
  DateTime at(int ms) => t0.add(Duration(milliseconds: ms));
  EndOfSpeech chat() =>
      EndOfSpeech(afterSpeech: const Duration(milliseconds: 1500), beforeSpeech: const Duration(seconds: 8), now: t0);

  test('stops 1.5 s after the last new word', () {
    final e = chat();
    e.onWords('what is', at(500));
    e.onWords('what is on today', at(1200));
    expect(e.heard, isTrue);
    expect(e.shouldStop(at(2600)), isFalse);
    expect(e.shouldStop(at(2700)), isTrue);
  });

  test('keeps listening while the words keep changing', () {
    final e = chat();
    for (var ms = 0; ms <= 6000; ms += 1000) {
      e.onWords('word ' * (ms ~/ 1000 + 1), at(ms));
      expect(e.shouldStop(at(ms + 900)), isFalse);
    }
  });

  test('before any words it waits 8 s', () {
    final e = chat();
    e.onWords('   ', at(1000)); // blank partials are not speech
    expect(e.heard, isFalse);
    expect(e.shouldStop(at(7900)), isFalse);
    expect(e.shouldStop(at(8000)), isTrue);
  });

  test('repeated identical partials do not count as speech', () {
    final e = chat();
    e.onWords('today I completed all my tasks', at(1000));
    e.onWords('today I completed all my tasks', at(2000));
    e.onWords('today I completed all my tasks ', at(2400));
    expect(e.shouldStop(at(2500)), isTrue);
  });
}
