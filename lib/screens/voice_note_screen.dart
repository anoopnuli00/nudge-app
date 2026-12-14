import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../audio/clip_recorder.dart';
import '../data/models.dart';
import '../logic/draft_item.dart';
import '../logic/offline_parser.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/motion.dart';

enum _Mode { starting, listening, stopped, problem }

enum _Problem { noSpeech, unavailable, denied, failed }

/// Wave shape from the design (heights out of 84).
const _waveShape = [
  18, 30, 46, 28, 60, 72, 40, 54, 80, 62, 36, 50, 70, 84, 58, //
  42, 66, 76, 48, 30, 56, 70, 44, 26, 40, 62, 50, 34, 22, 38,
];

/// Errors after which Android simply ended a quiet session; we listen again
/// until the quiet limit (3 s after speech, 8 s before any).
const _softErrors = {'error_no_match', 'error_speech_timeout', 'error_busy', 'error_client'};

const _textColor = Color(0xFF2C2E42);

/// Full-page voice note: listens, shows the words live, turns them into
/// items with Nudge and saves the ones you keep (with the voice clip).
class VoiceNoteScreen extends StatefulWidget {
  const VoiceNoteScreen({super.key});

  @override
  State<VoiceNoteScreen> createState() => _VoiceNoteScreenState();
}

class _VoiceNoteScreenState extends State<VoiceNoteScreen> {
  /// Silence that ends listening before any words this run...
  static const _silenceLimit = Duration(seconds: 8);

  /// ...and once you have said something.
  static const _afterSpeech = Duration(seconds: 3);
  static const _listenLimit = Duration(minutes: 2);

  final SpeechToText _speech = SpeechToText();
  final ClipRecorder _clip = ClipRecorder();
  final TextEditingController _typeCtrl = TextEditingController();
  final math.Random _rand = math.Random();

  _Mode _mode = _Mode.starting;
  _Problem? _problem;
  bool _typing = false;

  /// Words per listening session (and typed text), in order.
  final Map<int, String> _parts = {};
  String get _fullText => _parts.values.fold('', joinSpeech);

  // Listening session.
  int _session = 0;
  bool _sessionOpen = false;
  bool _userStopped = false;
  bool _sessionWords = false;
  bool _heardAny = false; // words heard since this run of listening started

  // Android: the speech plugin silently refuses to start while it still
  // thinks the last session is running (it keeps that flag on for the whole
  // pauseFor after speech ends). So each start is confirmed, and retried.
  bool _sessionLive = false; // the engine said "listening" for this session
  int _startTries = 0;
  Timer? _startCheck;
  bool get _android => defaultTargetPlatform == TargetPlatform.android;
  bool _watchdogFired = false;
  String? _sessionError;
  double _sessionMaxLevel = 0;
  Timer? _endTimer;
  DateTime _silenceSince = DateTime.now();

  /// How long a quiet spell may last before listening ends.
  Duration get _quietLimit => _heardAny ? _afterSpeech : _silenceLimit;
  final Stopwatch _listenSw = Stopwatch();
  Duration _runStart = Duration.zero;

  // Clip.
  bool _clipOff = !recordClipDuringSpeech;
  bool _conflictRetried = false;

  // Wave.
  Timer? _ticker;
  List<double> _levels = List.filled(_waveShape.length, 0.07);
  double _level = 0;
  DateTime _lastLevelAt = DateTime(2000);
  int _tick = 0;

  // Items.
  bool _thinking = false;
  bool _hasResult = false;
  String? _madeFrom;
  List<DraftItem> _drafts = [];
  String? _note;
  int _thinkId = 0;
  bool _saving = false;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
    _closed = true;
    _session++;
    _ticker?.cancel();
    _endTimer?.cancel();
    _startCheck?.cancel();
    if (_speech.errorListener == _onError) _speech.errorListener = null;
    if (_speech.statusListener == _onStatus) _speech.statusListener = null;
    unawaited(_speech.cancel().catchError((Object _) {}));
    // A saved clip was already stopped; anything else is thrown away.
    unawaited(_clip.dispose());
    _typeCtrl.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ speech

  Future<void> _start() async {
    if (!mounted || _closed) return;
    setState(() {
      _mode = _Mode.starting;
      _problem = null;
    });
    var ok = false;
    try {
      // Some phones never answer; don't leave the screen stuck on "Starting".
      ok = await _speech
          .initialize(onError: _onError, onStatus: _onStatus)
          .timeout(const Duration(seconds: 6), onTimeout: () => false);
    } catch (_) {
      ok = false;
    }
    if (!mounted || _closed) return;
    // initialize() keeps the first caller's listeners, so set ours again.
    _speech.errorListener = _onError;
    _speech.statusListener = _onStatus;
    if (!ok) {
      var allowed = true;
      try {
        allowed = await _speech.hasPermission.timeout(const Duration(seconds: 2), onTimeout: () => true);
      } catch (_) {}
      if (!mounted) return;
      _showProblem(allowed ? _Problem.unavailable : _Problem.denied);
      return;
    }
    _silenceSince = DateTime.now();
    _heardAny = false;
    _runStart = _listenSw.elapsed;
    await _listen();
  }

