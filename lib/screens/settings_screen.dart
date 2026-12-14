import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../ai/llm_client.dart';
import '../logic/draft_item.dart';
import '../notify/reminders.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/motion.dart';

const _linkInk = Color(0xFF4B4BD6);
const _outline = Color(0xFFD9D6FB);
const _okText = Color(0xFF1F8A5B);

/// Settings: name and day times, the free AI service, reminders, about.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _name = TextEditingController();
  final _nameFocus = FocusNode();
  final _key = TextEditingController();
  final _model = TextEditingController();

  bool _showKey = false;
  bool _saving = false;
  bool _testing = false;
  bool _fetching = false;
  String? _testResult; // null = not tested yet
  bool _testOk = false;
  int _testSeq = 0; // replays the result animation for each new result
  late final AppState _state;

  @override
  void initState() {
    super.initState();
    _state = context.read<AppState>();
    _name.text = _state.name;
    _loadAiFields(_state);
    _nameFocus.addListener(_onNameFocus);
    _key.addListener(_changed);
    _model.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _onNameFocus() {
    if (!_nameFocus.hasFocus) _saveName();
  }

  void _loadAiFields(AppState s) {
    _key.text = s.apiKey;
    _model.text = s.aiModel;
    _testResult = null;
  }

  @override
  void dispose() {
    _nameFocus.removeListener(_onNameFocus);
    _key.removeListener(_changed);
    _model.removeListener(_changed);
    // Save a changed name when leaving without pressing done.
    final t = _name.text.trim();
    if (t.isNotEmpty && t != _state.name) _state.saveName(t);
    _name.dispose();
    _nameFocus.dispose();
    _key.dispose();
    _model.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ you

  Future<void> _saveName() async {
    final s = _state;
    final t = _name.text.trim();
    if (t.isEmpty) {
      _name.text = s.name;
      if (mounted) showSnack(context, "Your name can't be empty");
      return;
    }
    if (t == s.name) return;
    await s.saveName(t);
    if (mounted) showSnack(context, 'Name saved');
  }

  Future<void> _pickTime({required bool wake}) async {
    final s = context.read<AppState>();
    final cur = wake ? (s.user?.wakeTime ?? '07:00') : (s.user?.sleepTime ?? '23:00');
    final p = cur.split(':');
    final picked = await showTimePicker(
      context: context,
      helpText: wake ? 'Wake-up time' : 'Bedtime',
      initialTime: TimeOfDay(hour: int.tryParse(p[0]) ?? 7, minute: p.length > 1 ? int.tryParse(p[1]) ?? 0 : 0),
    );
    if (picked == null) return;
    final hhmm = '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
    if (wake) {
      await s.saveSleep(wake: hhmm);
    } else {
      await s.saveSleep(sleep: hhmm);
    }
  }

  // ------------------------------------------------------------ AI

  bool get _dirty {
    final s = context.read<AppState>();
    return _key.text.trim() != s.apiKey.trim() ||
        (_model.text.trim().isEmpty ? s.aiProvider.defaultModel : _model.text.trim()) != s.aiModel;
  }

  /// Free-cost guard: on OpenRouter only ":free" models cost nothing.
  String? _costProblem(AppState s) {
    final m = _model.text.trim();
    if (s.aiProvider.id == 'openrouter' && m.isNotEmpty && !m.endsWith(':free')) {
      return 'Pick a model ending in ":free" so it stays free.';
    }
    return null;
  }

  Future<void> _selectProvider(AiProvider p) async {
    final s = context.read<AppState>();
    if (p.id == s.aiProvider.id) return;
    await s.selectProvider(p);
    if (!mounted) return;
    _loadAiFields(s);
    setState(() {});
  }

  /// Saves the key and model. Returns false if not saved.
  Future<bool> _saveAi({bool quiet = false}) async {
    final s = context.read<AppState>();
    final problem = _costProblem(s);
    if (problem != null) {
      showSnack(context, problem);
      return false;
    }
    setState(() => _saving = true);
    await s.saveAiSettings(apiKey: _key.text, model: _model.text);
    if (!mounted) return false;
    setState(() {
      _saving = false;
      _model.text = s.aiModel;
    });
    if (!quiet) showSnack(context, s.aiReady ? 'Saved' : 'Saved. Add a key to turn Nudge on.');
    return true;
  }

  Future<void> _test() async {
    FocusScope.of(context).unfocus();
    final s = context.read<AppState>();
    if (_key.text.trim().isEmpty) {
      setState(() {
        _testOk = false;
        _testResult = 'Paste your key first.';
        _testSeq++;
      });
      return;
    }
    if (_dirty && !await _saveAi(quiet: true)) return;
    if (!mounted) return;
    setState(() {
      _testing = true;
      _testResult = null;
    });
    final err = await s.testAi();
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testOk = err == null;
      _testResult = err ?? 'Nudge is ready';
      _testSeq++;
    });
    if (err == null) s.loadTip(force: true);
  }

  Future<void> _fetchModels() async {
    FocusScope.of(context).unfocus();
    final s = context.read<AppState>();
    if (_key.text.trim().isEmpty) {
      showSnack(context, 'Paste your key first');
      return;
    }
    // The list comes from the provider with the saved key, so save the key.
    if (_key.text.trim() != s.apiKey) {
      final model = _costProblem(s) == null ? _model.text : '';
      await s.saveAiSettings(apiKey: _key.text, model: model);
      if (!mounted) return;
      _model.text = s.aiModel;
    }
    setState(() => _fetching = true);
    List<String> models;
    try {
      models = await s.fetchModels();
    } on LlmException catch (e) {
      if (!mounted) return;
      setState(() => _fetching = false);
      showSnack(context, e.friendly);
      return;
    } catch (_) {
      if (!mounted) return;
      setState(() => _fetching = false);
      showSnack(context, "Couldn't load the model list. Try again.");
      return;
    }
    if (!mounted) return;
    setState(() => _fetching = false);
    if (models.isEmpty) {
      showSnack(context, 'No free models found');
      return;
    }
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _ModelSheet(models: models, current: _model.text.trim()),
    );
    if (picked == null || !mounted) return;
    _model.text = picked;
    if (await _saveAi(quiet: true) && mounted) showSnack(context, 'Model set');
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final t = data?.text?.trim() ?? '';
    if (!mounted) return;
    if (t.isEmpty) {
      showSnack(context, 'Clipboard is empty');
      return;
    }
    _key.text = t;
  }

  Future<void> _copyLink(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) showSnack(context, 'Link copied, open it in your browser');
  }

  // ------------------------------------------------------------ reminders

  Future<void> _allowNotifications() async {
    final r = context.read<AppState>().reminders;
    if (r == null) return;
    final ok = await r.requestPermissions();
    if (!mounted) return;
    setState(() {});
    showSnack(context, ok ? 'Notifications are on' : "Turn on notifications for Nudge in your phone's Settings");
  }

  Future<void> _allowExact() async {
    final r = context.read<AppState>().reminders;
    if (r == null) return;
    await r.requestExactAlarms();
    if (!mounted) return;
    setState(() {});
    showSnack(context, r.exactAllowed ? 'Exact timing is on' : 'Exact timing is still off');
  }

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();

    return Scaffold(
      backgroundColor: AppColors.background,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        bottom: false,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () => FocusScope.of(context).unfocus(),
          child: ListView(
            padding: EdgeInsets.fromLTRB(20, 12, 20, 32 + MediaQuery.paddingOf(context).bottom),
            children: [
              for (final (i, w) in <Widget>[
                Row(
                  children: [
                    SquareIconButton(
                      icon: LucideIcons.chevronLeft,
                      tooltip: 'Back',
                      onTap: () => Navigator.maybePop(context),
                    ),
                    const SizedBox(width: 14),
                    const Expanded(child: Text('Settings', style: AppText.screenTitle)),
                  ],
                ),
                _overline('YOU'),
                _youCard(s),
                _overline('NUDGE AI (FREE)'),
                _aiCard(s),
                _overline('REMINDERS'),
                _remindersCard(s),
                _overline('ABOUT'),
                _aboutCard(),
              ].indexed)
                w.entrance(context, index: i),
            ],
          ),
        ),
      ),
    );
  }

  Widget _overline(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 24, 4, 8),
    child: Text(t, style: AppText.overline),
  );

  Widget _youCard(AppState s) => AppCard(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Field(
          label: 'Your name',
          child: TextField(
            controller: _name,
            focusNode: _nameFocus,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _nameFocus.unfocus(),
            style: const TextStyle(fontSize: 15, color: AppColors.text),
            decoration: _plainInput('Type your name'),
          ),
        ),
        const SizedBox(height: 6),
        _TimeRow(
          icon: LucideIcons.sun,
          iconBg: AppColors.softOrange,
          iconColor: AppColors.streakOrange,
          label: 'Wake up',
          value: formatTime12(s.user?.wakeTime ?? '07:00'),
          onTap: () => _pickTime(wake: true),
        ),
        const Divider(height: 1, color: AppColors.divider),
        _TimeRow(
          icon: LucideIcons.moon,
          iconBg: AppColors.softPurple,
          iconColor: AppColors.primaryDark,
          label: 'Bedtime',
          value: formatTime12(s.user?.sleepTime ?? '23:00'),
          onTap: () => _pickTime(wake: false),
        ),
      ],
    ),
  );

  Widget _aiCard(AppState s) {
    final p = s.aiProvider;
    final problem = _costProblem(s);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _StatusPill(ready: s.aiReady),
          const SizedBox(height: 12),
          const Text(
            'Nudge uses a free AI service. Pick one, create a free key (no card needed) and paste it here. '
            'Your tasks stay on this phone; only what a request needs is sent.',
            style: TextStyle(fontSize: 13, height: 1.5, color: AppColors.textBody),
          ),
          const SizedBox(height: 16),
          const Text('Service', style: AppText.label),
          const SizedBox(height: 8),
          for (final ap in aiProviders) ...[
            _ProviderCard(provider: ap, selected: ap.id == p.id, onTap: () => _selectProvider(ap)),
            const SizedBox(height: 8),
          ],
          const SizedBox(height: 4),
          // Get a key
          Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
            decoration: BoxDecoration(color: AppColors.softPurple, borderRadius: BorderRadius.circular(14)),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Get a free ${p.name.split(' (').first} key',
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text),
                      ),
                      const SizedBox(height: 2),
                      SelectableText(p.keyUrl, style: const TextStyle(fontSize: 12, color: _linkInk)),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Copy link',
                  onPressed: () => _copyLink(p.keyUrl),
                  icon: const Icon(LucideIcons.copy, size: 18, color: _linkInk),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _Field(
            label: 'API key',
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _key,
                    obscureText: !_showKey,
                    autocorrect: false,
                    enableSuggestions: false,
                    textInputAction: TextInputAction.done,
                    style: const TextStyle(fontSize: 14, color: AppColors.text),
                    decoration: _plainInput('Paste your key'),
                  ),
                ),
                IconButton(
                  tooltip: _showKey ? 'Hide key' : 'Show key',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() => _showKey = !_showKey),
                  icon: Icon(_showKey ? LucideIcons.eyeOff : LucideIcons.eye, size: 18, color: AppColors.muted),
                ),
                IconButton(
                  tooltip: 'Paste key',
                  visualDensity: VisualDensity.compact,
                  onPressed: _paste,
                  icon: const Icon(LucideIcons.clipboardPaste, size: 18, color: AppColors.muted),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          _Field(
            label: 'Model',
            child: TextField(
              controller: _model,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.done,
              style: const TextStyle(fontSize: 14, color: AppColors.text),
              decoration: _plainInput(p.defaultModel),
            ),
          ),
          if (problem != null) ...[
            const SizedBox(height: 6),
            Text(problem, style: const TextStyle(fontSize: 12, color: AppColors.red)),
          ],
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: _OutlineButton(
              label: _fetching ? 'Loading…' : 'Fetch models',
              icon: LucideIcons.list,
              onTap: _fetching ? null : _fetchModels,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _OutlineButton(
                  label: _testing ? 'Testing…' : 'Test',
                  icon: LucideIcons.zap,
                  height: 48,
                  onTap: _testing || _saving ? null : _test,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _PressScale(
                  enabled: !_testing && !_saving,
                  child: GradientButton(
                    label: 'Save',
                    height: 48,
                    radius: 14,
                    busy: _saving,
                    onPressed: _testing
                        ? null
                        : () {
                            FocusScope.of(context).unfocus();
                            _saveAi();
                          },
                  ),
                ),
              ),
            ],
          ),
          if (_dirty && _testResult == null) ...[
            const SizedBox(height: 8),
            _appear(context, const Text('Not saved yet', style: TextStyle(fontSize: 12, color: AppColors.faint))),
          ],
          if (_testResult != null) ...[
            const SizedBox(height: 12),
            _resultIn(_TestResult(ok: _testOk, text: _testResult!)),
          ],
        ],
      ),
    );
  }

  /// Test result: slides in; an error also shakes.
  Widget _resultIn(Widget result) {
    final key = ValueKey('test-$_testSeq');
    if (reduceMotion(context)) return KeyedSubtree(key: key, child: result);
    final a = result
        .animate(key: key)
        .fadeIn(duration: 260.ms)
        .slideY(begin: 0.25, end: 0, duration: 380.ms, curve: Motion.emphasized);
    return _testOk ? a : a.shakeX(delay: 120.ms, hz: 5, amount: 5, duration: 460.ms);
  }

  Widget _remindersCard(AppState s) {
    final r = s.reminders;
    if (r == null) {
      return const AppCard(child: Text('Reminders are not available on this device.', style: AppText.bodySmall));
    }
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              IconBox(icon: LucideIcons.bell, background: AppColors.softPink, color: AppColors.softPinkText),
              SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Reminders are set on this phone and work without internet.',
                  style: TextStyle(fontSize: 13, height: 1.45, color: AppColors.textBody),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _OutlineButton(
            label: 'Allow notifications',
            icon: LucideIcons.bellRing,
            height: 44,
            onTap: _allowNotifications,
          ),
          if (hasExactTimingSetting) ...[
            const SizedBox(height: 14),
            const Divider(height: 1, color: AppColors.divider),
            const SizedBox(height: 12),
            Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Exact timing',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppColors.text),
                      ),
                      SizedBox(height: 2),
                      Text('Rings at the exact minute, not a few minutes late.', style: AppText.label),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                AnimatedSwitcher(
                  duration: reduceMotion(context) ? Duration.zero : Motion.medium,
                  child: Text(
                    r.exactAllowed ? 'On' : 'Off',
                    key: ValueKey(r.exactAllowed),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: r.exactAllowed ? AppColors.softGreenText : AppColors.muted,
                    ),
                  ),
                ),
              ],
            ),
            if (!r.exactAllowed) ...[
              const SizedBox(height: 10),
              _OutlineButton(label: 'Allow exact timing', icon: LucideIcons.alarmClock, height: 44, onTap: _allowExact),
            ],
          ],
        ],
      ),
    );
  }

  Widget _aboutCard() => const AppCard(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        IconBox(icon: LucideIcons.shieldCheck, background: AppColors.softGreen, color: AppColors.softGreenText),
        SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'All your data stays on this phone. No account, no cloud.',
                style: TextStyle(fontSize: 13, height: 1.45, color: AppColors.textBody),
              ),
              SizedBox(height: 6),
              Text('Version 1.0', style: AppText.label),
            ],
          ),
        ),
      ],
    ),
  );
}

