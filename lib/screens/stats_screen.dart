import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../data/models.dart';
import '../logic/stats.dart';
import '../routes.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/motion.dart';
import 'shell.dart';

// Colours from docs/designs/Stats.dc.html.
const _barSoft = Color(0xFFD9D6FB);
const _barEmpty = Color(0xFFF0EFF9);
const _upGreen = Color(0xFF1F8A5B);
const _linkPurple = Color(0xFF4B4BD6);

/// Habit map shades: index 0 = -1 (future / nothing due), then 0..3.
const _shadeBg = [Color(0xFFF1F1F7), Color(0xFFE8E7FA), Color(0xFFC9C5F7), Color(0xFFA8A2F2), Color(0xFF5E5BE0)];
const _shadeFg = [AppColors.faint, AppColors.muted, Color(0xFF3B3D52), AppColors.text, Colors.white];

class StatsScreen extends StatefulWidget {
  const StatsScreen({super.key});
  @override
  State<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends State<StatsScreen> {
  int _mode = 0; // 0 = week, 1 = month
  int _offset = 0; // 0 = current period, -1 = previous, ...
  int _dir = 1; // direction of the last navigation, for slide transitions

  bool get _week => _mode == 0;

  /// First and last day of the period [offset] steps from the current one.
  (DateTime, DateTime) _range(DateTime today, int offset) {
    if (_week) {
      final mon = addDays(weekStart(today), offset * 7);
      return (mon, addDays(mon, 6));
    }
    final m = DateTime(today.year, today.month + offset, 1);
    return (m, DateTime(m.year, m.month + 1, 0));
  }

  String _rangeLabel(DateTime from, DateTime to, DateTime today) {
    if (!_week) return '${monthLongNames[from.month - 1]} ${from.year}';
    final yearSuffix = to.year == today.year ? '' : ' ${to.year}';
    final span = from.month == to.month
        ? '${from.day} – ${to.day} ${monthNames[to.month - 1]}$yearSuffix'
        : '${from.day} ${monthNames[from.month - 1]}${from.year != to.year ? ' ${from.year}' : ''} – '
            '${to.day} ${monthNames[to.month - 1]}$yearSuffix';
    if (_offset == 0) return 'This week · $span';
    if (_offset == -1) return 'Last week · $span';
    return span;
  }

  DateTime? _earliest(List<Item> items) {
    DateTime? e;
    for (final it in items) {
      final d = parseDateKey(it.date);
      if (e == null || d.isBefore(e)) e = d;
    }
    return e;
  }

  void _setMode(int m) {
    if (m == _mode) return;
    setState(() {
      _dir = m > _mode ? 1 : -1;
      _mode = m;
      _offset = 0;
    });
  }

  void _step(int d) => setState(() {
        _dir = d;
        _offset += d;
      });

  /// Cross-fades [child] when [key] changes, sliding in the direction of
  /// the last navigation (‹ › or Week/Month).
  Widget _swap(Key key, Widget child) {
    final dir = _dir;
    return AnimatedSwitcher(
      duration: reduceMotion(context) ? Duration.zero : Motion.medium,
      switchInCurve: Motion.emphasized,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (cur, prev) => Stack(alignment: Alignment.topCenter, children: [...prev, ?cur]),
      transitionBuilder: (c, a) {
        final dx = (c.key == key ? 0.08 : -0.08) * dir;
        return FadeTransition(
          opacity: a,
          child: SlideTransition(position: Tween(begin: Offset(dx, 0), end: Offset.zero).animate(a), child: c),
        );
      },
      child: KeyedSubtree(key: key, child: child),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final today = s.today;
    final items = s.items;
    final idx = s.idx;
    final hasData = items.isNotEmpty;

    final (from, to) = _range(today, _offset);
    final (pFrom, pTo) = _range(today, _offset - 1);
    final cur = periodStats(items, idx, from, to, today);
    final prev = periodStats(items, idx, pFrom, pTo, today);
    final change = percentChange(cur, prev);

    final earliest = _earliest(items);
    final canBack = earliest != null && from.isAfter(earliest);
    final canForward = _offset < 0;

    final bars = _week
        ? weekBars(items, idx, from, today)
        : monthBars(items, idx, from, today);
    // Highlight today's bar, or the viewed month (always the last bar).
    final highlight = _week ? bars.indexWhere((b) => b.current) : bars.length - 1;

    // Habit map: the viewed month, or in week view the month of the last
    // day of the week that has happened.
    final mapDay = _week ? (to.isAfter(today) ? today : to) : from;
    final mapMonth = DateTime(mapDay.year, mapDay.month, 1);

    final bottom = kBottomBarSpace + MediaQuery.paddingOf(context).bottom + 8;

    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(from, to, today, canBack, canForward).entrance(context, index: 0),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: SegmentedSwitch(labels: const ['Week', 'Month'], index: _mode, onChanged: _setMode),
          ).entrance(context, index: 1),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(20, 14, 20, bottom),
              children: [
                _tiles(hasData, cur, change, s.overall, from, to, today).entrance(context, index: 2),
                const SizedBox(height: 14),
                if (!hasData)
                  AppCard(
                    radius: 22,
                    child: EmptyState(
                      icon: LucideIcons.chartNoAxesColumn,
                      title: 'No stats yet',
                      hint: 'Add a task or a habit and tick it off. Your weeks and months will show up here.',
                      action: SizedBox(
                        width: 200,
                        child: GradientButton(
                          label: 'Add a task',
                          icon: LucideIcons.plus,
                          height: 48,
                          radius: 14,
                          onPressed: () => openNewTask(context),
                        ),
                      ),
                    ),
                  ).entrance(context, index: 3)
                else ...[
                  _swap(ValueKey('chart-$_mode:$_offset'), _chartCard(s, bars, highlight, from, to, today))
                      .entrance(context, index: 3),
                  const SizedBox(height: 14),
                  _swap(ValueKey('map-${dateKey(mapMonth)}'), _HabitMap(s: s, month: mapMonth, today: today))
                      .entrance(context, index: 4),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _header(DateTime from, DateTime to, DateTime today, bool canBack, bool canForward) {
    final unit = _week ? 'week' : 'month';
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Your stats', style: AppText.screenTitle),
            const SizedBox(height: 2),
            AnimatedSwitcher(
              duration: reduceMotion(context) ? Duration.zero : Motion.fast,
              layoutBuilder: (cur, prev) => Stack(alignment: Alignment.centerLeft, children: [...prev, ?cur]),
              child: Text(_rangeLabel(from, to, today),
                  key: ValueKey(_rangeLabel(from, to, today)),
                  style: AppText.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
            ),
          ]),
        ),
        const SizedBox(width: 8),
        _arrow(LucideIcons.chevronLeft, 'Previous $unit', canBack ? () => _step(-1) : null),
        const SizedBox(width: 8),
        _arrow(LucideIcons.chevronRight, 'Next $unit', canForward ? () => _step(1) : null),
      ]),
    );
  }

  Widget _arrow(IconData icon, String label, VoidCallback? onTap) => Semantics(
        button: true,
        enabled: onTap != null,
        label: label,
        onTap: onTap,
        excludeSemantics: true,
        child: SquareIconButton(
          icon: icon,
          size: 44,
          onTap: onTap,
          color: onTap == null ? const Color(0xFFC9CAE0) : AppColors.text,
        ),
      );

  Widget _tiles(bool hasData, PeriodStats cur, int? change, int streak, DateTime from, DateTime to, DateTime today) {
    final pct = cur.percent;
    String? changeText;
    Color changeColor = AppColors.muted;
    if (hasData && change != null) {
      final vs = _week ? 'last week' : monthNames[DateTime(from.year, from.month - 1, 1).month - 1];
      if (change > 0) {
        changeText = '+$change% vs $vs';
        changeColor = _upGreen;
      } else if (change < 0) {
        changeText = '$change% vs $vs';
        changeColor = AppColors.red;
      } else {
        changeText = 'Same as $vs';
      }
    }
    final isCurrent = !to.isBefore(today);
    final open = cur.open;
    final tasksNote = !hasData || cur.due == 0
        ? 'nothing due yet'
        : open == 0
            ? 'all done'
            : isCurrent
                ? '$open still open'
                : '$open missed';

    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: _Tile(
            label: 'Done',
            value: hasData && pct != null ? _CountIn(pct, suffix: '%', style: _Tile.valueStyle) : _Tile.dash,
            note: changeText,
            noteColor: changeColor,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _Tile(
            label: 'Tasks',
            value: hasData && cur.due > 0 ? _CountIn(cur.done, suffix: '/${cur.due}', style: _Tile.valueStyle) : _Tile.dash,
            note: tasksNote,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _Tile(
            label: 'Streak',
            value: hasData ? _CountIn(streak, style: _Tile.valueStyle) : _Tile.dash,
            note: streak == 1 ? 'day in a row' : 'days in a row',
          ),
        ),
      ]),
    );
  }

  Widget _chartCard(AppState s, List<Bar> bars, int highlight, DateTime from, DateTime to, DateTime today) {
    final insight = localInsight(s.items, s.idx, from, to, today);
    return AppCard(
      radius: 22,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          Expanded(child: Text('Tasks completed', style: AppText.cardTitle)),
          Text('% of planned', style: AppText.tiny),
        ]),
        const SizedBox(height: 14),
        _BarChart(bars: bars, highlight: highlight),
        const SizedBox(height: 14),
        _slideIn(Material(
          color: AppColors.background,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => openNudge(context, ask: _week ? 'Explain my stats for this week' : 'Explain my stats for this month'),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(children: [
                const Icon(LucideIcons.sparkles, size: 18, color: AppColors.red),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(insight, style: const TextStyle(fontSize: 12, height: 1.45, color: AppColors.textBody)),
                ),
                const SizedBox(width: 6),
                const Icon(LucideIcons.chevronRight, size: 16, color: AppColors.faint),
              ]),
            ),
          ),
        )),
      ]),
    );
  }

  /// Insight row: slides in after the bars have mostly grown.
  Widget _slideIn(Widget child) {
    if (reduceMotion(context)) return child;
    return child
        .animate()
        .fadeIn(delay: 380.ms, duration: 360.ms, curve: Curves.easeOut)
        .slideX(begin: 0.06, end: 0, duration: 520.ms, curve: Motion.emphasized);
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
      duration: const Duration(milliseconds: 800),
      curve: Curves.easeOutCubic,
      builder: (_, v, _) => Text('${v.round()}$suffix', style: style),
    );
  }
}

