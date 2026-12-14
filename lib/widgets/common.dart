import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/app_theme.dart';

/// White rounded card (18-24px corners in the design).
class AppCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final VoidCallback? onTap;
  final Color color;
  final EdgeInsetsGeometry? margin;
  const AppCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = 20,
    this.onTap,
    this.color = AppColors.card,
    this.margin,
  });

  @override
  Widget build(BuildContext context) {
    final body = Padding(padding: padding, child: child);
    return Container(
      margin: margin,
      child: Material(
        color: color,
        borderRadius: BorderRadius.circular(radius),
        clipBehavior: Clip.antiAlias,
        child: onTap == null ? body : InkWell(onTap: onTap, child: body),
      ),
    );
  }
}

/// Card with the purple-pink hero gradient.
class GradientCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final EdgeInsetsGeometry? margin;
  const GradientCard({super.key, required this.child, this.padding = const EdgeInsets.fromLTRB(20, 18, 20, 18), this.radius = 24, this.margin});

  @override
  Widget build(BuildContext context) => Container(
        margin: margin,
        padding: padding,
        decoration: BoxDecoration(gradient: AppGradients.hero, borderRadius: BorderRadius.circular(radius)),
        child: DefaultTextStyle.merge(style: const TextStyle(color: Colors.white), child: child),
      );
}

/// Big gradient button ("Let's start", "Save", "Save 3").
class GradientButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final double height;
  final double radius;
  final bool busy;
  final IconData? icon;
  const GradientButton({super.key, required this.label, this.onPressed, this.height = 56, this.radius = 18, this.busy = false, this.icon});

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !busy;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      height: height,
      decoration: BoxDecoration(
        gradient: enabled ? AppGradients.button : null,
        color: enabled ? null : AppColors.disabled,
        borderRadius: BorderRadius.circular(radius),
        boxShadow: enabled ? AppShadows.primary : null,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(radius),
          onTap: enabled ? onPressed : null,
          child: Center(
            child: busy
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                : Row(mainAxisSize: MainAxisSize.min, children: [
                    if (icon != null) ...[Icon(icon, size: 18, color: enabled ? Colors.white : AppColors.muted), const SizedBox(width: 8)],
                    Text(label,
                        style: TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w600, color: enabled ? Colors.white : AppColors.muted)),
                  ]),
          ),
        ),
      ),
    );
  }
}

/// Square white icon button with rounded corners (back, close, bell, arrows).
class SquareIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final Color background;
  final Color color;
  final String? tooltip;
  final bool dot;
  const SquareIconButton({
    super.key,
    required this.icon,
    this.onTap,
    this.size = 44,
    this.background = Colors.white,
    this.color = AppColors.text,
    this.tooltip,
    this.dot = false,
  });

  @override
  Widget build(BuildContext context) {
    final btn = Material(
      color: background,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: SizedBox(
          width: size,
          height: size,
          child: Stack(alignment: Alignment.center, children: [
            Icon(icon, size: 20, color: color),
            if (dot)
              Positioned(
                top: 11,
                right: 12,
                child: Container(width: 8, height: 8, decoration: const BoxDecoration(color: AppColors.pink, shape: BoxShape.circle)),
              ),
          ]),
        ),
      ),
    );
    return tooltip == null ? btn : Tooltip(message: tooltip!, child: btn);
  }
}

/// Small coloured tag (Habit, Work, Reminder...).
class TagChip extends StatelessWidget {
  final String tag;
  final double fontSize;
  const TagChip(this.tag, {super.key, this.fontSize = 11});

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = tagColors(tag);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Text(tag, style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w500, color: fg)),
    );
  }
}

/// Selectable chip used for Repeat, Category, Remind me, quick asks.
class ChoiceChipX extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final double radius;
  const ChoiceChipX({super.key, required this.label, this.selected = false, this.onTap, this.radius = 12});

  @override
  Widget build(BuildContext context) => Material(
        color: selected ? AppColors.softPurple : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(color: selected ? AppColors.primary : const Color(0xFFDCDCEA), width: 1),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(radius),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Text(label,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
                    color: selected ? AppColors.primaryDark : AppColors.text)),
          ),
        ),
      );
}

/// Segmented switch (Week | Month, Task | Habit | Reminder).
class SegmentedSwitch extends StatelessWidget {
  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;
  const SegmentedSwitch({super.key, required this.labels, required this.index, required this.onChanged});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(color: AppColors.softPurple2, borderRadius: BorderRadius.circular(16)),
        child: Row(
          children: [
            for (var i = 0; i < labels.length; i++)
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: i == index ? Colors.white : Colors.transparent,
                      borderRadius: BorderRadius.circular(12),
                      boxShadow: i == index
                          ? const [BoxShadow(color: Color(0x143C3C78), blurRadius: 8, offset: Offset(0, 2))]
                          : null,
                    ),
                    child: Text(labels[i],
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: i == index ? FontWeight.w600 : FontWeight.w400,
                            color: i == index ? AppColors.primaryDark : AppColors.muted)),
                  ),
                ),
              ),
          ],
        ),
      );
}

