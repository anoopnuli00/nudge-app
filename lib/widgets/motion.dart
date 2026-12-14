import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';

export 'package:flutter_animate/flutter_animate.dart';

import '../theme/app_theme.dart';

/// Shared motion kit: entrances, press feedback, count-ups, particle bursts,
/// confetti, sheen, glow and page transitions. Everything respects the
/// system "remove animations" setting.

bool reduceMotion(BuildContext context) => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

/// Standard curves and timings.
class Motion {
  static const fast = Duration(milliseconds: 180);
  static const medium = Duration(milliseconds: 320);
  static const slow = Duration(milliseconds: 520);
  static const emphasized = Cubic(0.2, 0, 0, 1);
  static const spring = ElasticOutCurve(0.8);
  static const stagger = Duration(milliseconds: 45);
}

extension EntranceX on Widget {
  /// Fade + rise + slight scale, staggered by [index].
  Widget entrance(BuildContext context, {int index = 0, double dy = 0.12, Duration? delay}) {
    if (reduceMotion(context)) return this;
    final d = delay ?? Motion.stagger * index.clamp(0, 12);
    return animate(delay: d)
        .fadeIn(duration: 380.ms, curve: Curves.easeOut)
        .slideY(begin: dy, end: 0, duration: 460.ms, curve: Motion.emphasized)
        .scaleXY(begin: 0.97, end: 1, duration: 460.ms, curve: Motion.emphasized);
  }
}

/// Scales down while pressed and springs back. Wrap any tappable thing.
class Pressable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;
  final bool haptic;
  const Pressable({super.key, required this.child, this.onTap, this.onLongPress, this.scale = 0.96, this.haptic = false});

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> with SingleTickerProviderStateMixin {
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

  void _down(_) {
    if (widget.onTap == null && widget.onLongPress == null) return;
    _c.forward();
  }

  void _up([_]) => _c.reverse();

  @override
  Widget build(BuildContext context) {
    final s = 1 - widget.scale;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: _down,
      onTapUp: _up,
      onTapCancel: _up,
      onTap: widget.onTap == null
          ? null
          : () {
              if (widget.haptic) HapticFeedback.selectionClick();
              widget.onTap!();
            },
      onLongPress: widget.onLongPress,
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, child) {
          final t = _c.status == AnimationStatus.reverse ? Curves.elasticOut.transform(_c.value) : _c.value;
          return Transform.scale(scale: 1 - s * t.clamp(0.0, 1.2), child: child);
        },
        child: widget.child,
      ),
    );
  }
}

/// Animated integer text that counts from the previous value.
class CountUp extends StatelessWidget {
  final int value;
  final TextStyle? style;
  final String prefix;
  final String suffix;
  final Duration duration;
  final int from;
  const CountUp(this.value,
      {super.key, this.style, this.prefix = '', this.suffix = '', this.from = 0, this.duration = const Duration(milliseconds: 700)});

  @override
  Widget build(BuildContext context) {
    if (reduceMotion(context)) return Text('$prefix$value$suffix', style: style);
    return TweenAnimationBuilder<double>(
      // Counts up from [from] the first time; later changes animate from the
      // current value.
      tween: Tween(begin: from.toDouble(), end: value.toDouble()),
      duration: duration,
      curve: Curves.easeOutCubic,
      builder: (_, v, _) => Text('$prefix${v.round()}$suffix', style: style),
    );
  }
}

/// Soft light band that sweeps across its child every few seconds (for the
/// gradient cards). Purely decorative.
class Sheen extends StatefulWidget {
  final Widget child;
  final BorderRadius borderRadius;
  final Duration period;
  const Sheen({super.key, required this.child, this.borderRadius = const BorderRadius.all(Radius.circular(24)), this.period = const Duration(milliseconds: 4200)});

  @override
  State<Sheen> createState() => _SheenState();
}

