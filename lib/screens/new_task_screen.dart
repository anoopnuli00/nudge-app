import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../audio/clip_recorder.dart';
import '../data/db.dart';
import '../data/models.dart';
import '../logic/draft_item.dart';
import '../logic/interval.dart';
import '../logic/repeat_rules.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/clip_player.dart';
import '../widgets/common.dart';
import '../widgets/motion.dart';

const _types = [ItemType.task, ItemType.habit, ItemType.reminder];
const _typeLabels = ['Task', 'Habit', 'Reminder'];
const _baseCategories = ['Habit', 'Work', 'Health', 'Bills'];
const _remindChoices = <int?>[null, 0, 15, 30, 60];
const _dayLetters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
const _dayNames = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
const _line = Color(0xFFECEBF8);
const _chipBorder = Color(0xFFE1E0F0);

String _remindLabel(int? m) {
  if (m == null) return 'None';
  if (m == 0) return 'At time';
  if (m == 60) return '1 hour before';
  if (m % 60 == 0) return '${m ~/ 60} hours before';
  return '$m min before';
}

String _hhmm(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

TimeOfDay? _parseTime(String? s) {
  if (s == null) return null;
  final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(s);
  if (m == null) return null;
  final h = int.parse(m.group(1)!);
  final mi = int.parse(m.group(2)!);
  if (h > 23 || mi > 59) return null;
  return TimeOfDay(hour: h, minute: mi);
}

/// New / edit task, habit or reminder.
class NewTaskScreen extends StatefulWidget {
  final Item? item;
  final ItemType initialType;
  final DateTime? date;
  const NewTaskScreen({super.key, this.item, this.initialType = ItemType.task, this.date});

  @override
  State<NewTaskScreen> createState() => _NewTaskScreenState();
}

class _NewTaskScreenState extends State<NewTaskScreen> {
  late ItemType _type;
  late final TextEditingController _title;
  late final TextEditingController _notes;
  late DateTime _date;
  TimeOfDay? _time;
  int? _remind;
  bool _remindTouched = false;
  late String _repeat;
  late String _category;
  late bool _smart;
  int? _interval; // reminders only: "every N minutes", null = off
  final List<String> _customCats = [];

  // Voice clip.
  final ClipRecorder _rec = ClipRecorder();
  String? _clip;
  String? _originalClip;
  final Set<String> _sessionClips = {};
  bool _recording = false;
  bool _recBusy = false;
  Timer? _recTimer;

  bool _saving = false;
  bool _saved = false;

  final GlobalKey _sparkKey = GlobalKey();

  bool get _editing => widget.item != null;

  /// An "every N hours" reminder: no time, remind, repeat or smart timing.
  bool get _isInterval => _type == ItemType.reminder && _interval != null;

  @override
  void initState() {
    super.initState();
    final it = widget.item;
    final today = context.read<AppState>().today;
    if (it != null) {
      _type = it.type;
      _title = TextEditingController(text: it.title);
      _notes = TextEditingController(text: it.notes);
      _date = _safeDate(it.date) ?? today;
      _time = _parseTime(it.time);
      _remind = it.remindBeforeMin;
      _remindTouched = true;
      _repeat = RepeatRule.parse(it.repeatRule).toString();
      _category = it.category.isEmpty && it.type == ItemType.habit ? 'Habit' : it.category;
      _smart = it.smartTiming;
      _interval = it.intervalMin;
      _clip = it.voiceClipPath;
      _originalClip = it.voiceClipPath;
    } else {
      _type = widget.initialType;
      _title = TextEditingController();
      _notes = TextEditingController();
      _date = dayOnly(widget.date ?? today);
      _repeat = _type == ItemType.habit ? 'daily' : 'never';
      _category = _type == ItemType.habit ? 'Habit' : '';
      _smart = false;
    }
  }

  DateTime? _safeDate(String s) {
    try {
      return parseDateKey(s);
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    _recTimer?.cancel();
    unawaited(_rec.dispose());
    if (!_saved) {
      // Clips recorded here but never saved.
      for (final p in _sessionClips) {
        unawaited(deleteClipFile(p));
      }
    }
    _title.dispose();
    _notes.dispose();
    super.dispose();
  }

  String get _kindWord => _typeLabels[_types.indexOf(_type)].toLowerCase();

  void _setType(ItemType t) {
    if (t == _type) return;
    setState(() {
      _type = t;
      if (!_editing) _repeat = t == ItemType.habit ? 'daily' : 'never';
      if (t == ItemType.habit && _category.isEmpty) _category = 'Habit';
      if (t != ItemType.habit && _category == 'Habit') _category = '';
      if (t == ItemType.reminder && _time != null && _remind == null && !_remindTouched) _remind = 15;
    });
  }

  // ------------------------------------------------------------ pickers

  Future<void> _pickDate() async {
    FocusScope.of(context).unfocus();
    final today = context.read<AppState>().today;
    final first = _date.isBefore(today) ? _date : addDays(today, -365);
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: first,
      lastDate: addDays(today, 365 * 5),
      helpText: 'Starts',
    );
    if (picked != null && mounted) setState(() => _date = dayOnly(picked));
  }

  Future<void> _pickTime() async {
    FocusScope.of(context).unfocus();
    if (_time == null) return _chooseTime();
    final choice = await _sheet<int>(title: 'Time', options: const ['All day', 'Change time'], selected: -1);
    if (!mounted || choice == null) return;
    if (choice == 0) {
      setState(() {
        _time = null;
        _remind = null;
      });
    } else {
      await _chooseTime();
    }
  }

  Future<void> _chooseTime() async {
    final now = context.read<AppState>().now();
    final picked = await showTimePicker(
      context: context,
      initialTime: _time ?? TimeOfDay(hour: (now.hour + 1) % 24, minute: 0),
      helpText: 'Time',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _time = picked;
      if (_type == ItemType.reminder && _remind == null && !_remindTouched) _remind = 15;
    });
  }

  Future<void> _pickRemind() async {
    FocusScope.of(context).unfocus();
    final i = await _sheet<int>(
      title: 'Remind me',
      options: [for (final m in _remindChoices) _remindLabel(m)],
      selected: _remindChoices.indexOf(_remind),
    );
    if (i == null || !mounted) return;
    setState(() {
      _remind = _remindChoices[i];
      _remindTouched = true;
    });
  }

  Future<void> _pickInterval() async {
    FocusScope.of(context).unfocus();
    final i = await _sheet<int>(
      title: 'Repeat every',
      options: ['Off', for (final m in intervalChoices) intervalLabel(m)],
      selected: _interval == null ? 0 : intervalChoices.indexOf(_interval!) + 1,
    );
    if (i == null || !mounted) return;
    setState(() => _interval = i == 0 ? null : intervalChoices[i - 1]);
  }

  /// Bottom sheet list; returns the tapped index.
  Future<int?> _sheet<T>({required String title, required List<String> options, required int selected}) =>
      showModalBottomSheet<int>(
        context: context,
        backgroundColor: Colors.white,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        builder: (c) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: Text(title, style: AppText.cardTitle),
                ),
                for (var i = 0; i < options.length; i++)
                  ListTile(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    title: Text(
                      options[i],
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: i == selected ? FontWeight.w600 : FontWeight.w400,
                        color: i == selected ? AppColors.primaryDark : AppColors.text,
                      ),
                    ),
                    trailing: i == selected ? const Icon(LucideIcons.check, size: 18, color: AppColors.primary) : null,
                    selected: i == selected,
                    selectedTileColor: AppColors.softPurple,
                    onTap: () => Navigator.pop(c, i),
                  ),
              ],
            ),
          ),
        ),
      );

  Future<void> _pickRepeat(String kind) async {
    FocusScope.of(context).unfocus();
    if (kind != 'custom') {
      setState(() => _repeat = kind);
      return;
    }
    final current = RepeatRule.parse(_repeat);
    final start = <int>{
      for (var d = 1; d <= 7; d++)
        if (current.repeats ? current.matchesWeekday(d) : d == _date.weekday) d,
    };
    final days = await showDialog<Set<int>>(
      context: context,
      builder: (_) => _DaysDialog(initial: start),
    );
    if (days == null || !mounted) return;
    setState(() => _repeat = RepeatRule.custom(days).toString());
  }

  Future<void> _newCategory() async {
    FocusScope.of(context).unfocus();
    final name = await showDialog<String>(context: context, builder: (_) => const _NewCategoryDialog());
    if (name == null || !mounted) return;
    var t = name.trim();
    if (t.isEmpty) return;
    t = t[0].toUpperCase() + t.substring(1);
    final all = _categories();
    final existing = all.where((c) => c.toLowerCase() == t.toLowerCase());
    setState(() {
      if (existing.isNotEmpty) {
        _category = existing.first;
      } else {
        _customCats.add(t);
        _category = t;
      }
    });
  }

  List<String> _categories() {
    final out = [..._baseCategories];
    void add(String c) {
      if (c.isNotEmpty && !out.any((o) => o.toLowerCase() == c.toLowerCase())) out.add(c);
    }

    add(widget.item?.category ?? '');
    _customCats.forEach(add);
    return out;
  }

  // ------------------------------------------------------------ clip

  Future<void> _toggleRecord() async {
    if (_recBusy) return;
    _recBusy = true;
    try {
      if (_recording) {
        _recTimer?.cancel();
        final path = await _rec.stop();
        if (!mounted) {
          await deleteClipFile(path);
          return;
        }
        setState(() => _recording = false);
        if (path == null) {
          showSnack(context, 'Clip too short. Hold on a little longer.');
          return;
        }
        final old = _clip;
        _sessionClips.add(path);
        setState(() => _clip = path);
        if (old != null && old != _originalClip && _sessionClips.remove(old)) await deleteClipFile(old);
      } else {
        FocusScope.of(context).unfocus();
        if (!await _rec.hasPermission()) {
          if (mounted) {
            showSnack(context, 'Allow the microphone in Settings › Apps › Nudge › Permissions to record a clip.');
          }
          return;
        }
        final ok = await _rec.start(requestPermission: true);
        if (!mounted) return;
        if (!ok) {
          showSnack(context, "Couldn't start recording. Try again.");
          return;
        }
        setState(() => _recording = true);
        _recTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
          if (!mounted) return;
          if (_rec.elapsed >= kMaxClipLength) {
            _toggleRecord();
          } else {
            setState(() {});
          }
        });
      }
    } finally {
      _recBusy = false;
    }
  }

  Future<void> _removeClip() async {
    final old = _clip;
    setState(() => _clip = null);
    if (old != null && old != _originalClip && _sessionClips.remove(old)) await deleteClipFile(old);
  }

  void _setSmart(bool v) {
    setState(() => _smart = v);
    final c = _sparkKey.currentContext;
    if (v && c != null) burstFrom(c, count: 10, spread: 26);
  }

  // ------------------------------------------------------------ save / delete

  Future<void> _save() async {
    final title = _title.text.trim();
    if (title.isEmpty || _saving) return;
    final state = context.read<AppState>();
    final nav = Navigator.of(context);
    setState(() => _saving = true);
    if (_recording) await _toggleRecord();
    final it = widget.item;
    final interval = _isInterval ? _interval : null;
    var remind = _time == null || interval != null ? null : _remind;
    if (_type == ItemType.reminder && _time != null && interval == null && remind == null && !_remindTouched) {
      remind = 15;
    }
    final item = Item(
      id: it?.id,
      type: _type,
      title: title,
      notes: _notes.text.trim(),
      category: _type == ItemType.habit && _category == 'Habit' ? '' : _category,
      date: dateKey(_date),
      time: _time == null || interval != null ? null : _hhmm(_time!),
      repeatRule: interval != null ? 'daily' : _repeat,
      remindBeforeMin: remind,
      intervalMin: interval,
      smartTiming: interval != null ? false : _smart,
      voiceClipPath: _clip,
      createdAt: it?.createdAt.isNotEmpty == true ? it!.createdAt : AppDb.nowIso(),
      bestStreak: it?.bestStreak ?? 0,
      archived: it?.archived ?? false,
    );
    try {
      await state.saveItem(item);
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        showSnack(context, 'Could not save. Try again.');
      }
      return;
    }
    _saved = true;
    // Drop clips recorded here that lost out, and the old clip if nothing
    // else uses it.
    for (final p in _sessionClips.where((p) => p != _clip).toList()) {
      unawaited(deleteClipFile(p));
    }
    final old = _originalClip;
    if (old != null && old != _clip && !state.items.any((o) => o.voiceClipPath == old)) {
      unawaited(deleteClipFile(old));
    }
    nav.pop();
  }

  Future<void> _delete() async {
    final it = widget.item;
    if (it == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete this $_kindWord?'),
        content: Text('"${it.title}" and its history will be removed.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Delete', style: TextStyle(color: AppColors.red)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final state = context.read<AppState>();
    final nav = Navigator.of(context);
    await state.deleteItem(it);
    nav.pop();
  }

  // ------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final keyboard = mq.viewInsets.bottom > 0;
    final bottomPad = keyboard ? 12.0 : 16 + mq.padding.bottom;
    final titleWord = '${_editing ? 'Edit' : 'New'} $_kindWord';
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Stack(
        children: [
          Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(20, mq.padding.top + 12, 20, 10),
                child: Row(
                  children: [
                    SquareIconButton(
                      icon: LucideIcons.x,
                      size: 40,
                      tooltip: 'Close',
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: reduceMotion(context) ? Duration.zero : Motion.medium,
                        switchInCurve: Motion.emphasized,
                        switchOutCurve: Curves.easeIn,
                        transitionBuilder: (child, a) => FadeTransition(
                          opacity: a,
                          child: SlideTransition(
                            position: Tween(begin: const Offset(0, 0.4), end: Offset.zero).animate(a),
                            child: child,
                          ),
                        ),
                        child: Text(
                          titleWord,
                          key: ValueKey(titleWord),
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.text),
                        ),
                      ),
                    ),
                    const SizedBox(width: 40),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
                child: SegmentedSwitch(
                  labels: _typeLabels,
                  index: _types.indexOf(_type),
                  onChanged: (i) => _setType(_types[i]),
                ).entrance(context),
              ),
              Expanded(
                child: ListView(
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: EdgeInsets.fromLTRB(20, 14, 20, 96 + bottomPad),
                  children: [
                    _mainCard().entrance(context, index: 1),
                    const SizedBox(height: 12),
                    _whenCard().entrance(context, index: 2),
                    const SizedBox(height: 12),
                    _repeatCard().entrance(context, index: 3),
                    if (!_isInterval) ...[const SizedBox(height: 12), _smartCard().entrance(context, index: 4)],
                    if (_editing) ...[
                      const SizedBox(height: 12),
                      Center(
                        child: TextButton.icon(
                          onPressed: _saving ? null : _delete,
                          icon: const Icon(LucideIcons.trash2, size: 16),
                          label: Text('Delete $_kindWord'),
                          style: TextButton.styleFrom(
                            foregroundColor: AppColors.red,
                            textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
                          ),
                        ),
                      ).entrance(context, index: 5),
                    ],
                  ],
                ),
              ),
            ],
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              padding: EdgeInsets.fromLTRB(20, 14, 20, bottomPad),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00F4F4FB), AppColors.background],
                  stops: [0, 0.3],
                ),
              ),
              child: ListenableBuilder(
                listenable: _title,
                builder: (context, _) {
                  final enabled = _title.text.trim().isNotEmpty && !_saving;
                  return Builder(
                    builder: (btn) => _PressScale(
                      enabled: enabled,
                      child: Stack(
                        children: [
                          GradientButton(
                            label: 'Save $_kindWord',
                            height: 54,
                            radius: 18,
                            busy: _saving,
                            onPressed: _title.text.trim().isEmpty
                                ? null
                                : () {
                                    if (!_saving) burstFrom(btn);
                                    _save();
                                  },
                          ),
                          if (enabled)
                            const Positioned.fill(
                              child: IgnorePointer(
                                child: Sheen(
                                  borderRadius: BorderRadius.all(Radius.circular(18)),
                                  child: SizedBox.expand(),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _mainCard() => AppCard(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Title', style: AppText.tiny),
        const SizedBox(height: 4),
        TextField(
          controller: _title,
          autofocus: !_editing,
          textCapitalization: TextCapitalization.sentences,
          textInputAction: TextInputAction.next,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.text),
          decoration: InputDecoration.collapsed(
            hintText: switch (_type) {
              ItemType.habit => 'e.g. Read 20 pages',
              ItemType.reminder => 'e.g. Call the bank',
              ItemType.task => 'e.g. Buy milk and eggs',
            },
            hintStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w400, color: AppColors.faint),
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Divider(height: 1, color: _line),
        ),
        const Text('Notes', style: AppText.tiny),
        const SizedBox(height: 4),
        TextField(
          controller: _notes,
          minLines: 2,
          maxLines: 6,
          textCapitalization: TextCapitalization.sentences,
          style: const TextStyle(fontSize: 13, height: 1.5, color: Color(0xFF2C2E42)),
          decoration: const InputDecoration.collapsed(
            hintText: 'Add details (optional)',
            hintStyle: TextStyle(fontSize: 13, height: 1.5, color: AppColors.faint),
          ),
        ),
        const SizedBox(height: 8),
        ClipPlayer(
          path: _clip,
          recording: _recording,
          recordingElapsed: _rec.elapsed,
          onRecord: _saving ? null : _toggleRecord,
          onRemove: _recording ? null : _removeClip,
          emptyHint: 'Record a voice clip',
        ),
      ],
    ),
  );

  Widget _whenCard() {
    final state = context.watch<AppState>();
    final today = state.today;
    final hasTime = _time != null;
    return AppCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Column(
        children: [
          _row(
            icon: LucideIcons.calendar,
            label: 'Starts',
            value: Text(
              friendlyDate(_date, today),
              key: ValueKey('d${friendlyDate(_date, today)}'),
              style: _valueStyle,
            ),
            onTap: _pickDate,
          ),
          if (_type == ItemType.reminder) ...[
            const Divider(height: 1, color: _line),
            _row(
              icon: LucideIcons.repeat,
              label: 'Repeat every',
              value: Row(
                key: ValueKey('i$_interval'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_interval == null ? 'Off' : intervalLabel(_interval!), style: _valueStyle),
                  const SizedBox(width: 4),
                  const Icon(LucideIcons.chevronDown, size: 16, color: AppColors.text),
                ],
              ),
              onTap: _pickInterval,
            ),
          ],
          if (_isInterval) ...[
            const Divider(height: 1, color: _line),
            _row(
              icon: LucideIcons.sunrise,
              label: 'Between',
              value: Text(
                '${formatTime12(state.wakeTime)} – ${formatTime12(state.sleepTime)}',
                key: const ValueKey('between'),
                style: _valueStyle,
              ),
              onTap: () => showSnack(context, 'It follows your wake and sleep times. Change them in Settings.'),
            ),
          ] else ...[
            const Divider(height: 1, color: _line),
            _row(
              icon: LucideIcons.clock,
              label: 'Time',
              value: Text(
                hasTime ? formatTime12(_hhmm(_time!)) : 'All day',
                key: ValueKey('t${_time == null ? '' : _hhmm(_time!)}'),
                style: _valueStyle,
              ),
              onTap: _pickTime,
            ),
            const Divider(height: 1, color: _line),
            _row(
              icon: LucideIcons.bell,
              label: 'Remind me',
              value: hasTime
                  ? Row(
                      key: ValueKey('r$_remind'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_remindLabel(_remind), style: _valueStyle),
                        const SizedBox(width: 4),
                        const Icon(LucideIcons.chevronDown, size: 16, color: AppColors.text),
                      ],
                    )
                  : const Text(
                      'Set a time first',
                      key: ValueKey('r-none'),
                      style: TextStyle(fontSize: 12, color: AppColors.faint),
                    ),
              onTap: hasTime ? _pickRemind : null,
            ),
          ],
        ],
      ),
    );
  }

  static const _valueStyle = TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: AppColors.text);

  Widget _row({required IconData icon, required String label, required Widget value, VoidCallback? onTap}) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(12),
    child: SizedBox(
      height: 52,
      child: Row(
        children: [
          Icon(icon, size: 20, color: onTap == null ? AppColors.faint : AppColors.primary),
          const SizedBox(width: 12),
          Text(label, style: const TextStyle(fontSize: 13, color: AppColors.muted)),
          const SizedBox(width: 12),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: AnimatedSwitcher(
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
                  child: value,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _repeatCard() {
    final rule = RepeatRule.parse(_repeat);
    final cats = _categories();
    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!_isInterval) ...[
            const Text('Repeat', style: AppText.tiny),
            const SizedBox(height: 8),
            Row(
              children: [
                for (final (i, k) in const ['never', 'daily', 'weekdays', 'custom'].indexed) ...[
                  if (i > 0) const SizedBox(width: 6),
                  Expanded(
                    child: _RepeatChip(
                      label: const ['Never', 'Daily', 'Weekdays', 'Custom'][i],
                      selected: rule.kind == k,
                      onTap: () => _pickRepeat(k),
                    ),
                  ),
                ],
              ],
            ),
            if (rule.kind == 'custom') ...[
              const SizedBox(height: 8),
              _fadeIn(Text('Every ${rule.label}', key: ValueKey(rule.label), style: AppText.tiny)),
            ],
            const SizedBox(height: 14),
          ],
          const Text('Category', style: AppText.tiny),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final c in cats)
                _CategoryChip(
                  key: ValueKey('cat:${c.toLowerCase()}'),
                  label: c,
                  selected: _category.toLowerCase() == c.toLowerCase(),
                  onTap: () => setState(() => _category = _category.toLowerCase() == c.toLowerCase() ? '' : c),
                ),
              Semantics(
                label: 'New category',
                child: _CategoryChip(label: '+ New', onTap: _newCategory),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _smartCard() => AppCard(
    padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
    onTap: () => _setSmart(!_smart),
    child: MergeSemantics(
      child: Row(
        children: [
          _Wiggle(
            key: _sparkKey,
            on: _smart,
            child: const IconBox(icon: LucideIcons.sparkles),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Smart timing',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text),
                ),
                SizedBox(height: 2),
                Text(
                  'Let Nudge move this to a time you usually get things done',
                  style: TextStyle(fontSize: 11, height: 1.4, color: AppColors.muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Switch(
            value: _smart,
            onChanged: _setSmart,
            activeThumbColor: Colors.white,
            activeTrackColor: AppColors.primary,
            inactiveThumbColor: Colors.white,
            inactiveTrackColor: const Color(0xFFD5D4E6),
            trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
          ),
        ],
      ),
    ),
  );
}

class _RepeatChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _RepeatChip({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final d = reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 220);
    return Semantics(
      selected: selected,
      button: true,
      child: Pressable(
        scale: 0.93,
        haptic: true,
        onTap: onTap,
        child: _Bump(
          trigger: selected,
          playOnFalse: false,
          amount: 0.06,
          child: AnimatedContainer(
            duration: d,
            curve: Curves.easeOut,
            height: 36,
            decoration: BoxDecoration(
              color: selected ? AppColors.softPurple : Colors.white,
              borderRadius: BorderRadius.circular(12),
            ),
            foregroundDecoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: selected ? AppColors.primary : _chipBorder, width: 1.5),
            ),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: AnimatedDefaultTextStyle(
                    duration: d,
                    style: DefaultTextStyle.of(context).style.merge(
                      TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: selected ? AppColors.primaryDark : AppColors.textBody,
                      ),
                    ),
                    child: Text(label),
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

Widget _popIn(BuildContext context, int i, Widget child) {
  if (reduceMotion(context)) return child;
  return child
      .animate(delay: (40 * i).ms)
      .fadeIn(duration: 200.ms)
      .scaleXY(begin: 0.4, end: 1, duration: 520.ms, curve: Motion.spring);
}

Widget _fadeIn(Widget child) => Builder(
  builder: (context) => reduceMotion(context)
      ? child
      : child.animate(key: child.key).fadeIn(duration: 260.ms).slideY(begin: 0.3, end: 0, curve: Motion.emphasized),
);

/// Category chip: like ChoiceChipX, with a press spring and animated colours.
class _CategoryChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _CategoryChip({super.key, required this.label, this.selected = false, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final d = reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 220);
    return Semantics(
      button: true,
      selected: selected,
      child: Pressable(
        scale: 0.92,
        haptic: true,
        onTap: onTap,
        child: _Bump(
          trigger: selected,
          playOnFalse: false,
          amount: 0.08,
          child: AnimatedContainer(
            duration: d,
            curve: Curves.easeOut,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: selected ? AppColors.softPurple : Colors.white,
              borderRadius: BorderRadius.circular(10),
            ),
            foregroundDecoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: selected ? AppColors.primary : const Color(0xFFDCDCEA), width: 1),
            ),
            child: AnimatedDefaultTextStyle(
              duration: d,
              style: DefaultTextStyle.of(context).style.merge(
                TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
                  color: selected ? AppColors.primaryDark : AppColors.text,
                ),
              ),
              child: Text(label),
            ),
          ),
        ),
      ),
    );
  }
}

/// Wiggles (and bumps) its child when [on] turns true.
class _Wiggle extends StatefulWidget {
  final bool on;
  final Widget child;
  const _Wiggle({super.key, required this.on, required this.child});

  @override
  State<_Wiggle> createState() => _WiggleState();
}

class _WiggleState extends State<_Wiggle> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));

  @override
  void didUpdateWidget(_Wiggle old) {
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
      final fade = 1 - t;
      return Transform.rotate(
        angle: 0.32 * math.sin(t * math.pi * 5) * fade,
        child: Transform.scale(scale: 1 + 0.16 * math.sin(t * math.pi) * fade, child: child),
      );
    },
  );
}

/// Plays a springy scale bump whenever [trigger] changes (not on first build).
class _Bump extends StatefulWidget {
  final Object? trigger;
  final Widget child;
  final double amount;
  final bool playOnFalse;
  const _Bump({required this.trigger, required this.child, this.amount = 0.18, this.playOnFalse = true});

  @override
  State<_Bump> createState() => _BumpState();
}

class _BumpState extends State<_Bump> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));

  @override
  void didUpdateWidget(_Bump old) {
    super.didUpdateWidget(old);
    final play = widget.trigger != old.trigger && (widget.playOnFalse || widget.trigger != false);
    if (play && !reduceMotion(context)) _c.forward(from: 0);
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
      return Transform.scale(scale: 1 + widget.amount * k, child: child);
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

/// Seven-day picker for a custom repeat (M T W T F S S).
class _DaysDialog extends StatefulWidget {
  final Set<int> initial;
  const _DaysDialog({required this.initial});

  @override
  State<_DaysDialog> createState() => _DaysDialogState();
}

class _DaysDialogState extends State<_DaysDialog> {
  late final Set<int> _days = {...widget.initial};

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Repeat on'),
    content: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        for (var d = 1; d <= 7; d++)
          Semantics(
            label: _dayNames[d - 1],
            selected: _days.contains(d),
            button: true,
            child: ExcludeSemantics(
              child: _popIn(
                context,
                d,
                Pressable(
                  scale: 0.85,
                  haptic: true,
                  onTap: () => setState(() => _days.contains(d) ? _days.remove(d) : _days.add(d)),
                  child: _Bump(
                    trigger: _days.contains(d),
                    amount: 0.2,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      width: 32,
                      height: 32,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: _days.contains(d) ? AppGradients.button : null,
                        color: _days.contains(d) ? null : AppColors.background,
                      ),
                      child: Text(
                        _dayLetters[d - 1],
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: _days.contains(d) ? Colors.white : AppColors.muted,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      TextButton(onPressed: _days.isEmpty ? null : () => Navigator.pop(context, _days), child: const Text('Done')),
    ],
  );
}

class _NewCategoryDialog extends StatefulWidget {
  const _NewCategoryDialog();

  @override
  State<_NewCategoryDialog> createState() => _NewCategoryDialogState();
}

class _NewCategoryDialogState extends State<_NewCategoryDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _done() {
    final t = _ctrl.text.trim();
    if (t.isNotEmpty) Navigator.pop(context, t);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('New category'),
    content: TextField(
      controller: _ctrl,
      autofocus: true,
      maxLength: 20,
      textCapitalization: TextCapitalization.words,
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _done(),
      decoration: const InputDecoration(hintText: 'e.g. Shopping'),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      ListenableBuilder(
        listenable: _ctrl,
        builder: (context, _) =>
            TextButton(onPressed: _ctrl.text.trim().isEmpty ? null : _done, child: const Text('Add')),
      ),
    ],
  );
}
