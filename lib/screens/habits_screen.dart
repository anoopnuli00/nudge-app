import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../data/models.dart';
import '../logic/repeat_rules.dart';
import '../logic/stats.dart';
import '../logic/streaks.dart';
import '../routes.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/motion.dart';
import 'shell.dart';

// Colours from docs/designs/Habits.dc.html.
const _linkPurple = Color(0xFF4B4BD6);
const _missedPink = Color(0xFFFFD3DE);
const _pendingFill = Color(0xFFECEBF8);
const _pendingDash = Color(0xFFA9A3F5);
const _idleBar = Color(0xFFEFEFF5);
const _checkGrey = Color(0xFFC9CAE0);
const _brokenRed = Color(0xFFC2304F);
const _dayLetters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

class HabitsScreen extends StatelessWidget {
  const HabitsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final today = s.today;
    final habits = s.habits.where((h) => !h.archived).toList();
    final dueToday = habits.where((h) => isDueOn(h, today)).toList();
    final doneToday = dueToday.where((h) => s.done(h, today)).length;

    final String subtitle;
    if (habits.isEmpty) {
      subtitle = 'Small steps, every day';
    } else if (dueToday.isEmpty) {
      subtitle = 'Rest day for all your habits';
    } else {
      subtitle = '$doneToday of ${dueToday.length} checked in today';
    }

    final bottom = kBottomBarSpace + MediaQuery.paddingOf(context).bottom + 8;

    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Good habits', style: AppText.screenTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  AnimatedSwitcher(
                    duration: reduceMotion(context) ? Duration.zero : Motion.medium,
                    layoutBuilder: (cur, prev) => Stack(alignment: Alignment.centerLeft, children: [...prev, ?cur]),
                    transitionBuilder: _flip,
                    child: Text(subtitle,
                        key: ValueKey(subtitle), style: AppText.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ]),
              ),
              const SizedBox(width: 12),
              const _NewHabitButton(),
            ]),
          ).entrance(context, index: 0),
          Expanded(
            child: habits.isEmpty
                ? ListView(
                    padding: EdgeInsets.fromLTRB(20, 10, 20, bottom),
                    children: [
                      AppCard(
                        radius: 24,
                        child: EmptyState(
                          icon: LucideIcons.sprout,
                          title: 'No habits yet',
                          hint: 'Pick one small thing to do most days, like a 10-minute walk. We will count the streak for you.',
                          action: SizedBox(
                            width: 200,
                            child: GradientButton(
                              label: 'New habit',
                              icon: LucideIcons.plus,
                              height: 48,
                              radius: 14,
                              onPressed: () => openNewTask(context, type: ItemType.habit),
                            ),
                          ),
                        ),
                      ).entrance(context, index: 1),
                    ],
                  )
                : ListView.separated(
                    padding: EdgeInsets.fromLTRB(20, 10, 20, bottom),
                    itemCount: habits.length + 1,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, i) => i == 0
                        ? _StreakCard(s: s, habits: habits).entrance(context, index: 1)
                        : KeyedSubtree(
                            key: ValueKey(habits[i - 1].id),
                            child: _HabitCard(s: s, habit: habits[i - 1], today: today).entrance(context, index: 1 + i),
                          ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Fade + small vertical slide, for text that changes in place.
Widget _flip(Widget child, Animation<double> a) => FadeTransition(
      opacity: a,
      child: SlideTransition(position: Tween(begin: const Offset(0, 0.4), end: Offset.zero).animate(a), child: child),
    );

class _NewHabitButton extends StatelessWidget {
  const _NewHabitButton();

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'New habit',
        excludeSemantics: true,
        onTap: () => openNewTask(context, type: ItemType.habit),
        child: Pressable(
          scale: 0.93,
          haptic: true,
          onTap: () => openNewTask(context, type: ItemType.habit),
          child: Container(
            height: 44,
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 14),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(LucideIcons.plus, size: 16, color: _linkPurple),
                SizedBox(width: 6),
                Text('New habit', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _linkPurple)),
              ]),
            ),
          ),
        ),
      );
}

