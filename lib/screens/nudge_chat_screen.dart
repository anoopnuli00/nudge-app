import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../ai/nudge_actions.dart';
import '../data/models.dart';
import '../logic/draft_item.dart';
import '../logic/end_of_speech.dart';
import '../routes.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/motion.dart';

// Colours from docs/designs/Assistant.dc.html that are not in AppColors.
const _ink = Color(0xFF2C2E42); // Nudge bubble text
const _linkInk = Color(0xFF4B4BD6); // chip and outline-button text
const _outline = Color(0xFFD9D6FB); // chip and outline-button border
const _onlineText = Color(0xFF1F8A5B);
const _amber = Color(0xFFF5A524);

/// Soft colours for fact chips, used in turn.
const _factColors = [
  (AppColors.softPurple, AppColors.primaryDark),
  (AppColors.softPink, AppColors.softPinkText),
  (AppColors.softGreen, AppColors.softGreenText),
  (AppColors.softBlue, AppColors.softBlueText),
];

const _quickAsks = ['Plan my week', 'Why did my streak break?', 'Clear overdue', 'Plan my day'];

const _weekdayLong = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

/// The AI helper chat. Nothing Nudge suggests changes until the user taps a
/// button under its message.
class NudgeChatScreen extends StatefulWidget {
  final String? initialAsk;
  const NudgeChatScreen({super.key, this.initialAsk});

  @override
  State<NudgeChatScreen> createState() => _NudgeChatScreenState();
}

class _NudgeChatScreenState extends State<NudgeChatScreen> {
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  final _scroll = ScrollController();
  final _speech = SpeechToText();

  /// Message ids with an action being applied (blocks double taps).
  final _applying = <int?>{};

  int _lastCount = -1;
  bool _lastBusy = false;
  bool _listening = false;
  String _speechBase = '';

  /// Stops listening once the person finishes talking, then sends.
  EndOfSpeech? _eos;
  Timer? _eosTimer;
  bool _finishing = false;
  int _speechSession = 0;
  String _spokenText = ''; // what speech last put in the box
  static const _afterSpeech = Duration(milliseconds: 1500);
  static const _beforeSpeech = Duration(seconds: 8);

  /// Messages and facts already there when the screen opened: they don't
  /// play an entrance (new ones do).
  Set<String>? _oldMessages;
  Set<String>? _oldFacts;

  String _msgKey(ChatMessage m) => m.id?.toString() ?? '${m.role}:${m.createdAt}:${m.text.hashCode}';
  String _factKey(ProfileFact f) => f.id?.toString() ?? f.text;