Widget _appear(BuildContext context, Widget child) {
  if (reduceMotion(context)) return child;
  return child
      .animate()
      .fadeIn(duration: 260.ms)
      .slideY(begin: 0.3, end: 0, duration: 320.ms, curve: Motion.emphasized);
}

InputDecoration _plainInput(String hint) => InputDecoration(
  isDense: true,
  border: InputBorder.none,
  hintText: hint,
  hintStyle: const TextStyle(fontSize: 14, color: AppColors.faint),
  contentPadding: const EdgeInsets.symmetric(vertical: 8),
);

// ---------------------------------------------------------------- pieces

/// Grey rounded box with a small label above the input.
class _Field extends StatelessWidget {
  final String label;
  final Widget child;
  const _Field({required this.label, required this.child});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(14, 8, 6, 4),
    decoration: BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.circular(14)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppText.tiny),
        child,
      ],
    ),
  );
}

class _TimeRow extends StatelessWidget {
  final IconData icon;
  final Color iconBg;
  final Color iconColor;
  final String label;
  final String value;
  final VoidCallback onTap;
  const _TimeRow({
    required this.icon,
    required this.iconBg,
    required this.iconColor,
    required this.label,
    required this.value,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: '$label, $value. Tap to change',
    excludeSemantics: true,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            IconBox(icon: icon, background: iconBg, color: iconColor),
            const SizedBox(width: 12),
            Expanded(
              child: Text(label, style: const TextStyle(fontSize: 14, color: AppColors.text)),
            ),
            AnimatedSwitcher(
              duration: reduceMotion(context) ? Duration.zero : Motion.medium,
              switchInCurve: Motion.emphasized,
              layoutBuilder: (current, previous) =>
                  Stack(alignment: Alignment.centerRight, children: [...previous, ?current]),
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: SlideTransition(
                  position: Tween(begin: const Offset(0, 0.5), end: Offset.zero).animate(a),
                  child: child,
                ),
              ),
              child: Text(
                value,
                key: ValueKey(value),
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.primaryDark),
              ),
            ),
            const SizedBox(width: 4),
            const Icon(LucideIcons.chevronRight, size: 18, color: AppColors.faint),
          ],
        ),
      ),
    ),
  );
}

