import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/motion.dart';

/// First open only: asks for the user's name.
class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});
  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  final _ctrl = TextEditingController();
  final _focus = FocusNode();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final name = _ctrl.text.trim();
    if (name.isEmpty || _saving) return;
    setState(() => _saving = true);
    final s = context.read<AppState>();
    await s.saveName(name); // MaterialApp switches to Today
    await s.reminders?.requestPermissions();
    await s.onAppOpen();
  }

  @override
  Widget build(BuildContext context) {
    final name = _ctrl.text.trim();
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, c) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(28, 16, 28, 20),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: c.maxHeight - 36),
              child: IntrinsicHeight(
                child: Column(
                  children: [
                    const SizedBox(height: 24),
                    const SizedBox(width: 240, height: 200, child: _RingsArt())
                        .animate()
                        .fadeIn(duration: reduceMotion(context) ? 0.ms : 500.ms, curve: Curves.easeOut),
                    const SizedBox(height: 36),
                    const Text('Hi there!\nWhat should we call you?',
                            textAlign: TextAlign.center,
                            style:
                                TextStyle(fontSize: 24, fontWeight: FontWeight.w600, height: 1.25, color: AppColors.text))
                        .entrance(context, index: 3),
                    const SizedBox(height: 12),
                    const Text('Your helper Nudge will use your name to plan your day and cheer your streaks.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 14, height: 1.5, color: AppColors.muted))
                        .entrance(context, index: 5),
                    const SizedBox(height: 28),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.fromLTRB(18, 12, 18, 6),
                      decoration: BoxDecoration(
                        color: AppColors.background,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: name.isNotEmpty ? AppColors.primary : Colors.transparent, width: 1.5),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('Your name', style: TextStyle(fontSize: 11, color: AppColors.muted)),
                        TextField(
                          controller: _ctrl,
                          focusNode: _focus,
                          textCapitalization: TextCapitalization.words,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _start(),
                          style: const TextStyle(fontSize: 17, color: AppColors.text),
                          decoration: const InputDecoration(
                            isDense: true,
                            border: InputBorder.none,
                            hintText: 'Type your name',
                            hintStyle: TextStyle(fontSize: 17, color: AppColors.muted),
                            contentPadding: EdgeInsets.symmetric(vertical: 6),
                          ),
                        ),
                      ]),
                    ).entrance(context, index: 7),
                    const SizedBox(height: 14),
                    // Rises and scales in when a name is typed.
                    AnimatedSlide(
                      offset: name.isEmpty ? const Offset(0, 0.5) : Offset.zero,
                      duration: reduceMotion(context) ? Duration.zero : Motion.medium,
                      curve: Motion.emphasized,
                      child: AnimatedScale(
                        scale: name.isEmpty ? 0.92 : 1,
                        duration: reduceMotion(context) ? Duration.zero : Motion.medium,
                        curve: Motion.emphasized,
                        child: AnimatedOpacity(
                          opacity: name.isEmpty ? 0 : 1,
                          duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 220),
                          child: Text('Nice to meet you, $name!',
                              style: const TextStyle(fontSize: 14, color: AppColors.primaryDark, fontWeight: FontWeight.w500)),
                        ),
                      ),
                    ),
                    const Spacer(),
                    const SizedBox(height: 24),
                    _StartButton(onPressed: name.isEmpty ? null : _start, busy: _saving).entrance(context, index: 9),
                    const SizedBox(height: 12),
                    const Text('You can change this later in Settings', style: TextStyle(fontSize: 12, color: AppColors.muted))
                        .entrance(context, index: 10),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Let's start": the gradient button with press-scale and, once enabled, a
/// soft shine sweeping across it.
class _StartButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final bool busy;
  const _StartButton({required this.onPressed, required this.busy});

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !busy;
    const radius = BorderRadius.all(Radius.circular(18));
    return Semantics(
      button: true,
      enabled: enabled,
      child: Pressable(
        onTap: enabled ? onPressed : null,
        haptic: true,
        child: Stack(children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            height: 56,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              gradient: enabled ? AppGradients.button : null,
              color: enabled ? null : AppColors.disabled,
              borderRadius: radius,
              boxShadow: enabled ? AppShadows.primary : null,
            ),
            child: busy
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                : Text("Let's start",
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: enabled ? Colors.white : AppColors.muted)),
          ),
          if (enabled)
            const Positioned.fill(
              child: IgnorePointer(
                child: Sheen(borderRadius: radius, period: Duration(milliseconds: 3200), child: SizedBox.expand()),
              ),
            ),
        ]),
      ),
    );
  }
}