  @override
  void initState() {
    super.initState();
    _input.addListener(_onInput);
    final ask = widget.initialAsk?.trim();
    if (ask != null && ask.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) context.read<AppState>().sendChat(ask);
      });
    }
  }

  void _onInput() => setState(() {});

  @override
  void dispose() {
    _input.removeListener(_onInput);
    _input.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    _eosTimer?.cancel();
    if (_listening) _speech.cancel();
    if (_speech.statusListener == _onSpeechStatus) _speech.statusListener = null;
    if (_speech.errorListener == _onSpeechError) _speech.errorListener = null;
    super.dispose();
  }

  // ------------------------------------------------------------ scrolling

  void _scrollToEnd({bool animate = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !_scroll.hasClients) return;
      final pos = _scroll.position;
      if (animate) {
        await _scroll.animateTo(pos.maxScrollExtent, duration: const Duration(milliseconds: 280), curve: Curves.easeOut);
      } else {
        _scroll.jumpTo(pos.maxScrollExtent);
      }
      // Lazy lists can grow their extent once the end is laid out.
      if (mounted && _scroll.hasClients && _scroll.position.pixels < _scroll.position.maxScrollExtent - 1) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  // ------------------------------------------------------------ sending

  Future<void> _send([String? text]) async {
    final t = (text ?? _input.text).trim();
    final s = context.read<AppState>();
    if (t.isEmpty || s.chatBusy) return;
    if (_listening) await _stopListening();
    if (text == null) _input.clear();
    await s.sendChat(t);
  }

  // ------------------------------------------------------------ voice typing
  // Recognised words go into the text box live, as you talk. When you stop
  // talking (1.5 s with no new words) listening ends and the message is sent,
  // hands-free. Tapping the mic to stop yourself does NOT send, so a misheard
  // word can be fixed first.

  void _onSpeechStatus(String status) {
    if (!mounted) return;
    if (status == SpeechToText.doneStatus || status == SpeechToText.notListeningStatus) {
      // The phone ended it (pause or time limit): send if words were heard.
      if (_eos?.heard ?? false) {
        _finishSpeaking();
      } else {
        _eosTimer?.cancel();
        _eos = null;
      }
      setState(() => _listening = false);
    }
  }

  void _onSpeechError(SpeechRecognitionError e) {
    if (!mounted) return;
    _eosTimer?.cancel();
    _eos = null; // an error never sends on its own; the words stay in the box
    setState(() => _listening = false);
    if (e.permanent && e.errorMsg != 'error_no_match' && e.errorMsg != 'error_speech_timeout') {
      showSnack(context, "Couldn't hear that. Try again.");
    }
  }

  Future<void> _toggleMic() async {
    if (_listening) {
      await _stopListening();
      return;
    }
    bool ok;
    try {
      ok = await _speech
          .initialize(onStatus: _onSpeechStatus, onError: _onSpeechError)
          .timeout(const Duration(seconds: 6), onTimeout: () => false);
      // SpeechToText is shared and initialize() keeps the first caller's
      // listeners (e.g. the Voice note screen), so set ours every time.
      _speech.statusListener = _onSpeechStatus;
      _speech.errorListener = _onSpeechError;
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    if (!ok) {
      showSnack(context, 'Voice typing is not available on this phone.');
      return;
    }
    _speechBase = _input.text.trim();
    _spokenText = _input.text;
    final session = ++_speechSession;
    _finishing = false;
    final eos = _eos = EndOfSpeech(afterSpeech: _afterSpeech, beforeSpeech: _beforeSpeech, now: DateTime.now());
    _eosTimer?.cancel();
    _eosTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (eos.shouldStop(DateTime.now())) _finishSpeaking();
    });
    setState(() => _listening = true);
    try {
      await _speech.listen(
        onResult: (r) {
          if (!mounted || session != _speechSession) return;
          final words = r.recognizedWords.trim();
          eos.onWords(words, DateTime.now());
          // The person edited the box while talking: leave their text alone.
          if (_input.text == _spokenText) {
            final text = [_speechBase, words].where((p) => p.isNotEmpty).join(' ');
            _input.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
            _spokenText = text;
          }
          if (r.finalResult && words.isNotEmpty && _eos == eos) _finishSpeaking();
        },
        listenOptions: SpeechListenOptions(
          partialResults: true,
          cancelOnError: true,
          listenFor: const Duration(seconds: 45),
          // Backstop only; EndOfSpeech normally ends it much sooner.
          pauseFor: const Duration(seconds: 10),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      _eosTimer?.cancel();
      setState(() => _listening = false);
      showSnack(context, 'Voice typing is not available on this phone.');
    }
  }

  Future<void> _stopListening() async {
    _eosTimer?.cancel();
    _eos = null;
    try {
      await _speech.stop();
    } catch (_) {}
    if (mounted) setState(() => _listening = false);
  }

  /// The person stopped talking: stop listening and send what they said.
  Future<void> _finishSpeaking() async {
    if (_finishing || _eos == null) return;
    _finishing = true;
    final eos = _eos;
    _eosTimer?.cancel();
    try {
      await _speech.stop();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _listening = false);
    // The final result can land just after stop().
    await Future<void>.delayed(const Duration(milliseconds: 400));
    if (!mounted || _eos != eos) return;
    _eos = null;
    final typedOver = _input.text != _spokenText;
    if (eos != null && eos.heard && !typedOver && _input.text.trim().isNotEmpty) await _send();
  }

  // ------------------------------------------------------------ actions

  Future<void> _apply(ChatMessage msg, int? index) async {
    if (_applying.contains(msg.id)) return;
    setState(() => _applying.add(msg.id));
    final s = context.read<AppState>();
    String result;
    try {
      result = await s.applyAction(msg, index);
    } catch (_) {
      result = 'Something went wrong. Try again.';
    }
    if (!mounted) return;
    setState(() => _applying.remove(msg.id));
    showSnack(context, result);
  }

  Future<void> _dismiss(ChatMessage msg) => context.read<AppState>().dismissActions(msg);

  Future<void> _confirmClear() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Clear chat?', style: AppText.cardTitle),
        content: const Text('All messages go away. What Nudge knows about you stays.', style: AppText.bodySmall),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear', style: TextStyle(color: AppColors.red, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
    if (yes == true && mounted) await context.read<AppState>().clearChat();
  }

  Future<void> _editFact({ProfileFact? fact}) async {
    final s = context.read<AppState>();
    final res = await showModalBottomSheet<_FactResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _FactSheet(fact: fact),
    );
    if (res == null || !mounted) return;
    if (res.delete && fact != null) {
      await s.deleteFact(fact);
      if (mounted) showSnack(context, 'Removed');
    } else if (res.text.trim().isNotEmpty) {
      if (fact == null) {
        await s.addFact(res.text);
      } else if (res.text.trim() != fact.text) {
        await s.editFact(fact, res.text);
      }
    }
  }

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    if (s.chat.length != _lastCount || s.chatBusy != _lastBusy) {
      final first = _lastCount < 0;
      _lastCount = s.chat.length;
      _lastBusy = s.chatBusy;
      _scrollToEnd(animate: !first);
    }

    final width = MediaQuery.sizeOf(context).width;
    final nudgeMax = (width - 32) * 0.86;
    final userMax = (width - 32) * 0.78;

    final old = _oldMessages ??= {for (final m in s.chat) _msgKey(m)};
    _oldFacts ??= {for (final f in s.facts) _factKey(f)};

    final children = <Widget>[
      KeyedSubtree(key: const ValueKey('facts'), child: _factsCard(s).entrance(context)),
      if (s.chat.isEmpty) ...[
        _bubbleIn(_NudgeBubble(maxWidth: nudgeMax, child: _RichText(_introText(s.name))), 'intro',
            fromRight: false, fresh: true, delay: 120),
        if (!s.aiReady) KeyedSubtree(key: const ValueKey('setup'), child: _setupCard().entrance(context, index: 4)),
      ],
      for (final m in s.chat)
        m.role == 'user'
            ? _bubbleIn(_UserBubble(text: m.text, maxWidth: userMax), 'm:${_msgKey(m)}',
                fromRight: true, fresh: !old.contains(_msgKey(m)))
            : _bubbleIn(
                _NudgeBubble(
                  maxWidth: nudgeMax,
                  fullWidth: _hasPlan(m),
                  child: _nudgeContent(s, m),
                ),
                'm:${_msgKey(m)}',
                fromRight: false,
                fresh: !old.contains(_msgKey(m))),
      if (s.chatBusy)
        _bubbleIn(const _NudgeBubble(maxWidth: 90, child: _TypingDots()), 'typing', fromRight: false, fresh: true),
    ];

    return Scaffold(
      backgroundColor: AppColors.background,
      resizeToAvoidBottomInset: true,
      body: Column(
        children: [
          _header(s),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => FocusScope.of(context).unfocus(),
              child: ListView.separated(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                itemCount: children.length,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (_, i) => children[i],
              ),
            ),
          ),
          _composer(s),
        ],
      ),
    );
  }

  /// Bubble entrance: fades and grows from its tail corner, sliding in from
  /// its side. Bubbles that were already there just show.
  Widget _bubbleIn(Widget bubble, String key, {required bool fromRight, required bool fresh, int delay = 0}) {
    if (reduceMotion(context)) return KeyedSubtree(key: ValueKey(key), child: bubble);
    return bubble
        .animate(key: ValueKey(key), value: fresh ? null : 1, delay: delay.ms)
        .fadeIn(duration: 240.ms, curve: Curves.easeOut)
        .scaleXY(
            begin: 0.86,
            end: 1,
            alignment: fromRight ? Alignment.bottomRight : Alignment.bottomLeft,
            duration: 420.ms,
            curve: Motion.emphasized)
        .slideX(begin: fromRight ? 0.06 : -0.06, end: 0, duration: 420.ms, curve: Motion.emphasized);
  }

  // ------------------------------------------------------------ header

  Widget _header(AppState s) {
    final top = MediaQuery.paddingOf(context).top;
    return Container(
      padding: EdgeInsets.fromLTRB(20, top + 14, 8, 12),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
      ),
      child: Row(children: [
        SquareIconButton(
          icon: LucideIcons.chevronLeft,
          size: 40,
          background: AppColors.background,
          tooltip: 'Back',
          onTap: () => Navigator.maybePop(context),
        ),
        const SizedBox(width: 12),
        const Sheen(
          borderRadius: BorderRadius.all(Radius.circular(14)),
          period: Duration(milliseconds: 3600),
          child: IconBox(
            icon: LucideIcons.sparkles,
            size: 44,
            iconSize: 22,
            radius: 14,
            color: Colors.white,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [AppColors.primary, Color(0xFFD9A0E8)],
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            const Text('Nudge', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.text)),
            AnimatedSwitcher(
              duration: reduceMotion(context) ? Duration.zero : Motion.medium,
              layoutBuilder: (current, previous) =>
                  Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
              child: s.aiReady
                  ? KeyedSubtree(
                      key: const ValueKey('online'),
                      child: _statusLine(AppColors.green, 'Learns how you work', _onlineText))
                  : Semantics(
                key: const ValueKey('offline'),
                button: true,
                label: 'Offline mode. Add a free key in Settings',
                excludeSemantics: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => openSettings(context),
                  child: _statusLine(_amber, 'Offline mode · add a free key', AppColors.streakOrange),
                ),
              ),
            ),
          ]),
        ),
        PopupMenuButton<String>(
          tooltip: 'More options',
          icon: const Icon(LucideIcons.ellipsisVertical, size: 20, color: AppColors.text),
          color: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          onSelected: (v) {
            if (v == 'clear') _confirmClear();
            if (v == 'settings') openSettings(context);
          },
          itemBuilder: (_) => [
            PopupMenuItem(
              value: 'clear',
              enabled: s.chat.isNotEmpty,
              child: const Row(children: [
                Icon(LucideIcons.trash2, size: 18, color: AppColors.muted),
                SizedBox(width: 10),
                Text('Clear chat', style: AppText.body),
              ]),
            ),
            const PopupMenuItem(
              value: 'settings',
              child: Row(children: [
                Icon(LucideIcons.settings, size: 18, color: AppColors.muted),
                SizedBox(width: 10),
                Text('Settings', style: AppText.body),
              ]),
            ),
          ],
        ),
      ]),
    );
  }

  Widget _statusLine(Color dot, String text, Color color) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 6, height: 6, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
          const SizedBox(width: 5),
          Flexible(
            child: Text(text,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: color)),
          ),
        ]),
      );

  // ------------------------------------------------------------ facts card

  Widget _factsCard(AppState s) {
    return AppCard(
      radius: 18,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('WHAT NUDGE KNOWS ABOUT YOU', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.muted, letterSpacing: 0.44)),
        const SizedBox(height: 8),
        if (s.facts.isEmpty) ...[
          const Text('Nudge learns from your history each day. You can also add facts.',
              style: TextStyle(fontSize: 12, height: 1.45, color: AppColors.muted)),
          const SizedBox(height: 8),
        ],
        AnimatedSize(
          duration: reduceMotion(context) ? Duration.zero : Motion.medium,
          curve: Motion.emphasized,
          alignment: Alignment.topLeft,
          child: Wrap(spacing: 6, runSpacing: 6, children: [
            for (var i = 0; i < s.facts.length; i++) _chipIn(_factChip(s.facts[i], i), s.facts[i], i),
            _chipIn(_addChip(), null, s.facts.length),
          ]),
        ),
      ]),
    );
  }

  /// Chips there on open enter one after another; a newly added fact pops in.
  Widget _chipIn(Widget chip, ProfileFact? f, int i) {
    final key = ValueKey(f == null ? 'fact:add' : 'fact:${_factKey(f)}');
    if (reduceMotion(context)) return KeyedSubtree(key: key, child: chip);
    final fresh = f != null && !(_oldFacts?.contains(_factKey(f)) ?? true);
    return chip
        .animate(key: key, delay: fresh ? Duration.zero : (160 + 40 * i.clamp(0, 10)).ms)
        .fadeIn(duration: 220.ms)
        .scaleXY(begin: fresh ? 0.3 : 0.7, end: 1, duration: fresh ? 620.ms : 420.ms, curve: fresh ? Motion.spring : Curves.easeOutBack);
  }

  Widget _factChip(ProfileFact f, int i) {
    final (bg, fg) = _factColors[i % _factColors.length];
    return Semantics(
      button: true,
      label: '${f.text}. Tap to edit',
      excludeSemantics: true,
      child: _PressScale(
        scale: 0.92,
        child: Material(
          color: bg,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => _editFact(fact: f),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Text(f.text, style: TextStyle(fontSize: 11, color: fg)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _addChip() => Semantics(
        button: true,
        label: 'Add a fact',
        excludeSemantics: true,
        child: _PressScale(
        scale: 0.92,
        child: Material(
          color: Colors.white,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8), side: const BorderSide(color: _outline, width: 1.2)),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => _editFact(),
            child: const Padding(
              padding: EdgeInsets.fromLTRB(6, 3, 8, 3),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(LucideIcons.plus, size: 13, color: _linkInk),
                SizedBox(width: 2),
                Text('Add', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: _linkInk)),
              ]),
            ),
          ),
        ),
        ),
      );

  // ------------------------------------------------------------ empty chat

  String _introText(String name) {
    final hi = name.isEmpty ? 'Hi!' : 'Hi $name!';
    return "$hi I'm Nudge. I can help you:\n"
        '• **Plan a day** or a week\n'
        '• **Explain your streaks** and why one broke\n'
        '• **Clear overdue** tasks\n'
        '• **Move tasks** to times that suit you\n\n'
        'I only change things when you tap a button.';
  }

  Widget _setupCard() => AppCard(
        radius: 18,
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Row(children: [
            IconBox(icon: LucideIcons.key, size: 36, iconSize: 18, background: AppColors.softPurple, color: AppColors.primary),
            SizedBox(width: 12),
            Expanded(child: Text('Nudge needs a free AI key', style: AppText.cardTitle)),
          ]),
          const SizedBox(height: 8),
          const Text(
            'Pick a free AI service and paste its key. No card needed. Until then, voice notes still become tasks and tips come from your stats.',
            style: TextStyle(fontSize: 12.5, height: 1.5, color: AppColors.textBody),
          ),
          const SizedBox(height: 14),
          GradientButton(label: 'Set up (free)', height: 44, radius: 14, onPressed: () => openSettings(context)),
        ]),
      );

  // ------------------------------------------------------------ Nudge message + actions

  bool _hasPlan(ChatMessage m) =>
      actionsFromJson(m.actionsJson).where((a) => a.isCreate && a.state != ActionState.dismissed).length >= 2;

  Widget _nudgeContent(AppState s, ChatMessage m) {
    final acts = actionsFromJson(m.actionsJson);
    if (acts.isEmpty) return _RichText(m.text);

    final today = s.today;
    final busy = _applying.contains(m.id);
    final creates = [for (var i = 0; i < acts.length; i++) if (acts[i].isCreate) i];
    final liveCreates = creates.where((i) => acts[i].state != ActionState.dismissed).toList();
    final planMode = liveCreates.length >= 2;
    final others = [for (var i = 0; i < acts.length; i++) if (!planMode || !acts[i].isCreate) i];

    final pendingOthers = others.where((i) => acts[i].state == ActionState.pending).toList();
    final appliedOthers = others.where((i) => acts[i].state == ActionState.applied).toList();
    final anyPending = acts.any((a) => a.state == ActionState.pending);
    final anyDismissed = acts.any((a) => a.state == ActionState.dismissed);
    final showKeep = pendingOthers.any((i) => acts[i].type != 'add_profile_fact');

    final parts = <Widget>[_RichText(m.text)];

    if (planMode) {
      parts.add(_planCard(m, acts, liveCreates, today, busy));
    }

    if (pendingOthers.isNotEmpty) {
      final buttons = <Widget>[
        for (var k = 0; k < pendingOthers.length; k++)
          _ActionButton(
            label: acts[pendingOthers[k]].label,
            filled: k == 0,
            onTap: busy ? null : () => _apply(m, pendingOthers[k]),
          ),
        if (showKeep) _ActionButton(label: 'Keep as is', filled: false, onTap: busy ? null : () => _dismiss(m)),
      ];
      parts.add(const SizedBox(height: 10));
      if (buttons.length <= 2) {
        parts.add(Row(children: [
          for (var k = 0; k < buttons.length; k++) ...[
            if (k > 0) const SizedBox(width: 8),
            Expanded(child: buttons[k]),
          ],
        ]));
      } else {
        parts.add(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var k = 0; k < buttons.length; k++) ...[
            if (k > 0) const SizedBox(height: 8),
            buttons[k],
          ],
        ]));
      }
    }

    if (appliedOthers.isNotEmpty) {
      parts.add(const SizedBox(height: 10));
      parts.add(_DoneRow(text: appliedOthers.map((i) => _doneText(acts[i], today)).join('\n')));
    }

    if (!anyPending && anyDismissed) {
      parts.add(const SizedBox(height: 8));
      parts.add(const Row(children: [
        Icon(LucideIcons.check, size: 14, color: AppColors.faint),
        SizedBox(width: 6),
        Text('Kept as is', style: TextStyle(fontSize: 12, color: AppColors.faint)),
      ]));
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: parts);
  }

  String _doneText(NudgeAction a, DateTime today) {
    switch (a.type) {
      case 'create_task':
      case 'create_habit':
        final d = a.draft(today);
        return 'Added "${d?.title ?? a.label}"';
      case 'add_profile_fact':
        return 'Saved: ${a.text}';
      case 'delete_task':
        return 'Done. Deleted.';
      case 'mark_done':
        return a.all ? 'Ticked off. Well done!' : 'Ticked off.';
      default:
        return 'Done: ${a.label}';
    }
  }

  Widget _planCard(ChatMessage m, List<NudgeAction> acts, List<int> idxs, DateTime today, bool busy) {
    final drafts = <int, DraftItem>{};
    for (final i in idxs) {
      final d = acts[i].draft(today);
      if (d != null) drafts[i] = d;
    }
    final sorted = drafts.keys.toList()
      ..sort((a, b) {
        final da = drafts[a]!, db = drafts[b]!;
        final c = da.date.compareTo(db.date);
        if (c != 0) return c;
        return (da.time ?? '99:99').compareTo(db.time ?? '99:99');
      });
    final dates = {for (final d in drafts.values) dateKey(d.date)};
    final oneDay = dates.length == 1;
    final pending = idxs.where((i) => acts[i].state == ActionState.pending).length;

    String target = '';
    if (oneDay && drafts.isNotEmpty) {
      final d = drafts.values.first.date;
      if (sameDay(d, today)) {
        target = ' to today';
      } else if (sameDay(d, addDays(today, 1))) {
        target = ' to tomorrow';
      } else if (d.difference(today).inDays < 7 && !d.isBefore(today)) {
        target = ' to ${_weekdayLong[d.weekday - 1]}';
      } else {
        target = ' to ${shortDate(d)}';
      }
    }

    final rows = <Widget>[];
    String? lastDate;
    for (final i in sorted) {
      final d = drafts[i]!;
      final key = dateKey(d.date);
      if (key != lastDate) {
        rows.add(Padding(
          padding: EdgeInsets.only(top: lastDate == null ? 0 : 6, bottom: 2),
          child: Text(friendlyDate(d.date, today).toUpperCase(),
              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: AppColors.muted, letterSpacing: 0.4)),
        ));
        lastDate = key;
      }
      final applied = acts[i].state == ActionState.applied;
      rows.add(Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: 64,
          child: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(d.time == null ? 'Any time' : formatTime12(d.time!),
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: _linkInk)),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(d.title, style: const TextStyle(fontSize: 13, height: 1.4, color: _ink)),
        ),
        if (applied) ...[
          const SizedBox(width: 6),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Semantics(label: 'Added', child: const _LateCheck(size: 15, color: AppColors.green)),
          ),
        ],
      ]));
    }

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var k = 0; k < rows.length; k++) ...[if (k > 0) const SizedBox(height: 8), _rowIn(rows[k], k)],
        const SizedBox(height: 12),
        AnimatedSwitcher(
          duration: reduceMotion(context) ? Duration.zero : Motion.medium,
          switchInCurve: Motion.emphasized,
          transitionBuilder: (child, a) => FadeTransition(
            opacity: a,
            child: ScaleTransition(scale: Tween(begin: 0.94, end: 1.0).animate(a), child: child),
          ),
          child: pending > 0
              ? SizedBox(
                  key: const ValueKey('add-all'),
                  height: 38,
                  child: Builder(
                    builder: (btn) => _PressScale(
                      enabled: !busy,
                      child: Material(
                        color: AppColors.background,
                        borderRadius: BorderRadius.circular(12),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: busy
                              ? null
                              : () {
                                  burstFrom(btn);
                                  _apply(m, null);
                                },
                          child: Center(
                            child: busy
                                ? const SizedBox(
                                    width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: _linkInk))
                                : Text('Add all$target',
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _linkInk)),
                          ),
                        ),
                      ),
                    ),
                  ),
                )
              : _DoneRow(key: const ValueKey('added'), text: 'Added$target'),
        ),
      ]),
    );
  }

  Widget _rowIn(Widget row, int k) {
    if (reduceMotion(context)) return row;
    return row
        .animate(delay: (80 + 60 * k.clamp(0, 10)).ms)
        .fadeIn(duration: 280.ms)
        .slideX(begin: 0.08, end: 0, duration: 420.ms, curve: Motion.emphasized);
  }

  // ------------------------------------------------------------ composer

  Widget _composer(AppState s) {
    final hasText = _input.text.trim().isNotEmpty;
    final canSend = hasText && !s.chatBusy;
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [BoxShadow(color: Color(0x143C3C78), blurRadius: 24, offset: Offset(0, -6))],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
              height: 32,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _quickAsks.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, i) {
                  final chip = _QuickChip(
                    label: _quickAsks[i],
                    onTap: s.chatBusy ? null : () => _send(_quickAsks[i]),
                  );
                  if (reduceMotion(context)) return chip;
                  return chip
                      .animate(delay: (220 + 70 * i).ms)
                      .fadeIn(duration: 320.ms)
                      .slideX(begin: 0.8, end: 0, duration: 560.ms, curve: Motion.emphasized);
                },
              ),
            ),
            const SizedBox(height: 10),
            if (_listening)
              _listeningIn(const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Row(children: [
                  _PulseDot(),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text("Listening… I'll send when you stop talking",
                        style: TextStyle(fontSize: 12, color: AppColors.pink, fontWeight: FontWeight.w500)),
                  ),
                ]),
              )),
            Row(children: [
              Expanded(
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  decoration: BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.circular(16)),
                  padding: const EdgeInsets.only(left: 16, right: 4),
                  child: Row(children: [
                    Expanded(
                      child: TextField(
                        controller: _input,
                        focusNode: _inputFocus,
                        minLines: 1,
                        maxLines: 4,
                        textCapitalization: TextCapitalization.sentences,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _send(),
                        onTap: () => _scrollToEnd(),
                        style: const TextStyle(fontSize: 14, color: AppColors.text),
                        decoration: const InputDecoration(
                          isDense: true,
                          border: InputBorder.none,
                          hintText: 'Ask Nudge anything…',
                          hintStyle: TextStyle(fontSize: 14, color: AppColors.muted),
                          contentPadding: EdgeInsets.symmetric(vertical: 14),
                        ),
                      ),
                    ),
                    AnimatedSwitcher(
                      duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 240),
                      switchInCurve: Curves.easeOutBack,
                      transitionBuilder: (child, a) => ScaleTransition(
                        scale: a,
                        child: RotationTransition(turns: Tween(begin: -0.12, end: 0.0).animate(a), child: child),
                      ),
                      child: hasText
                          ? IconButton(
                              key: const ValueKey('send'),
                              tooltip: 'Send',
                              onPressed: canSend ? () => _send() : null,
                              icon: Icon(LucideIcons.sendHorizontal,
                                  size: 20, color: canSend ? AppColors.primary : AppColors.faint),
                            )
                          : const SizedBox.shrink(key: ValueKey('no-send')),
                    ),
                  ]),
                ),
              ),
              const SizedBox(width: 8),
              Semantics(
                button: true,
                label: _listening ? 'Stop listening' : 'Speak to Nudge',
                excludeSemantics: true,
                child: PulseGlow(
                  size: 48,
                  color: AppColors.pink,
                  active: _listening,
                  child: _PressScale(
                    scale: 0.9,
                    child: Material(
                      color: AppColors.pink,
                      borderRadius: BorderRadius.circular(16),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: _toggleMic,
                        child: SizedBox(
                          width: 48,
                          height: 48,
                          child: AnimatedSwitcher(
                            duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 280),
                            switchInCurve: Curves.easeOutBack,
                            transitionBuilder: (child, a) => RotationTransition(
                              turns: Tween(begin: -0.2, end: 0.0).animate(a),
                              child: ScaleTransition(scale: a, child: child),
                            ),
                            child: Icon(_listening ? LucideIcons.square : LucideIcons.mic,
                                key: ValueKey(_listening), size: 20, color: Colors.white),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _listeningIn(Widget row) {
    if (reduceMotion(context)) return row;
    return row.animate().fadeIn(duration: 220.ms).slideY(begin: 0.4, end: 0, duration: 320.ms, curve: Motion.emphasized);
  }
}

// ---------------------------------------------------------------- bubbles

class _UserBubble extends StatelessWidget {
  final String text;
  final double maxWidth;
  const _UserBubble({required this.text, required this.maxWidth});

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerRight,
        child: Container(
          constraints: BoxConstraints(maxWidth: maxWidth),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: const BoxDecoration(
            gradient: AppGradients.button,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(18),
              topRight: Radius.circular(18),
              bottomLeft: Radius.circular(18),
              bottomRight: Radius.circular(6),
            ),
          ),
          child: Text(text, style: const TextStyle(fontSize: 13, height: 1.5, color: Colors.white)),
        ),
      );
}

class _NudgeBubble extends StatelessWidget {
  final Widget child;
  final double maxWidth;
  final bool fullWidth;
  const _NudgeBubble({required this.child, required this.maxWidth, this.fullWidth = false});

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: Container(
          width: fullWidth ? maxWidth : null,
          constraints: BoxConstraints(maxWidth: maxWidth),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(18),
              topRight: Radius.circular(18),
              bottomLeft: Radius.circular(6),
              bottomRight: Radius.circular(18),
            ),
          ),
          child: child,
        ),
      );
}