class _Tile extends StatelessWidget {
  static const valueStyle = TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: AppColors.text);
  static const dash = Text('–', style: valueStyle);

  final String label;
  final Widget value;
  final String? note;
  final Color noteColor;
  const _Tile({required this.label, required this.value, this.note, this.noteColor = AppColors.muted});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(18)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: AppText.tiny, maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: value,
          ),
          if (note != null)
            Text(note!, style: TextStyle(fontSize: 11, height: 1.4, fontWeight: FontWeight.w500, color: noteColor)),
        ]),
      );
}

/// The bar chart. Bars grow from 0 with a stagger every time it is built for
/// a new period (the parent keys it on the period); % labels fade in once
/// their bar is mostly up.
class _BarChart extends StatefulWidget {
  final List<Bar> bars;
  final int highlight;
  const _BarChart({required this.bars, required this.highlight});

  @override
  State<_BarChart> createState() => _BarChartState();
}

class _BarChartState extends State<_BarChart> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 950));
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (reduceMotion(context)) {
      _c.value = 1;
    } else if (!_started) {
      _c.forward();
    }
    _started = true;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bars = widget.bars;
    final n = bars.length;
    return SizedBox(
      height: 164,
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (var i = 0; i < n; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: () {
              // Start after a short beat, then stagger across the bars.
              final start = 0.08 + (n <= 1 ? 0 : 0.32 * i / (n - 1));
              final end = start + 0.6;
              return _BarColumn(
                bar: bars[i],
                highlighted: i == widget.highlight,
                grow: _c.drive(CurveTween(curve: Interval(start, end, curve: Motion.emphasized))),
                labelIn: _c.drive(CurveTween(curve: Interval(start + 0.3, (start + 0.55).clamp(0, 1), curve: Curves.easeOut))),
              );
            }(),
          ),
        ],
      ]),
    );
  }
}