/// Rounded square holding an icon (Nudge sparkles, habit icons).
class IconBox extends StatelessWidget {
  final IconData icon;
  final Color background;
  final Color color;
  final double size;
  final double iconSize;
  final double radius;
  final Gradient? gradient;
  const IconBox({
    super.key,
    required this.icon,
    this.background = AppColors.softPink,
    this.color = AppColors.red,
    this.size = 36,
    this.iconSize = 18,
    this.radius = 12,
    this.gradient,
  });

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
            color: gradient == null ? background : null, gradient: gradient, borderRadius: BorderRadius.circular(radius)),
        child: Icon(icon, size: iconSize, color: color),
      );
}

/// Ring showing a 0..1 value with a % label in the middle.
class ProgressRing extends StatelessWidget {
  final double value;
  final double size;
  final double stroke;
  final Color color;
  final Color track;
  final Widget? center;
  const ProgressRing({
    super.key,
    required this.value,
    this.size = 72,
    this.stroke = 8,
    this.color = Colors.white,
    this.track = const Color(0x47FFFFFF),
    this.center,
  });

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: value.clamp(0, 1)),
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeOutCubic,
        builder: (_, v, _) => SizedBox(
          width: size,
          height: size,
          child: CustomPaint(
            painter: _RingPainter(v, stroke, color, track),
            child: Center(child: center),
          ),
        ),
      );
}

class _RingPainter extends CustomPainter {
  final double value;
  final double stroke;
  final Color color;
  final Color track;
  _RingPainter(this.value, this.stroke, this.color, this.track);

  @override
  void paint(Canvas canvas, Size size) {
    final r = (size.shortestSide - stroke) / 2;
    final c = size.center(Offset.zero);
    final base = Paint()
      ..color = track
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    canvas.drawCircle(c, r, base);
    if (value <= 0) return;
    final fg = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(Rect.fromCircle(center: c, radius: r), -math.pi / 2, 2 * math.pi * value, false, fg);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.value != value || old.color != color;
}

/// Simple vertical-bar sound wave. [levels] are 0..1.
class SoundWave extends StatelessWidget {
  final List<double> levels;
  final Color color;
  final double height;
  final double barWidth;
  final double gap;
  const SoundWave({super.key, required this.levels, this.color = Colors.white, this.height = 60, this.barWidth = 3, this.gap = 6});

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            for (var i = 0; i < levels.length; i++) ...[
              AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: barWidth,
                height: math.max(barWidth * 2, height * levels[i].clamp(0.0, 1.0)),
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(barWidth)),
              ),
              if (i != levels.length - 1) SizedBox(width: gap),
            ],
          ],
        ),
      );
}

/// Empty-state block: icon, title, hint.
class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String hint;
  final Widget? action;
  const EmptyState({super.key, required this.icon, required this.title, required this.hint, this.action});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          IconBox(icon: icon, size: 56, iconSize: 26, radius: 18, background: AppColors.softPurple, color: AppColors.primary),
          const SizedBox(height: 14),
          Text(title, style: AppText.cardTitle, textAlign: TextAlign.center),
          const SizedBox(height: 6),
          Text(hint, style: AppText.label.copyWith(height: 1.45), textAlign: TextAlign.center),
          if (action != null) ...[const SizedBox(height: 16), action!],
        ]),
      );
}

/// Icon used for a habit by keyword in its title (design shows sun, droplet,
/// book, moon...).
(IconData, Color, Color) habitIcon(String title) {
  final t = title.toLowerCase();
  if (RegExp(r'walk|run|step|morning').hasMatch(t)) return (LucideIcons.sun, AppColors.softOrange, AppColors.streakOrange);
  if (RegExp(r'water|drink|litre|liter').hasMatch(t)) return (LucideIcons.droplet, AppColors.softBlue, AppColors.softBlueText);
  if (RegExp(r'read|book|page|study').hasMatch(t)) return (LucideIcons.bookOpen, AppColors.softPurple, AppColors.primaryDark);
  if (RegExp(r'phone|sleep|night|bed').hasMatch(t)) return (LucideIcons.moon, const Color(0xFFF3E8FD), const Color(0xFF8A4FD8));
  if (RegExp(r'gym|workout|exercise|yoga|lift').hasMatch(t)) return (LucideIcons.dumbbell, AppColors.softGreen, AppColors.softGreenText);
  if (RegExp(r'meditat|breath|calm|pray').hasMatch(t)) return (LucideIcons.heart, AppColors.softPink, AppColors.softPinkText);
  return (LucideIcons.flame, AppColors.softOrange, AppColors.streakOrange);
}

void showSnack(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 2)));
}