/// Nudge text with **bold** parts and line breaks.
class _RichText extends StatelessWidget {
  final String text;
  const _RichText(this.text);

  @override
  Widget build(BuildContext context) {
    final parts = text.trim().split('**');
    // An even count of parts means the last ** has no partner: keep it as text.
    final unpairedLast = parts.length.isEven;
    final spans = <TextSpan>[];
    for (var i = 0; i < parts.length; i++) {
      if (parts[i].isEmpty) continue;
      final stray = unpairedLast && i == parts.length - 1;
      final bold = i.isOdd && !stray;
      spans.add(TextSpan(
        text: stray ? '**${parts[i]}' : parts[i],
        style: bold ? const TextStyle(fontWeight: FontWeight.w600, color: AppColors.text) : null,
      ));
    }
    return Text.rich(
      TextSpan(children: spans),
      style: const TextStyle(fontSize: 13, height: 1.55, color: _ink),
    );
  }
}

class _DoneRow extends StatelessWidget {
  final String text;
  const _DoneRow({super.key, required this.text});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(color: AppColors.softGreen, borderRadius: BorderRadius.circular(12)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const _LateCheck(size: 16, color: AppColors.softGreenText),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: const TextStyle(fontSize: 12, height: 1.4, fontWeight: FontWeight.w500, color: AppColors.softGreenText)),
          ),
        ]),
      );
}