/// Gradient card with the longest active streak and how close it is to the
/// best ever.
class _StreakCard extends StatelessWidget {
  final AppState s;
  final List<Item> habits;
  const _StreakCard({required this.s, required this.habits});

  @override
  Widget build(BuildContext context) {
    Item? top;
    var streak = 0;
    for (final h in habits) {
      final st = s.habitStreak(h);
      if (top == null || st > streak) {
        top = h;
        streak = st;
      }
    }
    // With no active streak, point at the habit with the best record.
    var best = top == null ? 0 : s.habitBest(top);
    if (streak == 0) {
      for (final h in habits) {
        final b = s.habitBest(h);
        if (b > best) {
          best = b;
          top = h;
        }
      }
    }

    final active = streak > 0;
    final isBest = active && streak >= best;
    final toBeat = best - streak + 1;
    final progress = best == 0 ? 0.0 : (streak / best).clamp(0.0, 1.0);

    final String headline = active ? '$streak ${streak == 1 ? 'day' : 'days'}' : 'No streak yet';
    final String sub = active
        ? 'Longest active streak · ${top!.title}'
        : best > 0
            ? 'Check in today to start a new one'
            : 'Check in a habit to start one';
    final String footer = !active
        ? (best > 0 ? 'Your best run so far' : 'Every streak starts with day one')
        : isBest
            ? 'This is your best ever!'
            : '$toBeat more ${toBeat == 1 ? 'day' : 'days'} to beat your best';

    final reduce = reduceMotion(context);
    const headlineStyle = TextStyle(fontSize: 30, height: 1.1, fontWeight: FontWeight.w700, color: Colors.white);
    const footStyle = TextStyle(fontSize: 11, color: Color(0xF2FFFFFF));

    Widget flame = const Icon(LucideIcons.flame, size: 30, color: Colors.white);
    if (!reduce) {
      // Gentle flicker: a little uneven scale from the base plus a sway.
      flame = flame.animate(onPlay: (c) => c.repeat()).custom(
            duration: 1800.ms,
            builder: (_, v, child) {
              final a = v * 2 * math.pi;
              final scale = 1 + 0.04 * math.sin(a) + 0.02 * math.sin(3 * a);
              return Transform.rotate(
                angle: 0.05 * math.sin(2 * a + 0.6),
                alignment: Alignment.bottomCenter,
                child: Transform.scale(scale: scale, alignment: Alignment.bottomCenter, child: child),
              );
            },
          );
    }

    return Sheen(
      child: GradientCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(
              width: 56,
              height: 56,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: const Color(0x33FFFFFF), borderRadius: BorderRadius.circular(18)),
              child: flame,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: active
                      ? _CountIn(streak, suffix: streak == 1 ? ' day' : ' days', style: headlineStyle)
                      : Text(headline, style: headlineStyle),
                ),
                const SizedBox(height: 2),
                Text(sub,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: Color(0xEBFFFFFF))),
              ]),
            ),
          ]),
          const SizedBox(height: 14),
          Semantics(
            label: active ? 'Streak $streak of best $best days' : 'No active streak',
            excludeSemantics: true,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Container(
                height: 8,
                color: const Color(0x47FFFFFF),
                alignment: Alignment.centerLeft,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: active ? progress : 0),
                  duration: reduce ? Duration.zero : const Duration(milliseconds: 1000),
                  curve: Motion.emphasized,
                  builder: (_, v, _) => FractionallySizedBox(
                    widthFactor: v,
                    heightFactor: 1,
                    child: Container(
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(4)),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: AnimatedSwitcher(
                duration: reduce ? Duration.zero : Motion.medium,
                layoutBuilder: (cur, prev) => Stack(alignment: Alignment.centerLeft, children: [...prev, ?cur]),
                transitionBuilder: _flip,
                child: Text(footer,
                    key: ValueKey(footer), maxLines: 1, overflow: TextOverflow.ellipsis, style: footStyle),
              ),
            ),
            if (best > 0) ...[
              const SizedBox(width: 8),
              Text('Best: $best', style: footStyle),
            ],
          ]),
        ]),
      ),
    );
  }
}