class _StatusPill extends StatelessWidget {
  final bool ready;
  const _StatusPill({required this.ready});

  @override
  Widget build(BuildContext context) {
    final d = reduceMotion(context) ? Duration.zero : Motion.medium;
    return AnimatedContainer(
      duration: d,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: ready ? AppColors.softGreen : AppColors.softOrange,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: AnimatedContainer(
              duration: d,
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: ready ? AppColors.green : const Color(0xFFF5A524),
                shape: BoxShape.circle,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: AnimatedSize(
              duration: d,
              curve: Motion.emphasized,
              alignment: Alignment.topLeft,
              child: AnimatedSwitcher(
                duration: d,
                layoutBuilder: (current, previous) =>
                    Stack(alignment: Alignment.topLeft, children: [...previous, ?current]),
                child: ready
                    ? const Text(
                        'Ready',
                        key: ValueKey('ready'),
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _okText),
                      )
                    : const Text(
                        'Not set up — Nudge works in offline mode (voice notes still become tasks, tips come from your stats)',
                        key: ValueKey('offline'),
                        style: TextStyle(fontSize: 12.5, height: 1.45, color: AppColors.streakOrange),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProviderCard extends StatelessWidget {
  final AiProvider provider;
  final bool selected;
  final VoidCallback onTap;
  const _ProviderCard({required this.provider, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) => Semantics(
    inMutuallyExclusiveGroup: true,
    checked: selected,
    button: true,
    label: '${provider.name}. ${provider.note}',
    excludeSemantics: true,
    child: Pressable(
      scale: 0.97,
      haptic: true,
      onTap: onTap,
      child: _Bump(
        on: selected,
        child: AnimatedContainer(
          duration: reduceMotion(context) ? Duration.zero : Motion.medium,
          curve: Motion.emphasized,
          decoration: BoxDecoration(
            color: selected ? AppColors.softPurple : Colors.white,
            borderRadius: BorderRadius.circular(14),
            boxShadow: selected
                ? const [BoxShadow(color: Color(0x1F6C6CF0), blurRadius: 14, offset: Offset(0, 4))]
                : const [BoxShadow(color: Color(0x006C6CF0), blurRadius: 14, offset: Offset(0, 4))],
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? AppColors.primary : const Color(0xFFDCDCEA),
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnimatedContainer(
                  duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 380),
                  curve: Curves.easeOutBack,
                  margin: const EdgeInsets.only(top: 1),
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white,
                    border: Border.all(
                      color: selected ? AppColors.primary : const Color(0xFFC9C9D9),
                      width: selected ? 6 : 1.5,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        provider.name,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: selected ? AppColors.primaryDark : AppColors.text,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(provider.note, style: const TextStyle(fontSize: 12, height: 1.4, color: AppColors.muted)),
                    ],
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

class _OutlineButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final double height;
  const _OutlineButton({required this.label, this.icon, this.onTap, this.height = 40});

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    duration: reduceMotion(context) ? Duration.zero : Motion.fast,
    opacity: onTap == null ? 0.55 : 1,
    child: _PressScale(
      enabled: onTap != null,
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: _outline, width: 1.5),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: SizedBox(
            height: height,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (icon != null) ...[Icon(icon, size: 16, color: _linkInk), const SizedBox(width: 8)],
                  Flexible(
                    child: AnimatedSwitcher(
                      duration: reduceMotion(context) ? Duration.zero : Motion.fast,
                      child: Text(
                        label,
                        key: ValueKey(label),
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _linkInk),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _TestResult extends StatelessWidget {
  final bool ok;
  final String text;
  const _TestResult({required this.ok, required this.text});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: ok ? AppColors.softGreen : AppColors.softPink,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ok
            ? Container(
                width: 18,
                height: 18,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.softGreenText, width: 1.6),
                ),
                child: const _LateCheck(size: 13, color: AppColors.softGreenText),
              )
            : const Icon(LucideIcons.circleAlert, size: 18, color: AppColors.softPinkText),
        const SizedBox(width: 8),
        Expanded(
          child: ok
              ? Text(
                  text,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.softGreenText),
                )
              : SelectableText(
                  text,
                  style: const TextStyle(fontSize: 12.5, height: 1.45, color: AppColors.softPinkText),
                ),
        ),
      ],
    ),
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
    stroke: 2.4,
    duration: const Duration(milliseconds: 420),
  );
}

/// Springy scale bump when [on] turns true (a card being picked).
class _Bump extends StatefulWidget {
  final bool on;
  final Widget child;
  const _Bump({required this.on, required this.child});

  @override
  State<_Bump> createState() => _BumpState();
}

class _BumpState extends State<_Bump> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 560));

  @override
  void didUpdateWidget(_Bump old) {
    super.didUpdateWidget(old);
    if (widget.on && !old.on && !reduceMotion(context)) _c.forward(from: 0);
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
      return Transform.scale(scale: 1 + 0.03 * k, child: child);
    },
  );
}

/// Scales its child down while pressed and springs back, without taking the
/// tap from the button's own InkWell (uses raw pointer events).
class _PressScale extends StatefulWidget {
  final Widget child;
  final bool enabled;
  const _PressScale({required this.child, this.enabled = true});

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
        return Transform.scale(scale: 1 - 0.04 * t.clamp(0.0, 1.2), child: child);
      },
    ),
  );
}

/// Bottom sheet listing the provider's models, with a filter box.
class _ModelSheet extends StatefulWidget {
  final List<String> models;
  final String current;
  const _ModelSheet({required this.models, required this.current});
  @override
  State<_ModelSheet> createState() => _ModelSheetState();
}

class _ModelSheetState extends State<_ModelSheet> {
  final _filter = TextEditingController();
  String _q = '';

  @override
  void initState() {
    super.initState();
    _filter.addListener(_changed);
  }

  void _changed() => setState(() => _q = _filter.text.trim().toLowerCase());

  @override
  void dispose() {
    _filter.removeListener(_changed);
    _filter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final list = _q.isEmpty ? widget.models : widget.models.where((m) => m.toLowerCase().contains(_q)).toList();
    final mq = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
      child: SizedBox(
        height: mq.size.height * 0.7,
        child: Column(
          children: [
            const SizedBox(height: 12),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(color: AppColors.divider, borderRadius: BorderRadius.circular(2)),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('Pick a model', style: AppText.sectionTitle),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('${widget.models.length} free models from this service', style: AppText.label),
              ),
            ),
            if (widget.models.length > 8)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.circular(14)),
                  child: TextField(
                    controller: _filter,
                    autocorrect: false,
                    style: const TextStyle(fontSize: 14, color: AppColors.text),
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      icon: Icon(LucideIcons.search, size: 18, color: AppColors.muted),
                      hintText: 'Filter',
                      hintStyle: TextStyle(fontSize: 14, color: AppColors.faint),
                    ),
                  ),
                ),
              ),
            Expanded(
              child: list.isEmpty
                  ? const Center(child: Text('No match', style: AppText.label))
                  : ListView.builder(
                      padding: EdgeInsets.only(bottom: 12 + mq.padding.bottom),
                      itemCount: list.length,
                      itemBuilder: (_, i) {
                        final m = list[i];
                        final sel = m == widget.current;
                        return ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                          title: Text(
                            m,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: sel ? FontWeight.w600 : FontWeight.w400,
                              color: sel ? AppColors.primaryDark : AppColors.text,
                            ),
                          ),
                          trailing: sel ? const Icon(LucideIcons.check, size: 18, color: AppColors.primary) : null,
                          onTap: () => Navigator.pop(context, m),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