  Future<void> _listen() async {
    if (!mounted || _closed) return;
    _endTimer?.cancel();
    _startCheck?.cancel();
    if (_android) {
      // Clear a session the plugin may still think is running; otherwise
      // listen() does nothing: no sound, no words, no error.
      try {
        await _speech.cancel();
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (!mounted || _closed) return;
    }
    final id = ++_session;
    _sessionLive = false;
    _sessionOpen = true;
    _userStopped = false;
    _sessionWords = false;
    _watchdogFired = false;
    _sessionError = null;
    _sessionMaxLevel = 0;
    setState(() {
      _mode = _Mode.listening;
      _problem = null;
      _typing = false;
    });
    _startTicker();

    // Start (or resume) the clip first so speech, the newest mic client,
    // gets the mic if Android only lets one of them hear.
    if (!_clipOff) {
      final ok = _clip.isActive ? await _clip.resume() : await _clip.start();
      if (!ok) await _dropClip();
      _clip.resetSessionPeak();
    }
    if (!mounted || id != _session) return;

    final left = _listenLimit - (_listenSw.elapsed - _runStart);
    try {
      await _speech.listen(
        onResult: (r) => _onResult(id, r),
        onSoundLevelChange: _onLevel,
        listenOptions: SpeechListenOptions(
          partialResults: true,
          listenMode: ListenMode.dictation,
          cancelOnError: true,
          listenFor: left > const Duration(seconds: 5) ? left : const Duration(seconds: 5),
          // Android: none. The plugin would keep the session flagged as
          // running for this long after speech ends, blocking the restart.
          // Our own watchdog ends listening on silence anyway.
          pauseFor: _android ? null : _silenceLimit,
        ),
      );
      if (id == _session && _sessionOpen) _listenSw.start();
      if (_android) _startCheck = Timer(const Duration(milliseconds: 1200), () => _checkStarted(id));
    } catch (_) {
      if (!mounted || id != _session) return;
      _sessionOpen = false;
      if (_clip.isActive && !_conflictRetried) {
        // Maybe the recorder holds the mic: go on without a clip.
        _conflictRetried = true;
        await _dropClip();
        await _listen();
        return;
      }
      await _clip.pause();
      _showProblem(_Problem.failed);
    }
  }

  /// Android: the engine never said "listening" for session [id], so the
  /// start was refused. Try again a few times, then say so.
  Future<void> _checkStarted(int id) async {
    if (!mounted || _closed || id != _session || !_sessionOpen || _sessionLive || _sessionWords) return;
    _sessionOpen = false;
    _listenSw.stop();
    if (_startTries < 3) {
      _startTries++;
      await _listen();
    } else {
      _startTries = 0;
      await _clip.pause();
      _showProblem(_Problem.failed);
    }
  }

  void _onResult(int id, SpeechRecognitionResult r) {
    if (!mounted || _closed || id > _session) return;
    final words = r.recognizedWords;
    if (words == (_parts[id] ?? '')) return;
    if (id == _session && words.trim().isNotEmpty) {
      _sessionWords = true;
      _heardAny = true;
      _silenceSince = DateTime.now();
    }
    setState(() => _parts[id] = words);
    // A late final result after the session ended: refresh the items.
    if (!_sessionOpen && _mode == _Mode.stopped) _think();
  }

  void _onLevel(double db) {
    final v = normaliseSoundLevel(db);
    _level = math.max(v, _level);
    _lastLevelAt = DateTime.now();
    if (v > _sessionMaxLevel) _sessionMaxLevel = v;
  }

  void _onStatus(String status) {
    if (!mounted || !_sessionOpen) return;
    final id = _session;
    if (status == SpeechToText.listeningStatus) {
      _sessionLive = true;
      _startTries = 0;
      // A late "not listening" from clearing the last session must not end this one.
      _endTimer?.cancel();
      return;
    }
    if (status == SpeechToText.doneStatus) {
      _endSession(id);
    } else if (status == SpeechToText.notListeningStatus) {
      // The final result usually follows; end anyway if 'done' never comes.
      _endTimer?.cancel();
      _endTimer = Timer(const Duration(milliseconds: 1500), () => _endSession(id));
    }
  }

  void _onError(SpeechRecognitionError e) {
    if (!mounted || !_sessionOpen) return;
    final id = _session;
    _sessionError = e.errorMsg;
    _endTimer?.cancel();
    _endTimer = Timer(const Duration(milliseconds: 300), () => _endSession(id));
  }

  /// Did the recorder probably take the mic from speech in this session?
  bool _looksLikeConflict(String? err) {
    if (err != null && isMicConflictError(err)) return true;
    // Speech heard nothing while the recorder heard sound.
    final peak = _clip.sessionPeakDb;
    return (err == 'error_no_match' || err == 'error_speech_timeout') &&
        _sessionMaxLevel < 0.1 &&
        peak != null &&
        peak > -40;
  }

  Future<void> _endSession(int id) async {
    if (!mounted || _closed || id != _session || !_sessionOpen) return;
    _sessionOpen = false;
    _endTimer?.cancel();
    _listenSw.stop();
    final err = _sessionError;
    final words = _sessionWords || (_parts[id]?.trim().isNotEmpty ?? false);

    if (err == 'error_permission') {
      await _clip.pause();
      _showProblem(_Problem.denied);
      return;
    }

    if (!words && !_userStopped && _clip.isActive && !_conflictRetried && _looksLikeConflict(err)) {
      _conflictRetried = true;
      await _dropClip();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (mounted && id == _session && !_closed) await _listen();
      return;
    }

    if (_userStopped) {
      await _clip.pause();
      _stopped();
      return;
    }

    final silentFor = DateTime.now().difference(_silenceSince);
    final timeLeft = _listenSw.elapsed - _runStart < _listenLimit;
    final hardError = err != null && !_softErrors.contains(err);
    if (!hardError && silentFor < _quietLimit && timeLeft) {
      // Android ends a session after a short pause; keep listening (and
      // appending) until 3 s of silence after speech (8 s before any).
      // Make items from what we have.
      // Live preview on the phone; the AI runs once when listening stops,
      // which keeps free-tier usage to one request per voice note.
      if (words) _think(preview: true);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (mounted && id == _session && !_closed) await _listen();
      return;
    }

    await _clip.pause();
    if (_fullText.trim().isEmpty) {
      _showProblem(hardError ? _Problem.failed : _Problem.noSpeech);
    } else {
      _stopped();
    }
  }

  Future<void> _dropClip() async {
    _clipOff = true;
    await _clip.discard();
  }

  void _stopped() {
    _stopTicker();
    setState(() => _mode = _Mode.stopped);
    _think();
  }

  void _showProblem(_Problem p) {
    _stopTicker();
    _listenSw.stop();
    setState(() {
      _mode = _Mode.problem;
      _problem = p;
      _typing = p == _Problem.unavailable;
    });
  }

  Future<void> _pause() async {
    _userStopped = true;
    _stopTicker();
    setState(() => _mode = _Mode.stopped);
    if (_sessionOpen) {
      final id = _session;
      try {
        await _speech.stop();
      } catch (_) {}
      _endTimer?.cancel();
      _endTimer = Timer(const Duration(milliseconds: 2500), () => _endSession(id));
    } else {
      _session++; // cancels a pending restart
      _listenSw.stop();
      await _clip.pause();
      if (mounted) _stopped();
    }
  }

  Future<void> _resume() async {
    if (_mode == _Mode.problem && (_problem == _Problem.denied || _problem == _Problem.unavailable)) {
      await _start();
      return;
    }
    _silenceSince = DateTime.now();
    _heardAny = false;
    _runStart = _listenSw.elapsed;
    await _listen();
  }

  void _toggle() {
    if (_mode == _Mode.starting || _saving) return;
    if (_mode == _Mode.listening) {
      _pause();
    } else {
      _resume();
    }
  }

  // ------------------------------------------------------------ wave

  void _startTicker() {
    _ticker ??= Timer.periodic(const Duration(milliseconds: 110), (_) => _onTick());
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
    _level = 0;
    _levels = List.filled(_waveShape.length, 0.07);
  }

  void _onTick() {
    if (!mounted) return;
    _tick++;
    final now = DateTime.now();
    final idle = now.difference(_lastLevelAt) > const Duration(milliseconds: 400);
    final t = _tick * 0.11;
    final drive = idle ? 0.2 + 0.06 * math.sin(t * 2.4) : 0.25 + 0.75 * _level;
    _level *= 0.75;
    final next = List<double>.generate(_waveShape.length, (i) {
      final wobble = idle ? 0.75 + 0.25 * math.sin(t * 3 + i * 0.6) : 0.7 + 0.6 * _rand.nextDouble();
      return (_waveShape[i] / 84 * drive * wobble).clamp(0.07, 1.0);
    });

    // Our own watchdog for the quiet limit and the 2 minute limit.
    if (_sessionOpen && !_watchdogFired) {
      final quiet = now.difference(_silenceSince) >= _quietLimit;
      final long = _listenSw.elapsed - _runStart >= _listenLimit;
      if (quiet || long) {
        _watchdogFired = true;
        if (long) _silenceSince = now.subtract(_silenceLimit);
        _speech.stop().catchError((Object _) {});
      }
    }
    setState(() => _levels = next);
  }

  // ------------------------------------------------------------ items

  Future<void> _think({bool preview = false}) async {
    final text = _fullText.trim();
    if (text.isEmpty || text == _madeFrom) return;
    final state = context.read<AppState>();
    final id = ++_thinkId;
    setState(() => _thinking = !preview);
    SpeechItemsResult r;
    try {
      r = preview
          ? SpeechItemsResult(parseSpeechOffline(text, state.now()), usedAi: false)
          : await state.itemsFromSpeech(text);
    } catch (_) {
      r = const SpeechItemsResult([], usedAi: false, note: 'Nudge could not read that. Try again.');
    }
    if (!mounted || id != _thinkId) return;
    final skipped = _drafts.where((d) => !d.keep).map((d) => d.title.toLowerCase()).toSet();
    for (final d in r.items) {
      if (skipped.contains(d.title.toLowerCase())) d.keep = false;
    }
    setState(() {
      _thinking = false;
      _hasResult = true;
      _drafts = r.items;
      _note = r.note;
      if (!preview) _madeFrom = text;
    });
  }

  void _submitTyped() {
    final t = _typeCtrl.text.trim();
    if (t.isEmpty) return;
    FocusScope.of(context).unfocus();
    _session++;
    _sessionOpen = false;
    _parts[_session] = t;
    _typeCtrl.clear();
    setState(() {
      _typing = false;
      if (_problem != _Problem.unavailable) {
        _mode = _Mode.stopped;
        _problem = null;
      }
    });
    _think();
  }

  int get _keptCount => _drafts.where((d) => d.keep).length;

  Future<void> _save() async {
    final kept = _drafts.where((d) => d.keep).toList();
    if (kept.isEmpty || _saving || _thinking) return;
    final state = context.read<AppState>();
    final nav = Navigator.of(context);
    setState(() => _saving = true);
    _closed = true;
    _session++;
    _sessionOpen = false;
    _stopTicker();
    try {
      await _speech.cancel();
    } catch (_) {}
    final clip = _clip.isActive ? await _clip.stop() : null;
    try {
      await state.saveDrafts(kept, clipPath: clip);
    } catch (_) {
      await deleteClipFile(clip);
      if (mounted) {
        setState(() => _saving = false);
        showSnack(context, 'Could not save. Try again.');
      }
      return;
    }
    final navContext = nav.context;
    nav.pop();
    if (navContext.mounted) showSnack(navContext, 'Added ${kept.length} ${kept.length == 1 ? 'item' : 'items'}');
  }

  Future<void> _discard() async {
    if (_saving) return;
    if (_fullText.trim().isNotEmpty || _drafts.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Discard this voice note?'),
          content: const Text('The words and the items Nudge made will be thrown away.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep')),
            TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Discard', style: TextStyle(color: AppColors.red)),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    _closed = true;
    _session++;
    _sessionOpen = false;
    _stopTicker();
    try {
      await _speech.cancel();
    } catch (_) {}
    await _clip.discard();
    if (mounted) Navigator.of(context).pop();
  }

  // ------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final keyboard = mq.viewInsets.bottom > 0;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _discard();
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: CustomMultiChildLayout(
          delegate: _OverlapLayout(overlap: 32),
          children: [
            LayoutId(
              id: _Slot.head,
              child: _header(mq, compact: keyboard || mq.size.height < 700, hideWave: keyboard),
            ),
            LayoutId(
              id: _Slot.body,
              child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 24), children: _content()),
            ),
            if (!keyboard) LayoutId(id: _Slot.bar, child: _bottomBar(mq)),
          ],
        ),
      ),
    );
  }

  String get _statusLabel {
    switch (_mode) {
      case _Mode.starting:
        return 'Starting…';
      case _Mode.listening:
        return 'Listening · ${formatTimer(_listenSw.elapsed)}';
      case _Mode.stopped:
        return _thinking ? 'Thinking…' : 'Paused';
      case _Mode.problem:
        return _problem == _Problem.denied ? 'Microphone off' : 'Paused';
    }
  }

  Widget _header(MediaQueryData mq, {required bool compact, required bool hideWave}) {
    final live = _mode == _Mode.listening;
    final waveHeight = compact ? 56.0 : 84.0;
    return _DriftingGradient(
      borderRadius: const BorderRadius.vertical(bottom: Radius.circular(28)),
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.fromLTRB(20, mq.padding.top + 16, 20, 52),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Semantics(
                  button: true,
                  label: 'Close',
                  child: Material(
                    color: Colors.white.withValues(alpha: 0.2),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(color: Colors.white.withValues(alpha: 0.5), width: 1.5),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: _discard,
                      child: const SizedBox(
                        width: 40,
                        height: 40,
                        child: Icon(LucideIcons.x, size: 18, color: Colors.white),
                      ),
                    ),
                  ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Text(
                    'English · Auto',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: Colors.white),
                  ),
                ),
              ],
            ),
            SizedBox(height: compact ? 12 : 20),
            const Text(
              'Voice note',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w600, color: Colors.white, height: 1.3),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                _Blink(
                  active: live,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: live ? const Color(0xFFFFB3C4) : Colors.white.withValues(alpha: 0.6),
                      boxShadow: live ? const [BoxShadow(color: Color(0x59FFB3C4), spreadRadius: 4)] : null,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _statusLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, color: Colors.white),
                    ),
                  ),
                ),
              ],
            ),
            if (!hideWave) ...[
              SizedBox(height: compact ? 12 : 18),
              ExcludeSemantics(
                child: _SpringWave(levels: _levels, live: live, height: waveHeight, barWidth: 4),
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _content() {
    final text = _fullText;
    final out = <Widget>[];
    if (_mode == _Mode.problem) {
      out.add(KeyedSubtree(key: const ValueKey('problem'), child: _problemCard().entrance(context)));
      out.add(const SizedBox(height: 12));
    }
    if (text.trim().isNotEmpty || _mode == _Mode.listening || _mode == _Mode.starting || _mode == _Mode.stopped) {
      out.add(KeyedSubtree(key: const ValueKey('said'), child: _saidCard(text).entrance(context)));
      out.add(const SizedBox(height: 12));
    }
    if (_thinking || _hasResult) {
      out.add(KeyedSubtree(key: const ValueKey('items'), child: _itemsCard().entrance(context, index: 1)));
    }
    return out;
  }

  Widget _saidCard(String text) {
    final live = _mode == _Mode.listening;
    Widget body;
    if (text.trim().isEmpty) {
      body = Text(
        _mode == _Mode.starting
            ? 'Getting the mic ready…'
            : live
            ? 'Start talking… for example "Remind me to call the bank tomorrow at 11".'
            : 'Tap the mic and say what you need to do.',
        style: const TextStyle(fontSize: 14, height: 1.55, color: AppColors.faint),
      );
    } else {
      body = _LiveWords(text: text, live: live);
    }
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [BoxShadow(color: Color(0x143C3C78), blurRadius: 24, offset: Offset(0, 8))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('WHAT YOU SAID', style: AppText.overline),
          const SizedBox(height: 8),
          Semantics(liveRegion: live, child: body),
        ],
      ),
    );
  }

  Widget _problemCard() {
    final p = _problem!;
    final (IconData icon, String title, String body) = switch (p) {
      _Problem.noSpeech => (
        LucideIcons.micOff,
        "Didn't catch that, try again",
        'Hold the phone close and speak clearly. You can also type it.',
      ),
      _Problem.unavailable => (
        LucideIcons.circleAlert,
        "Speech to text isn't available",
        'This phone has no speech service turned on. Turn on Google speech services in Settings, or type your note below.',
      ),
      _Problem.denied => (
        LucideIcons.micOff,
        'Nudge needs the microphone',
        'Allow it in Settings › Apps › Nudge › Permissions › Microphone, then tap Try again. Or type your note instead.',
      ),
      _Problem.failed => (
        LucideIcons.circleAlert,
        'Listening stopped',
        'Speech recognition had a problem (it may need internet). Try again, or type your note.',
      ),
    };
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [BoxShadow(color: Color(0x143C3C78), blurRadius: 24, offset: Offset(0, 8))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconBox(icon: icon, size: 36, iconSize: 18),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.text),
                    ),
                    const SizedBox(height: 4),
                    Text(body, style: AppText.label.copyWith(height: 1.45)),
                  ],
                ),
              ),
            ],
          ),
          AnimatedSize(
            duration: reduceMotion(context) ? Duration.zero : Motion.medium,
            curve: Motion.emphasized,
            alignment: Alignment.topCenter,
            child: AnimatedSwitcher(
              duration: reduceMotion(context) ? Duration.zero : Motion.medium,
              layoutBuilder: _topLeftLayout,
              child: !_typing
                  ? Column(
                      key: const ValueKey('buttons'),
                      children: [
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            if (p != _Problem.unavailable)
                              Expanded(
                                child: GradientButton(
                                  label: 'Try again',
                                  icon: LucideIcons.rotateCcw,
                                  height: 44,
                                  radius: 14,
                                  onPressed: _resume,
                                ),
                              ),
                            if (p != _Problem.unavailable) const SizedBox(width: 8),
                            Expanded(
                              child: SizedBox(
                                height: 44,
                                child: OutlinedButton.icon(
                                  onPressed: () => setState(() => _typing = true),
                                  icon: const Icon(LucideIcons.keyboard, size: 16),
                                  label: const Text('Type instead'),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: AppColors.primaryDark,
                                    padding: const EdgeInsets.symmetric(horizontal: 8),
                                    side: const BorderSide(color: Color(0xFFDCDCEA)),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                    textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    )
                  : Column(
                      key: const ValueKey('typing'),
                      children: [
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
                          decoration: BoxDecoration(
                            color: AppColors.background,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _typeCtrl,
                                  autofocus: p != _Problem.unavailable,
                                  minLines: 1,
                                  maxLines: 5,
                                  textCapitalization: TextCapitalization.sentences,
                                  textInputAction: TextInputAction.done,
                                  onSubmitted: (_) => _submitTyped(),
                                  style: const TextStyle(fontSize: 14, color: AppColors.text),
                                  decoration: const InputDecoration(
                                    border: InputBorder.none,
                                    hintText: 'e.g. Call the bank tomorrow at 11',
                                    hintStyle: TextStyle(fontSize: 14, color: AppColors.faint),
                                  ),
                                ),
                              ),
                              Semantics(
                                button: true,
                                label: 'Make items from text',
                                child: Material(
                                  color: AppColors.primary,
                                  borderRadius: BorderRadius.circular(12),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(12),
                                    onTap: _submitTyped,
                                    child: const SizedBox(
                                      width: 40,
                                      height: 40,
                                      child: Icon(LucideIcons.send, size: 16, color: Colors.white),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _itemsCard() {
    final today = context.read<AppState>().today;
    final n = _drafts.length;
    final title = _hasResult ? 'Nudge made $n ${n == 1 ? 'item' : 'items'}' : 'Nudge is thinking…';
    final Widget trailing = _thinking
        ? const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primary),
          )
        : n > 0
        ? const Text('Tap to keep or skip', style: AppText.tiny)
        : const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(22)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, c) {
              final titleText = AnimatedSwitcher(
                duration: reduceMotion(context) ? Duration.zero : Motion.medium,
                layoutBuilder: _leftLayout,
                transitionBuilder: _fadeRise,
                child: Text(
                  title,
                  key: ValueKey(title),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.text),
                ),
              );
              final head = Row(
                children: [
                  const IconBox(icon: LucideIcons.sparkles, size: 28, iconSize: 16, radius: 9),
                  const SizedBox(width: 8),
                  Expanded(child: titleText),
                  if (c.maxWidth >= 300 || _thinking) ...[const SizedBox(width: 8), trailing],
                ],
              );
              if (c.maxWidth >= 300 || _thinking || n == 0) return head;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  head,
                  Padding(padding: const EdgeInsets.only(left: 36), child: trailing),
                ],
              );
            },
          ),
          if (_hasResult && n == 0) ...[
            const SizedBox(height: 10),
            Text('Nothing to add from that. Try saying it another way.', style: AppText.label.copyWith(height: 1.45)),
          ],
          if (_thinking && n == 0) ...[const SizedBox(height: 12), _skeleton()],
          if (n > 0) ...[
            const SizedBox(height: 12),
            AnimatedOpacity(
              duration: Motion.medium,
              opacity: _thinking ? 0.55 : 1,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (i, key) in _draftKeys().indexed) ...[
                    if (i > 0) const SizedBox(height: 8),
                    _enterRow(_draftRow(_drafts[i], today), key, i),
                  ],
                ],
              ),
            ),
          ],
          if (_note != null && _note!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(_note!, style: AppText.tiny.copyWith(height: 1.4)),
          ],
        ],
      ),
    );
  }

  /// Stable keys per draft (by title), so rows kept across a re-think don't
  /// replay their entrance.
  List<Key> _draftKeys() {
    final seen = <String, int>{};
    return [
      for (final d in _drafts)
        () {
          final base = d.title.toLowerCase();
          final c = seen[base] = (seen[base] ?? 0) + 1;
          return ValueKey('draft:$base#$c');
        }(),
    ];
  }

  Widget _enterRow(Widget row, Key key, int i) {
    if (reduceMotion(context)) return KeyedSubtree(key: key, child: row);
    return row
        .animate(key: key, delay: (70 * i.clamp(0, 8)).ms)
        .fadeIn(duration: 320.ms, curve: Curves.easeOut)
        .slideX(begin: 0.22, end: 0, duration: 460.ms, curve: Motion.emphasized);
  }

  /// Placeholder rows with a shimmer while Nudge makes the first items.
  Widget _skeleton() {
    Widget bar(double w, double h) => FractionallySizedBox(
      widthFactor: w,
      child: Container(
        height: h,
        decoration: BoxDecoration(color: AppColors.disabled, borderRadius: BorderRadius.circular(h / 2)),
      ),
    );
    final rows = Column(
      children: [
        for (var i = 0; i < 2; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.circular(16)),
            child: Row(
              children: [
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(color: AppColors.disabled, borderRadius: BorderRadius.circular(8)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [bar(i == 0 ? 0.72 : 0.5, 9), const SizedBox(height: 6), bar(0.34, 7)],
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
    if (reduceMotion(context)) return ExcludeSemantics(child: rows);
    return ExcludeSemantics(
      child: rows
          .animate(onPlay: (c) => c.repeat())
          .shimmer(duration: 1300.ms, color: Colors.white.withValues(alpha: 0.85)),
    );
  }

  Widget _draftRow(DraftItem d, DateTime today) {
    final on = d.keep;
    final kind = switch (d.type) {
      ItemType.reminder => 'Reminder',
      ItemType.habit => 'Habit',
      ItemType.task => 'Task',
    };
    final details = d.details(today);
    return MergeSemantics(
      child: Semantics(
        checked: on,
        hint: on ? 'Tap to skip' : 'Tap to keep',
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 160),
          opacity: on ? 1 : 0.55,
          child: _PressScale(
            scale: 0.98,
            child: Material(
              color: on ? AppColors.background : Colors.white,
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => setState(() => d.keep = !d.keep),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Row(
                    children: [
                      _Bump(
                        trigger: on,
                        amount: 0.22,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          width: 24,
                          height: 24,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            gradient: on ? AppGradients.button : null,
                            color: on ? null : Colors.white,
                            borderRadius: BorderRadius.circular(8),
                            border: on ? null : Border.all(color: const Color(0xFFC9CAE0), width: 2),
                          ),
                          child: DrawnCheck(visible: on, size: 16),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AnimatedStrikeText(
                              d.title,
                              struck: !on,
                              maxLines: 2,
                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppColors.text),
                            ),
                            if (details.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(details, style: AppText.tiny.copyWith(height: 1.4)),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      TagChip(kind, fontSize: 10),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _bottomBar(MediaQueryData mq) {
    final live = _mode == _Mode.listening;
    final canToggle = !_saving && _mode != _Mode.starting && _problem != _Problem.unavailable;
    final kept = _keptCount;
    return Container(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 16 + mq.padding.bottom),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: AppShadows.soft,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          SizedBox(
            width: 92,
            child: Align(
              alignment: Alignment.centerLeft,
              heightFactor: 1,
              child: TextButton(
                onPressed: _saving ? null : _discard,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.muted,
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
                  textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
                ),
                child: const Text('Discard'),
              ),
            ),
          ),
          Semantics(
            button: true,
            enabled: canToggle,
            label: live ? 'Pause listening' : 'Resume listening',
            child: PulseGlow(
              size: 68,
              color: AppColors.pink,
              active: live,
              child: Pressable(
                scale: 0.9,
                haptic: true,
                onTap: canToggle ? _toggle : null,
                child: Container(
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.pink,
                    border: Border.all(color: AppColors.softPink, width: 6),
                    boxShadow: AppShadows.pink,
                  ),
                  child: Center(
                    child: AnimatedSwitcher(
                      duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 320),
                      switchInCurve: Curves.easeOutBack,
                      switchOutCurve: Curves.easeIn,
                      transitionBuilder: (child, a) => RotationTransition(
                        turns: Tween(begin: -0.2, end: 0.0).animate(a),
                        child: ScaleTransition(
                          scale: a,
                          child: FadeTransition(opacity: a, child: child),
                        ),
                      ),
                      child: Icon(
                        live ? Icons.pause_rounded : LucideIcons.mic,
                        key: ValueKey(live),
                        size: live ? 28 : 24,
                        color: Colors.white.withValues(alpha: canToggle ? 1 : 0.6),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            width: 92,
            child: Builder(
              builder: (btn) {
                final canSave = kept > 0 && !_thinking;
                return _Bump(
                  trigger: kept,
                  amount: 0.07,
                  child: _PressScale(
                    enabled: canSave && !_saving,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: kept.toDouble()),
                      duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 380),
                      curve: Curves.easeOutCubic,
                      builder: (_, v, _) => GradientButton(
                        label: 'Save ${v.round()}',
                        height: 44,
                        radius: 14,
                        busy: _saving,
                        onPressed: canSave
                            ? () {
                                if (!_saving) burstFrom(btn);
                                _save();
                              }
                            : null,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

enum _Slot { head, body, bar }

/// Header on top, bottom bar at the bottom, and the scroll body between
/// them starting [overlap] px up into the header (cards sit on the gradient).
class _OverlapLayout extends MultiChildLayoutDelegate {
  final double overlap;
  _OverlapLayout({required this.overlap});

  @override
  void performLayout(Size size) {
    final w = size.width;
    var bottom = size.height;
    if (hasChild(_Slot.bar)) {
      final bar = layoutChild(_Slot.bar, BoxConstraints(minWidth: w, maxWidth: w, maxHeight: size.height));
      bottom = size.height - bar.height;
      positionChild(_Slot.bar, Offset(0, bottom));
    }
    final head = layoutChild(_Slot.head, BoxConstraints(minWidth: w, maxWidth: w, maxHeight: size.height));
    positionChild(_Slot.head, Offset.zero);
    final top = math.max(0.0, head.height - overlap);
    layoutChild(_Slot.body, BoxConstraints.tightFor(width: w, height: math.max(0.0, bottom - top)));
    positionChild(_Slot.body, Offset(0, top));
  }

  @override
  bool shouldRelayout(_OverlapLayout old) => old.overlap != overlap;
}

// ---------------------------------------------------------------- motion

Widget _topLeftLayout(Widget? current, List<Widget> previous) =>
    Stack(alignment: Alignment.topLeft, children: [...previous, ?current]);

Widget _leftLayout(Widget? current, List<Widget> previous) =>
    Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]);

Widget _fadeRise(Widget child, Animation<double> a) => FadeTransition(
  opacity: a,
  child: SlideTransition(
    position: Tween(begin: const Offset(0, 0.35), end: Offset.zero).animate(a),
    child: child,
  ),
);

/// The header's hero gradient, slowly swaying its angle and middle stop.
class _DriftingGradient extends StatefulWidget {
  final Widget child;
  final BorderRadius borderRadius;
  const _DriftingGradient({required this.child, required this.borderRadius});

  @override
  State<_DriftingGradient> createState() => _DriftingGradientState();
}

class _DriftingGradientState extends State<_DriftingGradient> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 12));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (reduceMotion(context)) {
      _c.stop();
      _c.value = 0;
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    child: RepaintBoundary(child: widget.child),
    builder: (_, child) {
      final a = _c.value * 2 * math.pi;
      final angle = math.pi / 4 + 0.42 * math.sin(a);
      const r = math.sqrt2;
      final begin = Alignment(-r * math.cos(angle), -r * math.sin(angle));
      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: widget.borderRadius,
          gradient: LinearGradient(
            begin: begin,
            end: -begin,
            colors: AppGradients.hero.colors,
            stops: [0, 0.6 + 0.12 * math.sin(a * 2 + 1), 1],
          ),
        ),
        child: child,
      );
    },
  );
}

/// Softly blinks its child while [active].
class _Blink extends StatefulWidget {
  final bool active;
  final Widget child;
  const _Blink({required this.active, required this.child});

  @override
  State<_Blink> createState() => _BlinkState();
}

class _BlinkState extends State<_Blink> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
    value: 1,
  );
  late final Animation<double> _o = Tween(begin: 0.3, end: 1.0).chain(CurveTween(curve: Curves.easeInOut)).animate(_c);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_Blink old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (widget.active && !reduceMotion(context)) {
      if (!_c.isAnimating) _c.repeat(reverse: true);
    } else {
      _c.stop();
      _c.value = 1;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(opacity: _o, child: widget.child);
}

/// Sound wave whose bars follow [levels] on springs; when not [live] the
/// bars run a gentle travelling wave.
class _SpringWave extends StatefulWidget {
  final List<double> levels;
  final bool live;
  final double height;
  final double barWidth;
  const _SpringWave({required this.levels, required this.live, required this.height, required this.barWidth});

  @override
  State<_SpringWave> createState() => _SpringWaveState();
}

class _SpringWaveState extends State<_SpringWave> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_frame);
  final ValueNotifier<int> _repaint = ValueNotifier(0);
  late List<double> _x = List.of(widget.levels);
  late List<double> _v = List.filled(widget.levels.length, 0);
  Duration _last = Duration.zero;
  double _time = 0;
  bool _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = reduceMotion(context);
    if (_still) {
      _ticker.stop();
      _x = List.of(widget.levels);
      _repaint.value++;
    } else if (!_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  @override
  void didUpdateWidget(_SpringWave old) {
    super.didUpdateWidget(old);
    if (widget.levels.length != _x.length) {
      _x = List.of(widget.levels);
      _v = List.filled(widget.levels.length, 0);
    }
    if (_still) {
      _x = List.of(widget.levels);
      _repaint.value++;
    }
  }

  double _idle(int i) {
    final shape = _waveShape[i % _waveShape.length] / 84;
    return 0.09 + 0.2 * shape * (0.5 + 0.5 * math.sin(_time * 2.4 - i * 0.42));
  }

  void _frame(Duration elapsed) {
    final dt = _last == Duration.zero ? 1 / 60 : ((elapsed - _last).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _last = elapsed;
    _time += dt;
    for (var i = 0; i < _x.length; i++) {
      final target = widget.live ? widget.levels[i] : _idle(i);
      // Slightly under-damped spring: quick, with a small bounce.
      final a = 320 * (target - _x[i]) - 22 * _v[i];
      _v[i] += a * dt;
      _x[i] += _v[i] * dt;
    }
    _repaint.value++;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: SizedBox(
      height: widget.height,
      width: double.infinity,
      child: CustomPaint(painter: _WavePainter(this, widget.barWidth, _repaint)),
    ),
  );
}

class _WavePainter extends CustomPainter {
  final _SpringWaveState wave;
  final double bar;
  _WavePainter(this.wave, this.bar, Listenable repaint) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    final xs = wave._x;
    final n = xs.length;
    if (n == 0) return;
    final gap = n > 1 ? math.max(2.0, (size.width - n * bar) / (n - 1)) : 0.0;
    final total = n * bar + (n - 1) * gap;
    var x = (size.width - total) / 2;
    final paint = Paint()..color = Colors.white;
    final radius = Radius.circular(bar);
    for (var i = 0; i < n; i++) {
      final h = math.max(bar * 2, size.height * xs[i].clamp(0.0, 1.0));
      canvas.drawRRect(RRect.fromLTRBR(x, (size.height - h) / 2, x + bar, (size.height + h) / 2, radius), paint);
      x += bar + gap;
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => old.wave != wave || old.bar != bar;
}

/// The words said so far: newly arrived words fade in from the brand colour,
/// with a blinking caret while listening.
class _LiveWords extends StatefulWidget {
  final String text;
  final bool live;
  const _LiveWords({required this.text, required this.live});

  @override
  State<_LiveWords> createState() => _LiveWordsState();
}

class _LiveWordsState extends State<_LiveWords> with TickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
    value: 1,
  );
  late final AnimationController _blink = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 530),
    value: 1,
  );
  late final Animation<double> _caret = CurvedAnimation(parent: _blink, curve: Curves.easeInOut);
  late int _stable = widget.text.length;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncBlink();
  }

  @override
  void didUpdateWidget(_LiveWords old) {
    super.didUpdateWidget(old);
    if (widget.text != old.text) {
      final a = old.text, b = widget.text;
      var p = 0;
      while (p < a.length && p < b.length && a.codeUnitAt(p) == b.codeUnitAt(p)) {
        p++;
      }
      // Keep words that were still fading in fading, rather than snapping.
      _stable = _fade.isAnimating ? math.min(p, _stable) : p;
      if (reduceMotion(context)) {
        _fade.value = 1;
      } else {
        _fade.forward(from: 0);
      }
    }
    _syncBlink();
  }

  void _syncBlink() {
    if (widget.live && !reduceMotion(context)) {
      if (!_blink.isAnimating) _blink.repeat(reverse: true);
    } else {
      _blink.stop();
      _blink.value = 1;
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    _blink.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final caret = WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: FadeTransition(
        opacity: _caret,
        child: Container(
          width: 2,
          height: 17,
          margin: const EdgeInsets.symmetric(horizontal: 1.5),
          decoration: BoxDecoration(color: AppColors.primary, borderRadius: BorderRadius.circular(1)),
        ),
      ),
    );
    return AnimatedBuilder(
      animation: _fade,
      builder: (_, _) {
        final text = widget.text;
        final cut = _stable.clamp(0, text.length);
        final fresh = text.substring(cut);
        final t = Curves.easeOut.transform(_fade.value);
        return Text.rich(
          TextSpan(
            children: [
              TextSpan(text: '“${text.substring(0, cut)}'),
              if (fresh.isNotEmpty)
                TextSpan(
                  text: fresh,
                  style: TextStyle(color: Color.lerp(AppColors.primary.withValues(alpha: 0), _textColor, t)),
                ),
              if (widget.live) caret,
              const TextSpan(text: '”'),
            ],
          ),
          style: const TextStyle(fontSize: 14, height: 1.55, color: _textColor),
        );
      },
    );
  }
}

/// Scales its child down while pressed and springs back, without taking the
/// tap from the button's own InkWell (uses raw pointer events).
class _PressScale extends StatefulWidget {
  final Widget child;
  final double scale;
  final bool enabled;
  const _PressScale({required this.child, this.scale = 0.95, this.enabled = true});

  @override
  State<_PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<_PressScale> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 110),
    reverseDuration: const Duration(milliseconds: 420),
  );

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _up([_]) => _c.reverse();

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) {
      if (widget.enabled && !reduceMotion(context)) _c.forward();
    },
    onPointerUp: _up,
    onPointerCancel: _up,
    child: AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (_, child) {
        final t = _c.status == AnimationStatus.reverse ? Curves.elasticOut.transform(_c.value) : _c.value;
        return Transform.scale(scale: 1 - (1 - widget.scale) * t.clamp(0.0, 1.2), child: child);
      },
    ),
  );
}

/// Plays a springy scale bump whenever [trigger] changes (not on first build).
class _Bump extends StatefulWidget {
  final Object? trigger;
  final Widget child;
  final double amount;
  const _Bump({required this.trigger, required this.child, this.amount = 0.18});

  @override
  State<_Bump> createState() => _BumpState();
}

class _BumpState extends State<_Bump> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));

  @override
  void didUpdateWidget(_Bump old) {
    super.didUpdateWidget(old);
    if (widget.trigger != old.trigger && !reduceMotion(context)) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    child: widget.child,
    builder: (_, child) {
      final t = _c.value;
      if (t == 0 || t == 1) return Transform.scale(scale: 1, child: child);
      final k = t < 0.25 ? Curves.easeOut.transform(t / 0.25) : 1 - Curves.elasticOut.transform((t - 0.25) / 0.75);
      return Transform.scale(scale: 1 + widget.amount * k, child: child);
    },
  );
}