/// Integer that counts up from 0 the first time it shows, then animates from
/// its previous value (CountUp only animates changes).
class _CountIn extends StatelessWidget {
  final int value;
  final String suffix;
  final TextStyle style;
  const _CountIn(this.value, {this.suffix = '', required this.style});

  @override
  Widget build(BuildContext context) {
    if (reduceMotion(context)) return Text('$value$suffix', style: style);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value.toDouble()),
      duration: const Duration(milliseconds: 900),
      curve: Curves.easeOutCubic,
      builder: (_, v, _) => Text('${v.round()}$suffix', style: style),
    );
  }
}

class _HabitCard extends StatefulWidget {
  final AppState s;
  final Item habit;
  final DateTime today;
  const _HabitCard({required this.s, required this.habit, required this.today});

  @override
  State<_HabitCard> createState() => _HabitCardState();
}

class _HabitCardState extends State<_HabitCard> {
  bool _newBest = false;
  Timer? _badgeTimer;

  @override
  void dispose() {
    _badgeTimer?.cancel();
    super.dispose();
  }

  Future<void> _toggle(bool wasDone, int prevBest) async {
    final s = widget.s;
    await s.toggleDone(widget.habit, widget.today);
    if (!mounted || wasDone) return;
    final after = s.habitStreak(widget.habit);
    if (prevBest > 0 && after > prevBest) {
      confetti(context);
      setState(() => _newBest = true);
      _badgeTimer?.cancel();
      _badgeTimer = Timer(const Duration(milliseconds: 2400), () {
        if (mounted) setState(() => _newBest = false);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    final habit = widget.habit;
    final today = widget.today;
    final reduce = reduceMotion(context);
    final (icon, tileBg, tileFg) = habitIcon(habit.title);
    final doneDates = s.doneDates(habit);
    final streak = s.habitStreak(habit);
    final best = s.habitBest(habit);
    final marks = lastSevenDays(habit, doneDates, today);
    final dueToday = isDueOn(habit, today);
    final doneToday = s.done(habit, today);
    final start = parseDateKey(habit.date);
    final notStarted = start.isAfter(today);

    // Status line under the name.
    final IconData statusIcon;
    final Color statusColor;
    final String status;
    if (notStarted) {
      statusIcon = LucideIcons.calendarClock;
      statusColor = AppColors.muted;
      status = 'Starts ${start.day} ${monthNames[start.month - 1]}';
    } else if (streak > 0) {
      statusIcon = LucideIcons.flame;
      statusColor = AppColors.streakOrange;
      status = '$streak-day streak';
    } else if (doneDates.isNotEmpty || marks.contains(DayMark.missed)) {
      statusIcon = LucideIcons.flame;
      statusColor = _brokenRed;
      status = dueToday ? 'Streak broken · start again today' : 'Streak broken · start again next time';
    } else {
      statusIcon = LucideIcons.sprout;
      statusColor = AppColors.primaryDark;
      status = dueToday ? 'Start today' : 'Not started yet';
    }

    final days = List.generate(7, (i) => addDays(today, i - 6));

    final statusRow = Row(children: [
      Icon(statusIcon, size: 13, color: statusColor),
      const SizedBox(width: 4),
      Flexible(
        child: AnimatedSwitcher(
          duration: reduce ? Duration.zero : Motion.medium,
          layoutBuilder: (cur, prev) => Stack(alignment: Alignment.centerLeft, children: [...prev, ?cur]),
          transitionBuilder: _flip,
          child: Text(status,
              key: ValueKey(status),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: statusColor)),
        ),
      ),
    ]);

    return AppCard(
      radius: 20,
      padding: const EdgeInsets.all(14),
      onTap: () => openNewTask(context, item: habit),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          IconBox(icon: icon, background: tileBg, color: tileFg, size: 44, iconSize: 22, radius: 14),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(habit.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.text)),
              const SizedBox(height: 2),
              // The "New best!" badge sits over the status line for a moment
              // without changing its size.
              Stack(children: [
                AnimatedOpacity(
                  opacity: _newBest ? 0 : 1,
                  duration: reduce ? Duration.zero : Motion.fast,
                  child: statusRow,
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: AnimatedSwitcher(
                        duration: reduce ? Duration.zero : Motion.slow,
                        transitionBuilder: (c, a) => FadeTransition(
                          opacity: a.drive(CurveTween(curve: const Interval(0, 0.4))),
                          child: ScaleTransition(
                            scale: a.drive(CurveTween(curve: Motion.spring)),
                            alignment: Alignment.centerLeft,
                            child: c,
                          ),
                        ),
                        child: _newBest ? const _NewBestBadge(key: ValueKey('best')) : const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ),
              ]),
            ]),
          ),
          const SizedBox(width: 12),
          _CheckInButton(
            title: habit.title,
            done: doneToday,
            enabled: dueToday || doneToday,
            onTap: () => _toggle(doneToday, best),
          ),
        ]),
        const SizedBox(height: 12),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = 0; i < 7; i++) ...[
            if (i > 0) const SizedBox(width: 6),
            Expanded(
              child: Semantics(
                label: '${_dayLetters[days[i].weekday - 1]} ${days[i].day}: ${_markWord(marks[i])}',
                excludeSemantics: true,
                child: Column(children: [
                  // Bars fill left to right, one after another, on first show.
                  reduce
                      ? _DayBar(mark: marks[i])
                      : _DayBar(mark: marks[i]).animate().scaleX(
                            begin: 0,
                            end: 1,
                            alignment: Alignment.centerLeft,
                            delay: (220 + i * 55).ms,
                            duration: 420.ms,
                            curve: Motion.emphasized,
                          ),
                  const SizedBox(height: 4),
                  Text(_dayLetters[days[i].weekday - 1], style: const TextStyle(fontSize: 10, color: AppColors.muted)),
                ]),
              ),
            ),
          ],
          const SizedBox(width: 12),
          Text('Best $best', style: const TextStyle(fontSize: 10, color: AppColors.muted)),
        ]),
      ]),
    );
  }

  static String _markWord(DayMark m) => switch (m) {
        DayMark.done => 'done',
        DayMark.missed => 'missed',
        DayMark.pending => 'not yet',
        DayMark.notDue => 'rest day',
        DayMark.beforeStart => 'before start',
      };
}

