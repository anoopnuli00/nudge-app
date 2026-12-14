import 'dart:async';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../audio/clip_recorder.dart';
import '../theme/app_theme.dart';
import 'motion.dart';

/// Static wave shape (heights out of 22) from the New task design.
const _waveShape = <double>[6, 14, 20, 10, 16, 8, 18, 12, 6, 16, 10, 20, 12, 6, 14, 8, 4, 10, 6];

/// Voice clip row: play/pause, wave, length, optional remove (x) and a mic
/// button to record. While [recording] it shows a red dot and a timer.
class ClipPlayer extends StatefulWidget {
  final String? path;
  final bool recording;
  final Duration recordingElapsed;

  /// Starts or stops recording. Null hides the mic button.
  final VoidCallback? onRecord;

  /// Removes the clip. Null hides the remove button.
  final VoidCallback? onRemove;
  final String emptyHint;

  const ClipPlayer({
    super.key,
    this.path,
    this.recording = false,
    this.recordingElapsed = Duration.zero,
    this.onRecord,
    this.onRemove,
    this.emptyHint = 'Record a voice clip',
  });

  @override
  State<ClipPlayer> createState() => _ClipPlayerState();
}

class _ClipPlayerState extends State<ClipPlayer> {
  final AudioPlayer _player = AudioPlayer();
  final List<StreamSubscription<dynamic>> _subs = [];
  Duration? _length;
  Duration _position = Duration.zero;
  bool _playing = false;
  bool _broken = false;
  int _loadId = 0;

  @override
  void initState() {
    super.initState();
    _subs.add(_player.playerStateStream.listen((s) {
      if (s.processingState == ProcessingState.completed) {
        _player.pause();
        _player.seek(Duration.zero);
      }
      final playing = s.playing && s.processingState != ProcessingState.completed;
      if (mounted && playing != _playing) setState(() => _playing = playing);
    }, onError: (_) {}));
    _subs.add(_player.positionStream.listen((d) {
      if (mounted && _playing) setState(() => _position = d);
    }, onError: (_) {}));
    _load(initial: true);
  }

  @override
  void didUpdateWidget(ClipPlayer old) {
    super.didUpdateWidget(old);
    if (widget.recording && !old.recording) _player.stop();
    if (widget.path != old.path) _load();
  }

  Future<void> _load({bool initial = false}) async {
    final id = ++_loadId;
    final path = widget.path;
    _length = null;
    _position = Duration.zero;
    _broken = false;
    if (!initial && mounted) setState(() {});
    try {
      await _player.stop();
    } catch (_) {}
    if (path == null) return;
    try {
      final d = await _player.setFilePath(path);
      if (!mounted || id != _loadId) return;
      setState(() => _length = d);
    } catch (_) {
      if (!mounted || id != _loadId) return;
      setState(() => _broken = true);
    }
  }