class _SheenState extends State<Sheen> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.period);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (reduceMotion(context)) {
      _c.stop();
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
  Widget build(BuildContext context) {
    return Stack(children: [
      widget.child,
      Positioned.fill(
        child: IgnorePointer(
          child: ClipRRect(
            borderRadius: widget.borderRadius,
            child: AnimatedBuilder(
              animation: _c,
              builder: (_, _) {
                // Sweep during the first 35% of the period, rest otherwise.
                final t = (_c.value / 0.35).clamp(0.0, 1.0);
                if (t <= 0 || t >= 1) return const SizedBox.shrink();
                final x = -1.6 + 3.2 * Curves.easeInOut.transform(t);
                return DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment(x - 0.6, -1),
                      end: Alignment(x + 0.6, 1),
                      colors: const [Color(0x00FFFFFF), Color(0x33FFFFFF), Color(0x00FFFFFF)],
                      stops: const [0.35, 0.5, 0.65],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    ]);
  }
}

/// Breathing glow rings behind a circular child (the mic button).
class PulseGlow extends StatefulWidget {
  final Widget child;
  final double size;
  final Color color;
  final bool active;
  const PulseGlow({super.key, required this.child, required this.size, this.color = AppColors.primary, this.active = true});

  @override
  State<PulseGlow> createState() => _PulseGlowState();
}

class _PulseGlowState extends State<PulseGlow> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant PulseGlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    if (widget.active && !reduceMotion(context)) {
      if (!_c.isAnimating) _c.repeat();
    } else {
      _c.stop();
      _c.value = 0;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
        AnimatedBuilder(
          animation: _c,
          builder: (_, _) => Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
            for (final offset in [0.0, 0.5])
              Builder(builder: (_) {
                final t = (_c.value + offset) % 1.0;
                if (!_c.isAnimating) return const SizedBox.shrink();
                return Container(
                  width: widget.size * (1 + 0.55 * t),
                  height: widget.size * (1 + 0.55 * t),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: widget.color.withValues(alpha: 0.22 * (1 - t)),
                  ),
                );
              }),
          ]),
        ),
        widget.child,
      ]),
    );
  }
}

/// Text whose strike-through line draws across when [struck] turns on.
class AnimatedStrikeText extends StatelessWidget {
  final String text;
  final bool struck;
  final TextStyle style;
  final Color struckColor;
  final int maxLines;
  const AnimatedStrikeText(this.text,
      {super.key, required this.struck, required this.style, this.struckColor = AppColors.faint, this.maxLines = 2});

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: struck ? 1 : 0),
      duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 380),
      curve: Curves.easeOutCubic,
      builder: (_, t, _) {
        final color = Color.lerp(style.color ?? AppColors.text, struckColor, t)!;
        final s = style.copyWith(color: color);
        return CustomPaint(
          foregroundPainter: _StrikePainter(text, s, t, maxLines, Directionality.of(context)),
          child: Text(text, style: s, maxLines: maxLines, overflow: TextOverflow.ellipsis),
        );
      },
    );
  }
}

class _StrikePainter extends CustomPainter {
  final String text;
  final TextStyle style;
  final double t;
  final int maxLines;
  final TextDirection dir;
  _StrikePainter(this.text, this.style, this.t, this.maxLines, this.dir);

  @override
  void paint(Canvas canvas, Size size) {
    if (t <= 0) return;
    final tp = TextPainter(text: TextSpan(text: text, style: style), maxLines: maxLines, textDirection: dir, ellipsis: '…')
      ..layout(maxWidth: size.width);
    final lines = tp.computeLineMetrics();
    final total = lines.fold<double>(0, (a, l) => a + l.width);
    var budget = total * t;
    final p = Paint()
      ..color = style.color ?? AppColors.faint
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    for (final l in lines) {
      if (budget <= 0) break;
      final w = math.min(budget, l.width);
      final y = l.baseline - l.ascent * 0.32;
      canvas.drawLine(Offset(l.left, y), Offset(l.left + w, y), p);
      budget -= w;
    }
  }

  @override
  bool shouldRepaint(_StrikePainter o) => o.t != t || o.text != text || o.style != style;
}

/// Check mark that draws itself (used in check boxes and the Welcome art).
class DrawnCheck extends StatelessWidget {
  final bool visible;
  final double size;
  final Color color;
  final double stroke;
  final Duration duration;
  const DrawnCheck({super.key, required this.visible, this.size = 16, this.color = Colors.white, this.stroke = 2.6, this.duration = const Duration(milliseconds: 320)});

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(end: visible ? 1 : 0),
        duration: reduceMotion(context) ? Duration.zero : duration,
        curve: Curves.easeOutCubic,
        builder: (_, t, _) => CustomPaint(size: Size.square(size), painter: _CheckPainter(t, color, stroke)),
      );
}