class _NewBestBadge extends StatelessWidget {
  const _NewBestBadge({super.key});

  @override
  Widget build(BuildContext context) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
          decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [AppColors.pink, AppColors.primary]),
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(LucideIcons.trophy, size: 11, color: Colors.white),
            SizedBox(width: 4),
            Text('New best!', style: TextStyle(fontSize: 11, height: 1.3, fontWeight: FontWeight.w600, color: Colors.white)),
          ]),
        ),
      );
}

/// Squash, overshoot, settle: the check-in pop.
final _pop = TweenSequence<double>([
  TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.84).chain(CurveTween(curve: Curves.easeOut)), weight: 18),
  TweenSequenceItem(tween: Tween(begin: 0.84, end: 1.16).chain(CurveTween(curve: Curves.easeOut)), weight: 28),
  TweenSequenceItem(tween: Tween(begin: 1.16, end: 1.0).chain(CurveTween(curve: Curves.elasticOut)), weight: 54),
]);

class _CheckInButton extends StatefulWidget {
  final String title;
  final bool done;
  final bool enabled;
  final VoidCallback onTap;
  const _CheckInButton({required this.title, required this.done, required this.enabled, required this.onTap});

  @override
  State<_CheckInButton> createState() => _CheckInButtonState();
}

class _CheckInButtonState extends State<_CheckInButton> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _tap() {
    if (!widget.done) {
      HapticFeedback.mediumImpact();
      if (!reduceMotion(context)) {
        _c.forward(from: 0);
        burstFrom(context, count: 16, spread: 60);
      }
    } else {
      HapticFeedback.lightImpact();
    }
    widget.onTap();
  }

  @override
  Widget build(BuildContext context) {
    const size = 48.0;
    final done = widget.done;
    final enabled = widget.enabled;
    final restDay = !enabled && !done;
    final button = Semantics(
      button: true,
      checked: done,
      enabled: enabled,
      label: restDay ? 'Rest day for ${widget.title}, no check-in needed' : 'Check in ${widget.title} today',
      onTap: enabled ? _tap : null,
      excludeSemantics: true,
      child: Pressable(
        scale: 0.9,
        onTap: enabled ? _tap : null,
        child: AnimatedBuilder(
          animation: _c,
          builder: (_, child) => Transform.scale(scale: _c.isAnimating ? _pop.transform(_c.value) : 1, child: child),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            width: size,
            height: size,
            decoration: BoxDecoration(
              gradient: done ? AppGradients.button : null,
              color: done ? null : (restDay ? AppColors.background : Colors.white),
              borderRadius: BorderRadius.circular(14),
              border: done ? null : Border.all(color: restDay ? AppColors.disabled : _checkGrey, width: 2),
              boxShadow: done
                  ? const [BoxShadow(color: Color(0x406C6CF0), blurRadius: 12, offset: Offset(0, 4))]
                  : null,
            ),
            child: restDay
                ? const Icon(LucideIcons.coffee, size: 18, color: AppColors.faint)
                : Stack(alignment: Alignment.center, children: [
                    AnimatedOpacity(
                      opacity: done ? 0 : 1,
                      duration: reduceMotion(context) ? Duration.zero : Motion.fast,
                      child: const Icon(LucideIcons.check, size: 22, color: _checkGrey),
                    ),
                    DrawnCheck(visible: done, size: 24, stroke: 1.6, duration: const Duration(milliseconds: 380)),
                  ]),
          ),
        ),
      ),
    );
    if (!restDay) return button;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      button,
      const SizedBox(height: 3),
      const ExcludeSemantics(child: Text('Rest day', style: TextStyle(fontSize: 10, color: AppColors.muted))),
    ]);
  }
}