class _ActionButton extends StatelessWidget {
  final String label;
  final bool filled;
  final VoidCallback? onTap;
  const _ActionButton({required this.label, required this.filled, this.onTap});

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(12);
    return Opacity(
      opacity: onTap == null ? 0.6 : 1,
      child: _PressScale(
        enabled: onTap != null,
        child: Container(
        constraints: const BoxConstraints(minHeight: 38),
        decoration: BoxDecoration(
          gradient: filled ? AppGradients.button : null,
          color: filled ? null : Colors.white,
          borderRadius: radius,
          border: filled ? null : Border.all(color: _outline, width: 1.5),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: radius,
            onTap: onTap == null
                ? null
                : () {
                    if (filled) burstFrom(context);
                    onTap!();
                  },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Center(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: filled ? FontWeight.w600 : FontWeight.w500,
                    color: filled ? Colors.white : _linkInk,
                  ),
                ),
              ),
            ),
          ),
        ),
        ),
      ),
    );
  }
}

class _QuickChip extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  const _QuickChip({required this.label, this.onTap});

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
        duration: reduceMotion(context) ? Duration.zero : Motion.fast,
        opacity: onTap == null ? 0.5 : 1,
        child: Semantics(
          button: true,
          enabled: onTap != null,
          child: Pressable(
            scale: 0.93,
            haptic: true,
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: _outline, width: 1.5),
              ),
              child: Center(child: Text(label, style: const TextStyle(fontSize: 12, color: _linkInk))),
            ),
          ),
        ),
      );
}

