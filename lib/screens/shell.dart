import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../routes.dart';
import '../theme/app_theme.dart';
import '../widgets/motion.dart';
import 'habits_screen.dart';
import 'stats_screen.dart';
import 'today_screen.dart';

/// Space screens leave at the bottom so content clears the bottom bar.
const double kBottomBarSpace = 110;

/// Main screens (Today, Stats, Habits) with the shared bottom bar. The mic
/// opens Voice note and Nudge opens the AI helper as full pages.
class Shell extends StatefulWidget {
  final int initialTab;
  const Shell({super.key, this.initialTab = 0});

  /// Lets inner screens switch tabs (e.g. "see stats").
  static ShellState? of(BuildContext context) => context.findAncestorStateOfType<ShellState>();

  @override
  State<Shell> createState() => ShellState();
}

class ShellState extends State<Shell> with SingleTickerProviderStateMixin {
  late int tab = widget.initialTab;
  // Tabs are built the first time they are shown, so their entrance
  // animations play when you first see them.
  late final Set<int> _built = {widget.initialTab};
  late final AnimationController _switch =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 340), value: 1);

  void goTo(int i) {
    if (i == tab) return;
    HapticFeedback.selectionClick();
    setState(() {
      tab = i;
      _built.add(i);
    });
    _switch.forward(from: 0);
  }

  @override
  void dispose() {
    _switch.dispose();
    super.dispose();
  }

  Widget _tab(int i, Widget w) => _built.contains(i) ? w : const SizedBox.shrink();

  @override
  Widget build(BuildContext context) {
    final curved = CurvedAnimation(parent: _switch, curve: Motion.emphasized);
    return PopScope(
      canPop: tab == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) goTo(0);
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: Stack(
          children: [
            Positioned.fill(
              child: FadeTransition(
                opacity: Tween(begin: 0.0, end: 1.0).animate(curved),
                child: SlideTransition(
                  position: Tween(begin: const Offset(0, 0.025), end: Offset.zero).animate(curved),
                  child: IndexedStack(index: tab, children: [
                    _tab(0, const TodayScreen()),
                    _tab(1, const StatsScreen()),
                    _tab(2, const HabitsScreen()),
                  ]),
                ),
              ),
            ),
            Positioned(left: 0, right: 0, bottom: 0, child: BottomBar(current: tab, onTab: goTo)),
          ],
        ),
      ),
    );
  }
}

class BottomBar extends StatelessWidget {
  final int current;
  final ValueChanged<int> onTab;
  const BottomBar({super.key, required this.current, required this.onTab});

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).padding.bottom;
    return Container(
      height: 84 + bottomInset,
      padding: EdgeInsets.fromLTRB(8, 0, 8, 10 + bottomInset),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: AppShadows.soft,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _NavItem(icon: LucideIcons.house, label: 'Today', selected: current == 0, onTap: () => onTab(0)),
          _NavItem(icon: LucideIcons.chartNoAxesColumn, label: 'Stats', selected: current == 1, onTap: () => onTab(1)),
          Transform.translate(offset: const Offset(0, -22), child: _MicButton(onTab: onTab)),
          _NavItem(icon: LucideIcons.flame, label: 'Habits', selected: current == 2, onTap: () => onTab(2)),
          Builder(
            builder: (ctx) => _NavItem(icon: LucideIcons.sparkles, label: 'Nudge', selected: false, onTap: () => openNudge(ctx)),
          ),
        ],
      ),
    );
  }
}

class _MicButton extends StatelessWidget {
  final ValueChanged<int> onTab;
  const _MicButton({required this.onTab});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Voice note',
      child: PulseGlow(
        size: 70,
        child: Pressable(
          scale: 0.9,
          haptic: true,
          onTap: () async {
            await openVoiceNote(context);
            onTab(0); // saved items show on Today
          },
          child: Container(
            width: 70,
            height: 70,
            decoration: BoxDecoration(
              gradient: AppGradients.button,
              shape: BoxShape.circle,
              border: Border.all(color: AppColors.background, width: 5),
              boxShadow: AppShadows.primary,
            ),
            child: const Icon(LucideIcons.mic, color: Colors.white, size: 26),
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _NavItem({required this.icon, required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppColors.primaryDark : AppColors.muted;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: Pressable(
        onTap: onTap,
        scale: 0.9,
        child: SizedBox(
          width: 60,
          height: 58,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            AnimatedScale(
              scale: selected ? 1.12 : 1,
              duration: const Duration(milliseconds: 420),
              curve: Motion.spring,
              child: Icon(icon, size: 22, color: color),
            ),
            const SizedBox(height: 3),
            AnimatedDefaultTextStyle(
              duration: Motion.fast,
              style: TextStyle(fontFamily: 'Poppins', fontSize: 11, color: color, fontWeight: selected ? FontWeight.w600 : FontWeight.w400),
              child: Text(label),
            ),
            const SizedBox(height: 3),
            // Sliding dot under the selected tab.
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              curve: Motion.emphasized,
              width: selected ? 16 : 0,
              height: 3,
              decoration: BoxDecoration(gradient: AppGradients.button, borderRadius: BorderRadius.circular(2)),
            ),
          ]),
        ),
      ),
    );
  }
}