class _BarColumn extends StatelessWidget {
  final Bar bar;
  final bool highlighted;
  final Animation<double> grow;
  final Animation<double> labelIn;
  const _BarColumn({required this.bar, required this.highlighted, required this.grow, required this.labelIn});

  @override
  Widget build(BuildContext context) {
    final v = bar.percent;
    final empty = v == null;
    // Same scale as the design: 1.1px per %, at least a 10px stub.
    final h = empty ? 10.0 : (v * 1.1).clamp(10.0, 110.0);
    final spoken = empty ? (bar.future ? 'not yet' : 'nothing planned') : '$v percent';
    final radius = BorderRadius.circular(10);
    Widget fill = DecoratedBox(
      decoration: BoxDecoration(
        color: empty ? _barEmpty : (highlighted ? null : _barSoft),
        gradient: !empty && highlighted
            ? const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [AppColors.primaryLight, AppColors.primary],
              )
            : null,
        borderRadius: radius,
      ),
      child: const SizedBox.expand(),
    );
    if (!empty && highlighted) {
      fill = Sheen(borderRadius: radius, period: const Duration(milliseconds: 3600), child: fill);
    }
    return Semantics(
      label: '${bar.label}, $spoken',
      excludeSemantics: true,
      child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
        FadeTransition(
          opacity: labelIn,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(empty ? '–' : '$v%',
                style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: AppColors.textBody)),
          ),
        ),
        const SizedBox(height: 6),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 30),
          // Data changes (same period) tween the height; [grow] scales it in
          // from 0 when the period is first shown.
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: h),
            duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 350),
            curve: Curves.easeOutCubic,
            child: fill,
            builder: (_, hv, child) => AnimatedBuilder(
              animation: grow,
              child: child,
              builder: (_, child) => SizedBox(height: hv * grow.value, child: child),
            ),
          ),
        ),
        const SizedBox(height: 6),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            bar.label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: highlighted ? FontWeight.w600 : FontWeight.w400,
              color: highlighted ? _linkPurple : AppColors.muted,
            ),
          ),
        ),
      ]),
    );
  }
}