/// Three bouncing dots while Nudge is thinking.
class _TypingDots extends StatefulWidget {
  const _TypingDots();
  @override
  State<_TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<_TypingDots> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (reduceMotion(context)) {
      _c.stop();
      _c.value = 0.1;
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
  Widget build(BuildContext context) => Semantics(
        label: 'Nudge is typing',
        child: SizedBox(
          height: 20,
          width: 40,
          child: AnimatedBuilder(
            animation: _c,
            builder: (_, _) => Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (var i = 0; i < 3; i++)
                  Builder(builder: (_) {
                    final t = (_c.value - i * 0.18) % 1.0;
                    final wave = t < 0.5 ? math.sin(t * 2 * math.pi) : 0.0;
                    return Transform.translate(
                      offset: Offset(0, -4 * wave),
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: Color.lerp(AppColors.primaryLight, AppColors.primary, wave.clamp(0.0, 1.0)),
                          shape: BoxShape.circle,
                        ),
                      ),
                    );
                  }),
              ],
            ),
          ),
        ),
      );
}

/// Small pulsing pink dot shown while listening.
class _PulseDot extends StatefulWidget {
  const _PulseDot();
  @override
  State<_PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<_PulseDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (reduceMotion(context)) {
      _c.stop();
      _c.value = 1;
    } else if (!_c.isAnimating) {
      _c.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: Tween(begin: 0.35, end: 1.0).animate(_c),
        child: Container(width: 8, height: 8, decoration: const BoxDecoration(color: AppColors.pink, shape: BoxShape.circle)),
      );
}