class _CheckPainter extends CustomPainter {
  final double t;
  final Color color;
  final double stroke;
  _CheckPainter(this.t, this.color, this.stroke);

  @override
  void paint(Canvas canvas, Size s) {
    if (t <= 0) return;
    final path = Path()
      ..moveTo(s.width * 0.2, s.height * 0.52)
      ..lineTo(s.width * 0.42, s.height * 0.72)
      ..lineTo(s.width * 0.82, s.height * 0.3);
    final metric = path.computeMetrics().first;
    final part = metric.extractPath(0, metric.length * t);
    canvas.drawPath(
      part,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke * s.width / 16
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_CheckPainter o) => o.t != t || o.color != color;
}

// ------------------------------------------------------------------ particles

const _partyColors = [AppColors.primary, AppColors.primaryLight, AppColors.pink, Color(0xFFD9A0E8), Color(0xFFFFC857), AppColors.green];

/// Small burst of sparks from a widget (tick, check-in). Call with the
/// context of the widget the burst should come from.
void burstFrom(BuildContext context, {List<Color> colors = _partyColors, int count = 14, double spread = 70}) {
  if (reduceMotion(context)) return;
  final box = context.findRenderObject() as RenderBox?;
  final overlay = Overlay.maybeOf(context);
  if (box == null || overlay == null || !box.attached) return;
  final center = box.localToGlobal(box.size.center(Offset.zero));
  _ParticleOverlay.show(overlay, _burstParticles(center, colors, count, spread), const Duration(milliseconds: 750));
}

/// Confetti falling over the whole screen (day completed, new best streak).
void confetti(BuildContext context, {int count = 90}) {
  if (reduceMotion(context)) return;
  final overlay = Overlay.maybeOf(context);
  if (overlay == null) return;
  final size = MediaQuery.sizeOf(context);
  final rnd = math.Random();
  final ps = List.generate(count, (i) {
    final x = rnd.nextDouble() * size.width;
    return _Particle(
      origin: Offset(x, -20 - rnd.nextDouble() * 120),
      velocity: Offset((rnd.nextDouble() - 0.5) * 120, 220 + rnd.nextDouble() * 260),
      gravity: 260,
      color: _partyColors[i % _partyColors.length],
      size: 5 + rnd.nextDouble() * 5,
      spin: (rnd.nextDouble() - 0.5) * 12,
      rect: rnd.nextBool(),
      wobble: rnd.nextDouble() * 6,
    );
  });
  _ParticleOverlay.show(overlay, ps, const Duration(milliseconds: 2600));
  HapticFeedback.mediumImpact();
}

List<_Particle> _burstParticles(Offset c, List<Color> colors, int n, double spread) {
  final rnd = math.Random();
  return List.generate(n, (i) {
    final a = (i / n) * math.pi * 2 + rnd.nextDouble() * 0.4;
    final speed = spread * (1.6 + rnd.nextDouble() * 1.2);
    return _Particle(
      origin: c,
      velocity: Offset(math.cos(a) * speed, math.sin(a) * speed),
      gravity: 140,
      color: colors[i % colors.length],
      size: 3 + rnd.nextDouble() * 3.5,
      spin: (rnd.nextDouble() - 0.5) * 10,
      rect: i.isEven,
      drag: 2.4,
    );
  });
}

class _Particle {
  final Offset origin;
  final Offset velocity;
  final double gravity;
  final Color color;
  final double size;
  final double spin;
  final bool rect;
  final double drag;
  final double wobble;
  _Particle({
    required this.origin,
    required this.velocity,
    required this.gravity,
    required this.color,
    required this.size,
    required this.spin,
    required this.rect,
    this.drag = 0,
    this.wobble = 0,
  });