/// Month grid of habit days. Cells pop in with a diagonal wave (row + column)
/// and today's pink outline gently pulses.
class _HabitMap extends StatefulWidget {
  final AppState s;
  final DateTime month; // first day of the month
  final DateTime today;
  const _HabitMap({required this.s, required this.month, required this.today});

  @override
  State<_HabitMap> createState() => _HabitMapState();
}

class _HabitMapState extends State<_HabitMap> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1000));
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (reduceMotion(context)) {
      _c.value = 1;
    } else if (!_started) {
      _c.forward();
    }
    _started = true;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  /// Pop-in for the cell at row [r], column [c].
  Widget _wave(int r, int c, Widget child) {
    final start = 0.045 * (r + c);
    final scale = _c.drive(Tween(begin: 0.4, end: 1.0).chain(
        CurveTween(curve: Interval(start, (start + 0.45).clamp(0, 1), curve: Curves.easeOutBack))));
    final fade = _c.drive(CurveTween(curve: Interval(start, (start + 0.25).clamp(0, 1), curve: Curves.easeOut)));
    return FadeTransition(opacity: fade, child: ScaleTransition(scale: scale, child: child));
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    final month = widget.month;
    final today = widget.today;
    final reduce = reduceMotion(context);
    final (good, counted) = goodDaysInMonth(s.items, s.idx, month, today);
    final days = DateTime(month.year, month.month + 1, 0).day;
    final lead = month.weekday - 1; // Mon-first
    final rows = ((lead + days) / 7).ceil();
    final title = '${monthLongNames[month.month - 1]}${month.year == today.year ? '' : ' ${month.year}'} habit map';

    Widget cell(int n) {
      final d = DateTime(month.year, month.month, n);
      final shade = habitShade(s.items, s.idx, d, today);
      final isToday = sameDay(d, today);
      final box = Container(
        height: isToday ? 26 : 32,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: _shadeBg[shade + 1], borderRadius: BorderRadius.circular(isToday ? 7 : 9)),
        child: Text('$n', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: _shadeFg[shade + 1])),
      );
      final level = shade < 0 ? 'no habits' : ['no habits done', 'a few habits done', 'some habits done', 'most habits done'][shade];
      final outlined = Container(
        height: 32,
        padding: const EdgeInsets.all(1),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.pink, width: 2),
        ),
        child: box,
      );
      return Semantics(
        label: '${monthLongNames[month.month - 1]} $n${isToday ? ', today' : ''}, $level',
        excludeSemantics: true,
        child: !isToday
            ? box
            : reduce
                ? outlined
                : Stack(clipBehavior: Clip.none, children: [
                    // Soft pink ring that expands and fades behind the outline.
                    Positioned.fill(
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: AppColors.pink, width: 2),
                          ),
                        )
                            .animate(onPlay: (c) => c.repeat())
                            .scaleXY(begin: 1, end: 1.22, delay: 700.ms, duration: 1500.ms, curve: Curves.easeOutCubic)
                            .fade(begin: 0.7, end: 0, duration: 1500.ms, curve: Curves.easeOut),
                      ),
                    ),
                    outlined,
                  ]),
      );
    }

    const names = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    return AppCard(
      radius: 22,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          Expanded(child: Text(title, style: AppText.cardTitle, maxLines: 1, overflow: TextOverflow.ellipsis)),
          const SizedBox(width: 8),
          Text(counted == 0 ? 'No days yet' : '$good of $counted ${counted == 1 ? 'day' : 'days'} good', style: AppText.tiny),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          for (var c = 0; c < 7; c++) ...[
            if (c > 0) const SizedBox(width: 6),
            Expanded(
              child: Text(names[c],
                  textAlign: TextAlign.center, style: const TextStyle(fontSize: 10, color: AppColors.muted)),
            ),
          ],
        ]),
        for (var r = 0; r < rows; r++) ...[
          const SizedBox(height: 6),
          Row(children: [
            for (var c = 0; c < 7; c++) ...[
              if (c > 0) const SizedBox(width: 6),
              Expanded(
                child: () {
                  final n = r * 7 + c - lead + 1;
                  return n < 1 || n > days ? const SizedBox(height: 32) : _wave(r, c, cell(n));
                }(),
              ),
            ],
          ]),
        ],
        const SizedBox(height: 12),
        ExcludeSemantics(
          child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            const Text('Less', style: TextStyle(fontSize: 10, color: AppColors.muted)),
            for (var i = 1; i <= 4; i++) ...[
              const SizedBox(width: 5),
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(color: _shadeBg[i], borderRadius: BorderRadius.circular(4)),
              ),
            ],
            const SizedBox(width: 5),
            const Text('More', style: TextStyle(fontSize: 10, color: AppColors.muted)),
          ]),
        ),
      ]),
    );
  }
}