/// Purple-pink rings around a gradient square with a white tick. The rings
/// sway and breathe, a light travels round them, the two dots orbit along
/// them, and the square pops in before its tick draws itself.
class _RingsArt extends StatefulWidget {
  const _RingsArt();
  @override
  State<_RingsArt> createState() => _RingsArtState();
}

class _RingsArtState extends State<_RingsArt> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 30));
  Timer? _tickTimer;
  bool _tick = false;
  bool _reduce = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduce = reduceMotion(context);
    if (_reduce) {
      _c.stop();
      _c.value = 0;
      _tickTimer?.cancel();
      _tick = true;
    } else {
      if (!_c.isAnimating) _c.repeat();
      if (!_tick) _tickTimer ??= Timer(const Duration(milliseconds: 520), () => setState(() => _tick = true));
    }
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget square = Container(
      width: 76,
      height: 76,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: AppGradients.button,
        borderRadius: BorderRadius.circular(22),
        boxShadow: AppShadows.primary,
      ),
      child: DrawnCheck(visible: _tick, size: 40, stroke: 1.4, duration: const Duration(milliseconds: 460)),
    );
    if (!_reduce) {
      square = square.animate().scaleXY(begin: 0.2, end: 1, delay: 120.ms, duration: 800.ms, curve: Motion.spring).fadeIn(
            duration: 200.ms,
          );
    }
    return Stack(
      alignment: Alignment.center,
      children: [
        Positioned.fill(child: RepaintBoundary(child: CustomPaint(painter: _RingsPainter(_c)))),
        square,
      ],
    );
  }
}

class _RingsPainter extends CustomPainter {
  final Animation<double> t;
  _RingsPainter(this.t) : super(repaint: t);

  static const _from = Color(0xFFA88BF2);
  static const _to = Color(0xFFE6A6D8);

  // Ring half-axes in the rings' own frame.
  static double _w(double i) => 70.0 + i * 13;
  static double _h(double i) => 48.0 + i * 8.5;

  @override
  void paint(Canvas canvas, Size size) {
    final v = t.value; // 0..1 over 30 s
    final turn = v * 2 * math.pi;
    final c = size.center(Offset.zero);
    // Slow sway around the design's tilt (a full turn would spill the rings
    // over the heading), a gentle breath, and a light that circles the rings
    // once per 30 s, giving the sense of rotation.
    final tilt = -0.42 + 0.07 * math.sin(turn);
    final breathe = 1 + 0.02 * math.sin(turn * 6);
    final animated = t is AnimationController && (t as AnimationController).isAnimating;

    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(tilt);
    canvas.scale(breathe);
    for (var i = 0; i < 9; i++) {
      final f = i / 8;
      final base = Color.lerp(_from, _to, f)!;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1;
      if (animated) {
        paint.shader = SweepGradient(
          transform: GradientRotation(turn + i * 0.32),
          colors: [
            base.withValues(alpha: 1),
            base.withValues(alpha: 0.6),
            base.withValues(alpha: 0.6),
            base.withValues(alpha: 1),
          ],
          stops: const [0, 0.3, 0.7, 1],
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: _w(8.0)));
      } else {
        paint.color = base.withValues(alpha: 0.85);
      }
      canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: _w(i.toDouble()) * 2, height: _h(i.toDouble()) * 2), paint);
    }
    // Pink dot on ring 2 (two laps per cycle), lavender dot on ring 5 going
    // the other way (one lap). At t = 0 they sit where the design puts them.
    final pa = -0.52 + turn * 2;
    canvas.drawCircle(Offset(_w(2) * math.cos(pa), _h(2) * math.sin(pa)), 10 / breathe, Paint()..color = AppColors.pink);
    final la = math.pi + 0.03 - turn;
    canvas.drawCircle(
        Offset(_w(5) * math.cos(la), _h(5) * math.sin(la)), 6 / breathe, Paint()..color = const Color(0xFFA9A9F5));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RingsPainter oldDelegate) => oldDelegate.t != t;
}