/// Check that draws itself right after it appears.
class _LateCheck extends StatefulWidget {
  final double size;
  final Color color;
  const _LateCheck({required this.size, required this.color});

  @override
  State<_LateCheck> createState() => _LateCheckState();
}

class _LateCheckState extends State<_LateCheck> {
  bool _on = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _on = true);
    });
  }

  @override
  Widget build(BuildContext context) => DrawnCheck(
        visible: _on,
        size: widget.size,
        color: widget.color,
        stroke: 2.2,
        duration: const Duration(milliseconds: 420),
      );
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

// ---------------------------------------------------------------- fact sheet

class _FactResult {
  final String text;
  final bool delete;
  const _FactResult(this.text, {this.delete = false});
}

class _FactSheet extends StatefulWidget {
  final ProfileFact? fact;
  const _FactSheet({this.fact});
  @override
  State<_FactSheet> createState() => _FactSheetState();
}

class _FactSheetState extends State<_FactSheet> {
  late final _ctrl = TextEditingController(text: widget.fact?.text ?? '');

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_changed);
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    _ctrl.removeListener(_changed);
    _ctrl.dispose();
    super.dispose();
  }

  String get _sourceNote => switch (widget.fact?.source) {
        FactSource.auto => 'Learned from your history.',
        FactSource.chat => 'Saved from a chat with Nudge.',
        FactSource.user => 'Added by you.',
        null => 'For example: "I go to the gym Mon, Wed, Fri".',
      };

  void _save() {
    final t = _ctrl.text.trim();
    if (t.isEmpty) return;
    Navigator.pop(context, _FactResult(t));
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.fact != null;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(
              child: Container(
                  width: 36, height: 4, decoration: BoxDecoration(color: AppColors.divider, borderRadius: BorderRadius.circular(2))),
            ),
            const SizedBox(height: 16),
            Text(editing ? 'Edit fact' : 'Add a fact', style: AppText.sectionTitle),
            const SizedBox(height: 4),
            Text(_sourceNote, style: AppText.label),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.circular(16)),
              child: TextField(
                controller: _ctrl,
                autofocus: true,
                maxLength: 120,
                minLines: 1,
                maxLines: 3,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _save(),
                style: const TextStyle(fontSize: 15, color: AppColors.text),
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  counterText: '',
                  hintText: 'Something Nudge should know',
                  hintStyle: TextStyle(fontSize: 15, color: AppColors.muted),
                  contentPadding: EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(children: [
              if (editing) ...[
                Expanded(
                  child: SizedBox(
                    height: 48,
                    child: OutlinedButton.icon(
                      onPressed: () => Navigator.pop(context, const _FactResult('', delete: true)),
                      icon: const Icon(LucideIcons.trash2, size: 18),
                      label: const Text('Delete'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.red,
                        side: const BorderSide(color: Color(0xFFF5C6D2), width: 1.5),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: GradientButton(
                  label: editing ? 'Save' : 'Add',
                  height: 48,
                  radius: 14,
                  onPressed: _ctrl.text.trim().isEmpty ? null : _save,
                ),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}
