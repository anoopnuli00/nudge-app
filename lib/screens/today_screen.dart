import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../data/models.dart';
import '../logic/draft_item.dart';
import '../logic/interval.dart';
import '../logic/repeat_rules.dart';
import '../logic/streaks.dart';
import '../notify/reminders.dart';
import '../routes.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/motion.dart';
import 'shell.dart';

const _monthShort = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const _dayLong = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
const _dayShort = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

class TodayScreen extends StatefulWidget {
  const TodayScreen({super.key});
  @override
  State<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends State<TodayScreen> {
  DateTime? _selected; // null = today
  int? _highlight;
  Timer? _highlightTimer;

  @override
  void initState() {
    super.initState();
    Reminders.instance.highlight.addListener(_onHighlight);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onHighlight());
  }

  void _onHighlight() {
    final id = Reminders.instance.highlight.value;
    if (id == null || !mounted) return;
    Shell.of(context)?.goTo(0);
    setState(() {
      _selected = null;
      _highlight = id;
    });
    Reminders.instance.highlight.value = null;
    _highlightTimer?.cancel();
    _highlightTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _highlight = null);
    });
  }

  @override
  void dispose() {
    Reminders.instance.highlight.removeListener(_onHighlight);
    _highlightTimer?.cancel();
    super.dispose();
  }

  String _greeting(DateTime now) {
    final h = now.hour;
    if (h < 5) return 'Good night';
    if (h < 12) return 'Good morning';
    if (h < 17) return 'Good afternoon';
    return 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final now = s.now();
    final today = s.today;
    final day = _selected ?? today;
    final isToday = sameDay(day, today);
    final list = s.dueOn(day);
    final pings = s.intervalsOn(day);
    final doneCount = list.where((i) => s.done(i, day)).length;
    final left = list.length - doneCount;
    final streak = s.overall;

    return SafeArea(
      bottom: false,
      child: Stack(
        children: [
          CustomScrollView(
            slivers: [
              SliverToBoxAdapter(child: _header(s, now).entrance(context, index: 0)),
              SliverToBoxAdapter(child: _weekStrip(s, today, day).entrance(context, index: 1)),
              SliverToBoxAdapter(
                child: _progressCard(isToday, day, doneCount, list.length, streak).entrance(context, index: 2),
              ),
              SliverToBoxAdapter(child: _tipCard(s).entrance(context, index: 3)),
              if (pings.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                    child: Column(
                      children: [
                        for (final (i, it) in pings.indexed) ...[
                          if (i > 0) const SizedBox(height: 8),
                          _IntervalRow(
                            key: ValueKey('ping-${it.id}'),
                            item: it,
                            summary: intervalSummary(it.intervalMin!, s.wakeTime, s.sleepTime),
                            highlighted: _highlight == it.id,
                          ),
                        ],
                      ],
                    ),
                  ).entrance(context, index: 3),
                ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Text(
                          isToday
                              ? "Today's checklist"
                              : '${_dayLong[day.weekday - 1]}, ${day.day} ${_monthShort[day.month - 1]}',
                          style: AppText.sectionTitle,
                        ),
                      ),
                      if (list.isNotEmpty) Text(left == 0 ? 'All done' : '$left left', style: AppText.label),
                    ],
                  ),
                ),
              ),
              if (list.isEmpty)
                SliverToBoxAdapter(
                  child: EmptyState(
                    icon: LucideIcons.listChecks,
                    title: isToday ? 'Nothing on today yet' : 'Nothing on this day',
                    hint: 'Tap + to add a task, or the mic to say a few things at once.',
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, kBottomBarSpace + 20),
                  sliver: SliverList.separated(
                    itemCount: list.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, i) => _TaskRow(
                      key: ValueKey('${list[i].id}-${dateKey(day)}'),
                      item: list[i],
                      day: day,
                      done: s.done(list[i], day),
                      highlighted: _highlight == list[i].id,
                    ).entrance(context, index: 4 + i),
                  ),
                ),
            ],
          ),
          Positioned(
            right: 22,
            bottom: 104 + MediaQuery.of(context).padding.bottom,
            child: Semantics(
              button: true,
              label: 'Add task',
              child: Pressable(
                scale: 0.88,
                haptic: true,
                onTap: () => openNewTask(context, date: day),
                child: Container(
                  width: 56,
                  height: 56,
                  decoration: const BoxDecoration(
                    color: AppColors.pink,
                    shape: BoxShape.circle,
                    boxShadow: AppShadows.pink,
                  ),
                  child: const Icon(LucideIcons.plus, color: Colors.white, size: 26),
                ),
              ).animate().scale(begin: const Offset(0, 0), delay: 350.ms, duration: 600.ms, curve: Motion.spring),
            ),
          ),
        ],
      ),
    );
  }

  Widget _header(AppState s, DateTime now) {
    final waiting = s.remindersWaiting;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
      child: Row(
        children: [
          SquareIconButton(
            icon: LucideIcons.user,
            background: AppColors.softPurple2,
            color: AppColors.primaryDark,
            tooltip: 'Settings',
            onTap: () => openSettings(context),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${_greeting(now)}${s.name.isEmpty ? '' : ', ${s.name}'}',
                  style: AppText.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  '${_dayLong[now.weekday - 1]}, ${now.day} ${_monthShort[now.month - 1]}',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
          SquareIconButton(
            icon: LucideIcons.bell,
            tooltip: 'Reminders',
            dot: waiting > 0,
            onTap: () => _showReminders(s),
          ),
        ],
      ),
    );
  }

  void _showReminders(AppState s) {
    final today = s.today;
    final now = s.now();
    final hhmm = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final upcoming = s
        .dueOn(today)
        .where((i) => i.remindBeforeMin != null && i.time != null && i.time!.compareTo(hhmm) > 0 && !s.done(i, today))
        .toList();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Reminders today', style: AppText.cardTitle),
              const SizedBox(height: 12),
              if (upcoming.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('No more reminders today.', style: AppText.bodySmall),
                )
              else
                for (final it in upcoming)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        const Icon(LucideIcons.bell, size: 16, color: AppColors.primary),
                        const SizedBox(width: 10),
                        Expanded(child: Text(it.title, style: AppText.body)),
                        Text(formatTime12(it.time!), style: AppText.label),
                      ],
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }

  /// Seven days with today in the middle: three before, three after.
  Widget _weekStrip(AppState s, DateTime today, DateTime selected) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: List.generate(7, (i) {
          final d = addDays(today, i - 3);
          final sel = sameDay(d, selected);
          final isPast = d.isBefore(today);
          final isT = sameDay(d, today);
          Color? dot;
          if (isT) {
            dot = sel ? Colors.white : AppColors.primary;
          } else if (isPast && isGoodDay(dayResult(s.items, s.idx, d))) {
            dot = AppColors.green;
          }
          return Pressable(
            scale: 0.92,
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _selected = sameDay(d, today) ? null : d);
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 44,
              height: 64,
              decoration: BoxDecoration(
                color: sel ? AppColors.primary : Colors.white,
                borderRadius: BorderRadius.circular(22),
                boxShadow: sel ? AppShadows.primary : null,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    _dayShort[d.weekday - 1],
                    style: TextStyle(fontSize: 11, color: sel ? Colors.white : AppColors.muted),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${d.day}',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: sel ? Colors.white : AppColors.text,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Container(
                    width: 4,
                    height: 4,
                    decoration: BoxDecoration(color: dot ?? Colors.transparent, shape: BoxShape.circle),
                  ),
                ],
              ),
            ),
          );
        }),
      ),
    );
  }

  Widget _progressCard(bool isToday, DateTime day, int done, int total, int streak) {
    final pct = total == 0 ? 0 : (done * 100 / total).round();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      child: Sheen(
        child: GradientCard(
          child: Row(
            children: [
              ProgressRing(
                value: total == 0 ? 0 : done / total,
                center: CountUp(
                  pct,
                  suffix: '%',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isToday
                          ? "Today's progress"
                          : '${_dayShort[day.weekday - 1]} ${day.day} ${_monthShort[day.month - 1]}',
                      style: const TextStyle(fontSize: 13, color: Color(0xE6FFFFFF)),
                    ),
                    const SizedBox(height: 2),
                    AnimatedSwitcher(
                      duration: Motion.medium,
                      transitionBuilder: (c, a) => FadeTransition(
                        opacity: a,
                        child: SlideTransition(
                          position: Tween(begin: const Offset(0, 0.4), end: Offset.zero).animate(a),
                          child: c,
                        ),
                      ),
                      child: Text(
                        total == 0 ? 'Nothing planned' : (done == total ? 'All $total done!' : '$done of $total done'),
                        key: ValueKey('$done/$total'),
                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: Colors.white),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0x33FFFFFF),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(LucideIcons.flame, size: 14, color: Colors.white),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              streak == 0 ? 'Start a streak today' : '$streak-day streak',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: Colors.white),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tipCard(AppState s) {
    if (!s.showTip) return const SizedBox(height: 0);
    return AppCard(
      margin: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      radius: 18,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      onTap: () {
        s.dismissTip(); // seen it: gone until tomorrow's tip
        openNudge(context);
      },
      child: Row(
        children: [
          const IconBox(icon: LucideIcons.sparkles)
              .animate(onPlay: (c) => c.repeat(reverse: true))
              .scaleXY(begin: 1, end: 1.08, duration: 1400.ms, curve: Curves.easeInOut),
          const SizedBox(width: 12),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  const TextSpan(
                    text: 'Nudge: ',
                    style: TextStyle(fontWeight: FontWeight.w600, color: AppColors.text),
                  ),
                  TextSpan(text: s.tip),
                ],
              ),
              style: const TextStyle(fontSize: 13, height: 1.45, color: AppColors.textBody),
            ),
          ),
          const SizedBox(width: 6),
          const Icon(LucideIcons.chevronRight, size: 16, color: AppColors.faint),
        ],
      ),
    );
  }
}