/// One of the 7 small day bars on a habit card. Changing state (check-in or
/// un-check on today's bar) fills in from the left and fades the old look out.
class _DayBar extends StatelessWidget {
  final DayMark mark;
  const _DayBar({required this.mark});

  @override
  Widget build(BuildContext context) {
    final Widget bar;
    if (mark == DayMark.pending) {
      bar = const SizedBox(height: 8, width: double.infinity, child: CustomPaint(painter: _DashedBarPainter()));
    } else {
      bar = Container(
        height: 8,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(4),
          gradient: mark == DayMark.done
              ? const LinearGradient(colors: [AppColors.primary, AppColors.primaryLight])
              : null,
          color: switch (mark) {
            DayMark.done => null,
            DayMark.missed => _missedPink,
            _ => _idleBar,
          },
        ),
      );
    }
    return AnimatedSwitcher(
      duration: reduceMotion(context) ? Duration.zero : Motion.medium,
      switchInCurve: Motion.emphasized,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (c, a) => FadeTransition(
        opacity: a,
        child: AnimatedBuilder(
          animation: a,
          child: c,
          builder: (_, child) => Transform(
            alignment: Alignment.centerLeft,
            transform: Matrix4.diagonal3Values(a.value, 1, 1),
            child: child,
          ),
        ),
      ),
      child: KeyedSubtree(key: ValueKey(mark), child: bar),
    );
  }
}

/// Today-not-yet bar: pale fill with a dashed purple outline.
class _DashedBarPainter extends CustomPainter {
  const _DashedBarPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(4));
    canvas.drawRRect(rrect, Paint()..color = _pendingFill);
    final stroke = Paint()
      ..color = _pendingDash
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final path = Path()..addRRect(rrect.deflate(0.75));
    for (final metric in path.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        canvas.drawPath(metric.extractPath(d, d + 3), stroke);
        d += 5;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBarPainter oldDelegate) => false;
}