  Offset at(double s) {
    // Simple drag: distance = v * (1 - e^-ks) / k
    final k = drag;
    final f = k == 0 ? s : (1 - math.exp(-k * s)) / k;
    return origin + velocity * f + Offset(math.sin(s * 4 + wobble) * wobble * 4, 0.5 * gravity * s * s);
  }
}

class _ParticleOverlay {
  static void show(OverlayState overlay, List<_Particle> ps, Duration d) {
    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => IgnorePointer(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: d,
          onEnd: () => entry.remove(),
          builder: (_, t, _) => CustomPaint(size: Size.infinite, painter: _ParticlePainter(ps, t, d)),
        ),
      ),
    );
    overlay.insert(entry);
  }
}

class _ParticlePainter extends CustomPainter {
  final List<_Particle> ps;
  final double t;
  final Duration d;
  _ParticlePainter(this.ps, this.t, this.d);

  @override
  void paint(Canvas canvas, Size size) {
    final s = t * d.inMilliseconds / 1000;
    final fade = t < 0.7 ? 1.0 : (1 - (t - 0.7) / 0.3);
    final paint = Paint();
    for (final p in ps) {
      final pos = p.at(s);
      paint.color = p.color.withValues(alpha: fade.clamp(0, 1));
      canvas.save();
      canvas.translate(pos.dx, pos.dy);
      canvas.rotate(p.spin * s);
      if (p.rect) {
        canvas.drawRRect(
            RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: p.size * 1.6, height: p.size * 0.8), const Radius.circular(1.5)),
            paint);
      } else {
        canvas.drawCircle(Offset.zero, p.size / 2, paint);
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ParticlePainter o) => o.t != t;
}

// ------------------------------------------------------------------ routes

/// Page that slides up from the bottom with a fade (New task, Settings).
class SlideUpRoute<T> extends PageRouteBuilder<T> {
  SlideUpRoute({required WidgetBuilder builder})
      : super(
          transitionDuration: const Duration(milliseconds: 420),
          reverseTransitionDuration: const Duration(milliseconds: 300),
          pageBuilder: (c, _, _) => builder(c),
          transitionsBuilder: (c, a, sa, child) {
            if (reduceMotion(c)) return child;
            final curved = CurvedAnimation(parent: a, curve: Motion.emphasized, reverseCurve: Curves.easeInCubic);
            return FadeTransition(
              opacity: CurvedAnimation(parent: a, curve: const Interval(0, 0.6)),
              child: SlideTransition(
                position: Tween(begin: const Offset(0, 0.12), end: Offset.zero).animate(curved),
                child: child,
              ),
            );
          },
        );
}

/// Page that grows out of a circle at [origin] (Voice note from the mic,
/// Nudge from its tab).
class CircularRevealRoute<T> extends PageRouteBuilder<T> {
  CircularRevealRoute({required WidgetBuilder builder, required Offset? origin})
      : super(
          opaque: false,
          transitionDuration: const Duration(milliseconds: 520),
          reverseTransitionDuration: const Duration(milliseconds: 380),
          pageBuilder: (c, _, _) => builder(c),
          transitionsBuilder: (c, a, sa, child) {
            if (reduceMotion(c) || origin == null) return FadeTransition(opacity: a, child: child);
            final curved = CurvedAnimation(parent: a, curve: Motion.emphasized, reverseCurve: Curves.easeInCubic);
            return AnimatedBuilder(
              animation: curved,
              builder: (_, _) => ClipPath(clipper: _CircleClipper(origin, curved.value), child: child),
            );
          },
        );
}

class _CircleClipper extends CustomClipper<Path> {
  final Offset origin;
  final double t;
  _CircleClipper(this.origin, this.t);

  @override
  Path getClip(Size size) {
    final far = [Offset.zero, Offset(size.width, 0), Offset(0, size.height), Offset(size.width, size.height)]
        .map((p) => (p - origin).distance)
        .reduce(math.max);
    return Path()..addOval(Rect.fromCircle(center: origin, radius: 28 + (far - 28) * t));
  }

  @override
  bool shouldReclip(_CircleClipper o) => o.t != t || o.origin != origin;
}

/// Centre of [context]'s widget on screen, for reveal origins.
Offset? centerOf(BuildContext context) {
  final box = context.findRenderObject() as RenderBox?;
  if (box == null || !box.attached) return null;
  return box.localToGlobal(box.size.center(Offset.zero));
}