class _TaskRow extends StatelessWidget {
  final Item item;
  final DateTime day;
  final bool done;
  final bool highlighted;
  const _TaskRow({super.key, required this.item, required this.day, required this.done, this.highlighted = false});

  @override
  Widget build(BuildContext context) {
    final s = context.read<AppState>();
    final repeats = RepeatRule.parse(item.repeatRule).repeats;
    return Dismissible(
      key: ValueKey('dismiss-${item.id}-${dateKey(day)}'),
      background: _swipeBg(LucideIcons.arrowRight, 'Tomorrow', AppColors.primary, Alignment.centerLeft),
      secondaryBackground: _swipeBg(LucideIcons.trash2, 'Delete', AppColors.pink, Alignment.centerRight),
      confirmDismiss: (dir) async {
        if (dir == DismissDirection.startToEnd) {
          if (repeats) {
            showSnack(context, 'Repeating items stay on their days');
            return false;
          }
          await s.moveToNextDay(item, day);
          if (context.mounted) showSnack(context, 'Moved "${item.title}" to the next day');
          return true;
        }
        final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('Delete this?'),
            content: Text(
              repeats
                  ? '"${item.title}" repeats. Deleting removes it from every day, with its history.'
                  : 'Delete "${item.title}"?',
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
              TextButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Delete', style: TextStyle(color: AppColors.red)),
              ),
            ],
          ),
        );
        if (ok == true) {
          await s.deleteItem(item);
          return true;
        }
        return false;
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: highlighted ? AppColors.pink : Colors.transparent, width: 2),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => openNewTask(context, item: item),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  _TickBox(
                    done: done,
                    onTap: (boxContext) {
                      final willBeDone = !done;
                      final rest = s.dueOn(day).where((i) => i.id != item.id);
                      final completesDay = willBeDone && rest.every((i) => s.done(i, day));
                      if (willBeDone) {
                        HapticFeedback.lightImpact();
                        burstFrom(boxContext);
                        if (completesDay) {
                          Future.delayed(const Duration(milliseconds: 250), () {
                            if (context.mounted) confetti(context);
                          });
                        }
                      } else {
                        HapticFeedback.selectionClick();
                      }
                      s.toggleDone(item, day);
                    },
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AnimatedStrikeText(
                          item.title,
                          struck: done,
                          style: const TextStyle(
                            fontFamily: 'Poppins',
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: AppColors.text,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Text(item.time == null ? 'All day' : formatTime12(item.time!), style: AppText.tiny),
                            const SizedBox(width: 8),
                            Flexible(child: TagChip(item.tag)),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (item.voiceClipPath != null)
                    const Padding(
                      padding: EdgeInsets.only(left: 8),
                      child: Icon(
                        LucideIcons.audioLines,
                        size: 18,
                        color: AppColors.primary,
                        semanticLabel: 'Has a voice note',
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _swipeBg(IconData icon, String label, Color color, Alignment align) => Container(
    alignment: align,
    padding: const EdgeInsets.symmetric(horizontal: 20),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(18)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: color, size: 18),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 13),
        ),
      ],
    ),
  );
}

