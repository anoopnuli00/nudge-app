import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

/// Record a voice clip with the record package while speech_to_text is
/// listening on the Voice note screen.
///
/// On many Android phones the system SpeechRecognizer and a second recorder
/// fight over the microphone. The Voice note screen starts the recorder
/// first and speech second (so speech, the newest client, wins the mic) and
/// drops the clip without a word if speech fails because of it (busy/audio
/// errors, or speech hears silence while the recorder hears sound). Set this
/// to false to never record a clip during speech.
///
/// Off: on some phones speech silently hears nothing (no error to catch), so
/// the Voice note screen listened but showed no words. Speech matters more
/// than the clip; clips still work from the New task mic.
const bool kRecordClipDuringSpeech = false;

/// On iOS the speech plugin switches the app's audio session off each time
/// listening stops, which would cut the clip, so the Voice note screen keeps
/// only the words there. Clips still work from the New task mic.
bool get recordClipDuringSpeech => kRecordClipDuringSpeech && defaultTargetPlatform != TargetPlatform.iOS;

/// Clips shorter than this are thrown away.
const Duration kMinClipLength = Duration(seconds: 1);

/// Longest clip the New task mic records before it stops by itself.
const Duration kMaxClipLength = Duration(minutes: 2);

/// A clip whose loudest moment is below this (dBFS) is digital silence,
/// which is what Android hands a recorder that lost the mic.
const double kSilentClipDb = -70;

/// speech_to_text error codes that mean the mic or recognizer was busy,
/// likely because our own recorder holds the mic.
const Set<String> kMicConflictErrors = {
  'error_audio_error',
  'error_audio',
  'error_busy',
  'error_recognizer_busy',
  'error_client',
};

bool isMicConflictError(String errorMsg) => kMicConflictErrors.contains(errorMsg.trim().toLowerCase());

/// Android's onRmsChanged reports roughly -2 dB (quiet) to 10 dB (loud).
/// iOS reports the microphone level in dBFS: about -60 (quiet room) to
/// -10 (loud). Turns either into 0..1 for the sound wave.
double normaliseSoundLevel(double db, {double? min, double? max}) {
  final ios = defaultTargetPlatform == TargetPlatform.iOS;
  min ??= ios ? -50 : -2;
  max ??= ios ? -12 : 10;
  if (db.isNaN || max <= min) return 0;
  return ((db - min) / (max - min)).clamp(0.0, 1.0).toDouble();
}

/// Clip length, e.g. 0:08, 1:05.
String formatClipLength(Duration d) {
  final s = math.max(0, (d.inMilliseconds / 1000).round());
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// Listening timer, e.g. 00:14.
String formatTimer(Duration d) {
  final s = math.max(0, d.inSeconds);
  return '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
}

/// Appends [more] words to [text] with a single space between them.
String joinSpeech(String text, String more) {
  final a = text.trim();
  final b = more.trim();
  if (a.isEmpty) return b;
  if (b.isEmpty) return a;
  return '$a $b';
}

/// App documents dir /clips, created on first use.
Future<Directory> clipsDirectory() async {
  final docs = await getApplicationDocumentsDirectory();
  final dir = Directory(p.join(docs.path, 'clips'));
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

String clipFileName(DateTime t) => 'clip_${t.millisecondsSinceEpoch}.m4a';

Future<void> deleteClipFile(String? path) async {
  if (path == null) return;
  try {
    final f = File(path);
    if (await f.exists()) await f.delete();
  } catch (_) {}
}

/// One AAC (.m4a) clip at a time, with pause/resume, a length check and a
/// silence check. All methods swallow plugin errors and report by return
/// value so screens can carry on without a clip.
class ClipRecorder {
  AudioRecorder? _rec;
  StreamSubscription<Amplitude>? _ampSub;
  final Stopwatch _sw = Stopwatch();
  String? _path;
  bool _active = false;
  bool _paused = false;
  double? _peakDb;
  double? _sessionPeakDb;

  /// Started and not yet stopped (may be paused).
  bool get isActive => _active;
  bool get isPaused => _paused;
  bool get isRecording => _active && !_paused;
  Duration get elapsed => _sw.elapsed;

  /// Loudest level since [resetSessionPeak], in dBFS (null if unknown).
  double? get sessionPeakDb => _sessionPeakDb;
  void resetSessionPeak() => _sessionPeakDb = null;

  AudioRecorder get _recorder => _rec ??= AudioRecorder();

  Future<bool> hasPermission({bool request = true}) async {
    try {
      return await _recorder.hasPermission(request: request);
    } catch (_) {
      return false;
    }
  }

  /// Starts a new clip in app documents /clips. Returns false if it could
  /// not start (no permission, mic busy, plugin error).
  Future<bool> start({bool requestPermission = false}) async {
    if (_active) return true;
    String? path;
    try {
      final rec = _recorder;
      if (!await rec.hasPermission(request: requestPermission)) return false;
      final dir = await clipsDirectory();
      path = p.join(dir.path, clipFileName(DateTime.now()));
      await rec.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 64000,
          sampleRate: 44100,
          numChannels: 1,
          // The recognizer's start beep takes audio focus; keep recording.
          audioInterruption: AudioInterruptionMode.none,
        ),
        path: path,
      );
      _path = path;
      _active = true;
      _paused = false;
      _peakDb = null;
      _sessionPeakDb = null;
      _sw
        ..reset()
        ..start();
      _ampSub = rec.onAmplitudeChanged(const Duration(milliseconds: 200)).listen((a) {
        final v = a.current;
        if (v.isNaN || v.isInfinite) return;
        _peakDb = math.max(_peakDb ?? v, v);
        _sessionPeakDb = math.max(_sessionPeakDb ?? v, v);
      }, onError: (_) {});
      return true;
    } catch (_) {
      _active = false;
      await deleteClipFile(path);
      return false;
    }
  }

  Future<bool> pause() async {
    if (!_active || _paused) return _active;
    try {
      await _recorder.pause();
      _sw.stop();
      _paused = true;
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> resume() async {
    if (!_active || !_paused) return _active;
    try {
      await _recorder.resume();
      _sw.start();
      _paused = false;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Stops and returns the clip path, or null (and deletes the file) when
  /// the clip is missing, shorter than [kMinClipLength] or silent.
  Future<String?> stop() async {
    if (!_active) return null;
    _active = false;
    _paused = false;
    _sw.stop();
    await _ampSub?.cancel();
    _ampSub = null;
    String? out;
    try {
      out = await _recorder.stop() ?? _path;
    } catch (_) {
      out = _path;
    }
    _path = null;
    var ok = out != null && _sw.elapsed >= kMinClipLength;
    if (ok) {
      try {
        final f = File(out);
        ok = f.existsSync() && f.lengthSync() > 0;
      } catch (_) {
        ok = false;
      }
    }
    final peak = _peakDb;
    if (ok && peak != null && peak < kSilentClipDb) ok = false;
    if (!ok) {
      await deleteClipFile(out);
      return null;
    }
    return out;
  }

  /// Stops and deletes the clip being recorded.
  Future<void> discard() async {
    final path = _path;
    final wasActive = _active;
    _active = false;
    _paused = false;
    _path = null;
    _sw
      ..stop()
      ..reset();
    await _ampSub?.cancel();
    _ampSub = null;
    if (wasActive) {
      try {
        await _recorder.cancel();
      } catch (_) {}
    }
    await deleteClipFile(path);
  }

  /// Discards any clip in progress and frees the recorder.
  Future<void> dispose() async {
    await discard();
    try {
      await _rec?.dispose();
    } catch (_) {}
    _rec = null;
  }
}