  Future<void> _toggle() async {
    if (_broken || widget.path == null) return;
    try {
      if (_playing) {
        await _player.pause();
      } else {
        if (_player.processingState == ProcessingState.idle) await _load();
        // play() completes only when playback stops, so don't await it.
        unawaited(_player.play());
      }
    } catch (_) {
      if (mounted) setState(() => _broken = true);
    }
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasClip = widget.path != null;
    final still = reduceMotion(context);
    final children = <Widget>[];
    final String mode;
    if (widget.recording) {
      mode = 'rec';
      const dot = SizedBox(
        width: 8,
        height: 8,
        child: DecoratedBox(decoration: BoxDecoration(color: AppColors.red, shape: BoxShape.circle)),
      );
      children.addAll([
        const SizedBox(width: 4),
        still
            ? dot
            : dot
                .animate(onPlay: (c) => c.repeat(reverse: true))
                .scaleXY(begin: 1, end: 1.35, duration: 620.ms, curve: Curves.easeInOut)
                .fade(begin: 1, end: 0.45, duration: 620.ms),
        const SizedBox(width: 8),
        Expanded(
          child: Text('Recording · ${formatClipLength(widget.recordingElapsed)}',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: AppColors.red)),
        ),
      ]);
    } else if (hasClip) {
      mode = 'clip';
      final len = _length;
      final progress = len == null || len.inMilliseconds == 0
          ? 0.0
          : (_position.inMilliseconds / len.inMilliseconds).clamp(0.0, 1.0);
      children.addAll([
        _SquareButton(
          label: _playing ? 'Pause voice clip' : 'Play voice clip',
          background: _broken ? AppColors.disabled : AppColors.primary,
          color: Colors.white,
          icon: _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          still: still,
          iconSize: 18,
          onTap: _broken ? null : _toggle,
        ),
        const SizedBox(width: 10),
        Expanded(child: _broken ? const Text('Clip not found', style: AppText.tiny) : _StaticWave(progress: progress)),
        const SizedBox(width: 8),
        Text(len == null ? '' : formatClipLength(len), style: AppText.tiny),
        if (widget.onRemove != null) ...[
          const SizedBox(width: 2),
          Semantics(
            button: true,
            label: 'Remove voice clip',
            child: InkResponse(
              onTap: widget.onRemove,
              radius: 18,
              child: const SizedBox(
                  width: 28, height: 32, child: Icon(LucideIcons.x, size: 14, color: AppColors.muted)),
            ),
          ),
        ],
      ]);
    } else {
      mode = 'empty';
      children.addAll([
        const SizedBox(width: 4),
        const Icon(LucideIcons.audioLines, size: 16, color: AppColors.faint),
        const SizedBox(width: 8),
        Expanded(child: Text(widget.emptyHint, style: AppText.label)),
      ]);
    }
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        Expanded(
          child: AnimatedSwitcher(
            duration: still ? Duration.zero : const Duration(milliseconds: 260),
            switchInCurve: Curves.easeOut,
            layoutBuilder: (current, previous) =>
                Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
            transitionBuilder: (child, a) => FadeTransition(
              opacity: a,
              child: SlideTransition(
                position: Tween(begin: const Offset(0, 0.25), end: Offset.zero).animate(a),
                child: child,
              ),
            ),
            child: Row(key: ValueKey(mode), children: children),
          ),
        ),
        if (widget.onRecord != null) ...[
          const SizedBox(width: 8),
          PulseGlow(
            size: 32,
            color: AppColors.pink,
            active: widget.recording,
            child: _SquareButton(
              label: widget.recording ? 'Stop recording' : (hasClip ? 'Record a new voice clip' : 'Record voice clip'),
              background: widget.recording ? AppColors.pink : AppColors.softPink,
              color: widget.recording ? Colors.white : AppColors.red,
              icon: widget.recording ? LucideIcons.square : LucideIcons.mic,
              iconSize: widget.recording ? 14 : 16,
              still: still,
              onTap: widget.onRecord,
            ),
          ),
        ],
      ]),
    );
  }
}

class _SquareButton extends StatelessWidget {
  final String label;
  final Color background;
  final Color color;
  final IconData icon;
  final double iconSize;
  final bool still;
  final VoidCallback? onTap;
  const _SquareButton({
    required this.label,
    required this.background,
    required this.color,
    required this.icon,
    required this.iconSize,
    this.still = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        child: Pressable(
          scale: 0.88,
          onTap: onTap,
          child: AnimatedContainer(
            duration: still ? Duration.zero : const Duration(milliseconds: 200),
            width: 32,
            height: 32,
            decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(10)),
            child: AnimatedSwitcher(
              duration: still ? Duration.zero : const Duration(milliseconds: 260),
              switchInCurve: Curves.easeOutBack,
              transitionBuilder: (child, a) => RotationTransition(
                turns: Tween(begin: -0.15, end: 0.0).animate(a),
                child: ScaleTransition(scale: a, child: child),
              ),
              child: Icon(icon, key: ValueKey(icon), size: iconSize, color: color),
            ),
          ),
        ),
      );
}

class _StaticWave extends StatelessWidget {
  final double progress;
  const _StaticWave({required this.progress});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: LayoutBuilder(builder: (context, c) {
          const bar = 3.0;
          const step = 7.0;
          final count = ((c.maxWidth + step - bar) / step).floor().clamp(0, _waveShape.length);
          return SizedBox(
            height: 22,
            child: Row(children: [
              for (var i = 0; i < count; i++) ...[
                _grow(
                  context,
                  i,
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: bar,
                    height: _waveShape[i],
                    decoration: BoxDecoration(
                      color: count > 0 && (i + 0.5) / count <= progress ? AppColors.primary : const Color(0xFFA9A3F5),
                      borderRadius: BorderRadius.circular(1.5),
                    ),
                  ),
                ),
                if (i != count - 1) const SizedBox(width: step - bar),
              ],
            ]),
          );
        }),
      );

  /// Bars rise one after another when a clip appears.
  static Widget _grow(BuildContext context, int i, Widget bar) {
    if (reduceMotion(context)) return bar;
    return bar
        .animate(delay: (22 * i).ms)
        .scaleY(begin: 0.15, end: 1, duration: 420.ms, curve: Curves.easeOutBack)
        .fadeIn(duration: 200.ms);
  }
}