/// An "every N hours" reminder: no check box, tap to edit.
class _IntervalRow extends StatelessWidget {
  final Item item;
  final String summary;
  final bool highlighted;
  const _IntervalRow({super.key, required this.item, required this.summary, this.highlighted = false});

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: highlighted ? AppColors.pink : Colors.transparent, width: 2),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => openNewTask(context, item: item),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                const IconBox(icon: LucideIcons.bellRing),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'Poppins',
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: AppColors.text,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(summary, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.tiny),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                const Icon(LucideIcons.chevronRight, size: 16, color: AppColors.faint),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Check box that bounces, fills with the gradient and draws its tick.
class _TickBox extends StatefulWidget {
  final bool done;
  final void Function(BuildContext boxContext) onTap;
  const _TickBox({required this.done, required this.onTap});

  @override
  State<_TickBox> createState() => _TickBoxState();
}

class _TickBoxState extends State<_TickBox> with SingleTickerProviderStateMixin {
  late final AnimationController _pop = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));

  @override
  void didUpdateWidget(covariant _TickBox old) {
    super.didUpdateWidget(old);
    if (widget.done != old.done && !reduceMotion(context)) _pop.forward(from: 0);
  }

  @override
  void dispose() {
    _pop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final done = widget.done;
    return Semantics(
      checked: done,
      button: true,
      label: done ? 'Mark not done' : 'Mark done',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onTap(context),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: AnimatedBuilder(
            animation: _pop,
            builder: (_, child) {
              // squash then overshoot
              final t = _pop.value;
              final scale = t == 0
                  ? 1.0
                  : (t < 0.25 ? 1 - 0.25 * (t / 0.25) : 0.75 + 0.25 * Curves.elasticOut.transform((t - 0.25) / 0.75));
              return Transform.scale(scale: scale, child: child);
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                gradient: done ? AppGradients.button : null,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: done ? Colors.transparent : const Color(0xFFC9C9DE), width: 2),
                boxShadow: done
                    ? const [BoxShadow(color: Color(0x406C6CF0), blurRadius: 10, offset: Offset(0, 4))]
                    : null,
              ),
              child: Center(child: DrawnCheck(visible: done, size: 18)),
            ),
          ),
        ),
      ),
    );
  }
}
