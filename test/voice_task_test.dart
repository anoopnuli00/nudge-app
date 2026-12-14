import 'package:flutter_test/flutter_test.dart';
import 'package:nudge_app/audio/clip_recorder.dart';

void main() {
  group('normaliseSoundLevel', () {
    test('maps Android rms dB (-2..10) to 0..1', () {
      expect(normaliseSoundLevel(-2), 0);
      expect(normaliseSoundLevel(10), 1);
      expect(normaliseSoundLevel(4), closeTo(0.5, 1e-9));
    });
    test('clamps out-of-range and NaN values', () {
      expect(normaliseSoundLevel(-30), 0);
      expect(normaliseSoundLevel(42), 1);
      expect(normaliseSoundLevel(double.nan), 0);
    });
    test('custom range', () {
      expect(normaliseSoundLevel(-30, min: -60, max: 0), closeTo(0.5, 1e-9));
    });
  });

  test('formatClipLength', () {
    expect(formatClipLength(const Duration(seconds: 8)), '0:08');
    expect(formatClipLength(const Duration(milliseconds: 7600)), '0:08');
    expect(formatClipLength(const Duration(minutes: 1, seconds: 5)), '1:05');
    expect(formatClipLength(Duration.zero), '0:00');
  });

  test('formatTimer', () {
    expect(formatTimer(const Duration(seconds: 14)), '00:14');
    expect(formatTimer(const Duration(minutes: 2, seconds: 3, milliseconds: 900)), '02:03');
  });

  test('joinSpeech appends with one space', () {
    expect(joinSpeech('', 'call the bank'), 'call the bank');
    expect(joinSpeech('call the bank ', ' buy milk'), 'call the bank buy milk');
    expect(joinSpeech('call the bank', '  '), 'call the bank');
    expect(['a', '', 'b c'].fold('', joinSpeech), 'a b c');
  });

  test('isMicConflictError', () {
    expect(isMicConflictError('error_audio_error'), isTrue);
    expect(isMicConflictError('error_busy'), isTrue);
    expect(isMicConflictError('error_no_match'), isFalse);
    expect(isMicConflictError('error_network'), isFalse);
  });

  test('clip file name', () {
    expect(clipFileName(DateTime.fromMillisecondsSinceEpoch(1765360000000)), 'clip_1765360000000.m4a');
    expect(kRecordClipDuringSpeech, isA<bool>());
  });
}
