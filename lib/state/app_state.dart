import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../ai/llm_client.dart';
import '../ai/nudge_actions.dart';
import '../ai/prompts.dart';
import '../data/db.dart';
import '../data/models.dart';
import '../logic/draft_item.dart';
import '../logic/offline_parser.dart';
import '../logic/profile_learner.dart';
import '../logic/repeat_rules.dart';
import '../logic/streaks.dart';
import '../notify/reminders.dart';

/// Result of turning speech into items.
class SpeechItemsResult {
  final List<DraftItem> items;
  final bool usedAi;
  final String? note; // why AI was not used, if relevant
  const SpeechItemsResult(this.items, {required this.usedAi, this.note});
}

/// The single source of truth for the UI. Screens read from it and call its
/// methods; it writes to SQLite and keeps reminders in step.
class AppState extends ChangeNotifier {
  final AppDb db;
  final Reminders? reminders;
  final FlutterSecureStorage _secure;
  final SharedPreferences _prefs;

  AppState._(this.db, this.reminders, this._secure, this._prefs);

  static Future<AppState> load({Reminders? reminders}) async {
    final db = await AppDb.open();
    final s = AppState._(db, reminders, const FlutterSecureStorage(), await SharedPreferences.getInstance());
    await s._loadAll();
    await s._loadAiSettings();
    reminders?.changes.listen((_) => s.refresh());
    return s;
  }

  /// For widget tests and screenshots: in-memory DB, fixed clock, no plugins.
  @visibleForTesting
  static Future<AppState> forTest(AppDb db, SharedPreferences prefs, {DateTime? clock}) async {
    final s = AppState._(db, null, const FlutterSecureStorage(), prefs);
    s._clock = clock;
    await s._loadAll();
    await s._loadAiSettings();
    return s;
  }

  DateTime? _clock;
  DateTime now() => _clock ?? DateTime.now();
  DateTime get today => dayOnly(now());

  // ---------------------------------------------------------------- data
  UserProfile? user;
  List<Item> items = [];
  List<CheckIn> checkIns = [];
  DoneIndex idx = {};
  List<ProfileFact> facts = [];
  List<ChatMessage> chat = [];

  String get name => user?.name ?? '';
  bool get onboarded => (user?.name ?? '').isNotEmpty;

  Future<void> _loadAll() async {
    user = await db.getUser();
    items = await db.allItems();
    checkIns = await db.allCheckIns();
    idx = buildDoneIndex(checkIns);
    facts = await db.facts();
    chat = await db.chat();
  }

  Future<void> refresh() async {
    await _loadAll();
    notifyListeners();
  }

  /// Called on app start and resume: top up reminders, learn facts, tip.
  Future<void> onAppOpen() async {
    await refresh();
    unawaited(_reschedule());
    unawaited(_learnIfDue());
    unawaited(loadTip());
  }

  Future<void> _reschedule() async => reminders?.rescheduleAll(
        items,
        idx,
        wake: user?.wakeTime ?? '07:00',
        sleep: user?.sleepTime ?? '23:00',
      );

  // ---------------------------------------------------------------- user
  Future<void> saveName(String name) async {
    final u = UserProfile(
      name: name.trim(),
      wakeTime: user?.wakeTime ?? '07:00',
      sleepTime: user?.sleepTime ?? '23:00',
      createdAt: user?.createdAt ?? AppDb.nowIso(),
    );
    await db.saveUser(u);
    user = u;
    notifyListeners();
  }

  Future<void> saveSleep({String? wake, String? sleep}) async {
    if (user == null) return;
    final u = UserProfile(
        name: user!.name, wakeTime: wake ?? user!.wakeTime, sleepTime: sleep ?? user!.sleepTime, createdAt: user!.createdAt);
    await db.saveUser(u);
    user = u;
    notifyListeners();
    // "Every N hours" reminders follow the wake/sleep window.
    if (items.any((i) => i.isInterval)) unawaited(_reschedule());
  }

  // ---------------------------------------------------------------- items
  Item? itemById(int id) {
    for (final i in items) {
      if (i.id == id) return i;
    }
    return null;
  }

  List<Item> dueOn(DateTime day) => itemsDueOn(items, day);

  /// "Every N hours" reminders that ping on [day].
  List<Item> intervalsOn(DateTime day) => items.where((i) => intervalActiveOn(i, day)).toList();

  String get wakeTime => user?.wakeTime ?? '07:00';
  String get sleepTime => user?.sleepTime ?? '23:00';
  List<Item> get habits => items.where((i) => i.type == ItemType.habit).toList();
  bool done(Item it, DateTime day) => isDone(idx, it, day);
  Set<String> doneDates(Item it) => idx[it.id] ?? const {};

  int habitStreak(Item it) => currentStreak(it, doneDates(it), today);
  int habitBest(Item it) => bestStreak(it, doneDates(it), today);
  int get overall => overallStreak(items, idx, today);

  /// Reminders still to come today (for the bell's red dot).
  int get remindersWaiting {
    final n = now();
    final hhmm = '${n.hour.toString().padLeft(2, '0')}:${n.minute.toString().padLeft(2, '0')}';
    return dueOn(today)
        .where((i) => i.remindBeforeMin != null && i.time != null && i.time!.compareTo(hhmm) > 0 && !done(i, today))
        .length;
  }

  Future<void> toggleDone(Item it, DateTime day) async {
    if (it.id == null) return;
    final key = dateKey(day);
    final nowDone = !done(it, day);
    await db.setDone(it.id!, key, nowDone);
    if (nowDone) {
      idx.putIfAbsent(it.id!, () => <String>{}).add(key);
      checkIns.add(CheckIn(itemId: it.id!, date: key, done: true, doneAt: AppDb.nowIso()));
    } else {
      idx[it.id!]?.remove(key);
      checkIns.removeWhere((c) => c.itemId == it.id && c.date == key);
    }
    await _bumpBestStreak(it);
    notifyListeners();
    unawaited(_reschedule());
  }

  /// Stores a habit's best streak if it just went up.
  Future<void> _bumpBestStreak(Item it) async {
    if (it.type != ItemType.habit) return;
    final best = bestStreak(it, doneDates(it), today);
    if (best > it.bestStreak) {
      final updated = it.copyWith(bestStreak: best);
      await db.updateItem(updated);
      items = items.map((i) => i.id == it.id ? updated : i).toList();
    }
  }

  /// Ticks items for [day]: all of that day's open items, or just [ids]
  /// among them. Never a future day. Returns how many were ticked.
  Future<int> markDone({required DateTime day, List<int> ids = const [], bool all = false}) async {
    final d = dayOnly(day);
    if (d.isAfter(today)) return 0;
    final key = dateKey(d);
    final targets = dueOn(d).where((i) => !done(i, d) && (all || ids.contains(i.id))).toList();
    for (final it in targets) {
      await db.setDone(it.id!, key, true);
      idx.putIfAbsent(it.id!, () => <String>{}).add(key);
      checkIns.add(CheckIn(itemId: it.id!, date: key, done: true, doneAt: AppDb.nowIso()));
    }
    for (final it in targets) {
      await _bumpBestStreak(it);
    }
    return targets.length;
  }

  /// Inserts or updates an item. Returns its id.
  Future<int> saveItem(Item it) async {
    int id;
    if (it.id == null) {
      id = await db.insertItem(it);
    } else {
      await db.updateItem(it);
      id = it.id!;
    }
    await refresh();
    unawaited(_reschedule());
    return id;
  }

  Future<void> deleteItem(Item it) async {
    if (it.id == null) return;
    await db.deleteItem(it.id!);
    final clip = it.voiceClipPath;
    if (clip != null && !items.any((o) => o.id != it.id && o.voiceClipPath == clip)) {
      try {
        await File(clip).delete();
      } catch (_) {}
    }
    await refresh();
    unawaited(_reschedule());
  }

  /// Moves a one-off item to the day after [from]. Repeating items cannot
  /// move (returns false).
  Future<bool> moveToNextDay(Item it, DateTime from) async {
    if (RepeatRule.parse(it.repeatRule).repeats) return false;
    await db.setDone(it.id!, it.date, false);
    await saveItem(it.copyWith(date: dateKey(addDays(from, 1))));
    return true;
  }

  Future<void> saveDrafts(List<DraftItem> drafts, {String? clipPath}) async {
    for (final d in drafts.where((d) => d.keep)) {
      await db.insertItem(d.toItem(AppDb.nowIso(), voiceClipPath: clipPath));
    }
    await refresh();
    unawaited(_reschedule());
  }

  // ---------------------------------------------------------------- AI settings
  static const _kProvider = 'ai_provider';
  static const _kModel = 'ai_model';
  static const _kKeyPrefix = 'ai_key_';

  AiProvider aiProvider = aiProviders.first;
  String aiModel = aiProviders.first.defaultModel;
  String _apiKey = '';

  String get apiKey => _apiKey;
  bool get aiReady => _apiKey.trim().isNotEmpty && aiModel.trim().isNotEmpty;
  AiConfig get aiConfig => AiConfig(provider: aiProvider, apiKey: _apiKey, model: aiModel);

  Future<void> _loadAiSettings() async {
    aiProvider = providerById(_prefs.getString(_kProvider));
    aiModel = _prefs.getString('${_kModel}_${aiProvider.id}') ?? aiProvider.defaultModel;
    try {
      _apiKey = await _secure.read(key: '$_kKeyPrefix${aiProvider.id}') ?? '';
    } catch (_) {
      _apiKey = '';
    }
  }

  /// Switches provider, loading that provider's saved key and model.
  Future<void> selectProvider(AiProvider p) async {
    await _prefs.setString(_kProvider, p.id);
    await _loadAiSettings();
    notifyListeners();
  }

  Future<void> saveAiSettings({required String apiKey, required String model}) async {
    _apiKey = apiKey.trim();
    aiModel = model.trim().isEmpty ? aiProvider.defaultModel : model.trim();
    await _secure.write(key: '$_kKeyPrefix${aiProvider.id}', value: _apiKey);
    await _prefs.setString('${_kModel}_${aiProvider.id}', aiModel);
    await db.setKv('tip_date', null); // fetch a fresh AI tip
    notifyListeners();
  }

  /// Test hook: fake HTTP for the AI client.
  @visibleForTesting
  http.Client? httpOverride;

  /// Test hook: set an AI key without the secure-storage plugin.
  @visibleForTesting
  void debugSetAi(String key, {String? model}) {
    _apiKey = key;
    if (model != null) aiModel = model;
    notifyListeners();
  }

  LlmClient _client() => LlmClient(aiConfig, httpClient: httpOverride);

  /// Quick check that the key and model work. Returns null on success, or a
  /// message.
  Future<String?> testAi() async {
    try {
      final r = await _client().complete([
        {'role': 'system', 'content': 'Reply with JSON {"ok": true}.'},
        {'role': 'user', 'content': 'ping'},
      ], maxTokens: 300);
      return extractJsonObject(r) != null || r.isNotEmpty ? null : 'Empty reply';
    } on LlmException catch (e) {
      return '${e.friendly}${e.detail.isNotEmpty ? '\n\n${e.detail}' : ''}';
    }
  }

  Future<List<String>> fetchModels() => _client().listModels();

  String _context() => buildContext(user: user, facts: facts, items: items, idx: idx, now: now());

  // ---------------------------------------------------------------- voice -> items
  Future<SpeechItemsResult> itemsFromSpeech(String text) async {
    final n = now();
    if (text.trim().isEmpty) return const SpeechItemsResult([], usedAi: false);
    if (!aiReady) {
      return SpeechItemsResult(parseSpeechOffline(text, n), usedAi: false, note: 'Made on the phone (no AI key yet).');
    }
    try {
      final raw = await _client().complete([
        {'role': 'system', 'content': voiceSystemPrompt},
        {'role': 'user', 'content': voiceUserPrompt(text, n)},
      ], temperature: 0.1);
      final list = parseVoiceItems(raw, n);
      if (list.isEmpty) return SpeechItemsResult(parseSpeechOffline(text, n), usedAi: false);
      return SpeechItemsResult(list, usedAi: true);
    } on LlmException catch (e) {
      return SpeechItemsResult(parseSpeechOffline(text, n), usedAi: false, note: e.friendly);
    }
  }

  // ---------------------------------------------------------------- chat
  bool chatBusy = false;

  Future<void> sendChat(String text) async {
    final t = text.trim();
    if (t.isEmpty || chatBusy) return;
    final userMsg = ChatMessage(role: 'user', text: t, createdAt: AppDb.nowIso());
    final uid = await db.addChat(userMsg);
    chat = [...chat, ChatMessage(id: uid, role: 'user', text: t, createdAt: userMsg.createdAt)];
    chatBusy = true;
    notifyListeners();

    ChatMessage reply;
    try {
      if (!aiReady) throw const LlmException(LlmErrorKind.noKey);
      final history = chat
          .where((m) => m.id != uid)
          .toList()
          .reversed
          .take(10)
          .toList()
          .reversed
          .map((m) => {'role': m.role == 'user' ? 'user' : 'assistant', 'content': m.text})
          .toList();
      final raw = await _client().complete([
        {'role': 'system', 'content': chatSystemPrompt(now())},
        {'role': 'system', 'content': 'USER DATA:\n${_context()}'},
        ...history,
        {'role': 'user', 'content': t},
      ], temperature: 0.4);
      final known = items.map((i) => i.id!).toSet();
      final parsed = parseNudgeReply(raw, known);
      reply = ChatMessage(
          role: 'nudge',
          text: parsed.message,
          actionsJson: parsed.actions.isEmpty ? null : parsed.actionsJson(),
          createdAt: AppDb.nowIso());
    } on LlmException catch (e) {
      reply = ChatMessage(role: 'nudge', text: e.friendly, createdAt: AppDb.nowIso());
    } catch (e) {
      reply = ChatMessage(role: 'nudge', text: 'Something went wrong. Try again.', createdAt: AppDb.nowIso());
    }
    final rid = await db.addChat(reply);
    chat = [...chat, ChatMessage(id: rid, role: reply.role, text: reply.text, actionsJson: reply.actionsJson, createdAt: reply.createdAt)];
    chatBusy = false;
    notifyListeners();
  }

  Future<void> clearChat() async {
    await db.clearChat();
    chat = [];
    notifyListeners();
  }

  /// Applies action [index] of chat message [msg] (or all pending create
  /// actions when [index] is null, for "Add all"). Returns a short result.
  Future<String> applyAction(ChatMessage msg, int? index) async {
    final acts = actionsFromJson(msg.actionsJson);
    final targets = index == null
        ? [for (var i = 0; i < acts.length; i++) if (acts[i].isCreate && acts[i].state == ActionState.pending) i]
        : [index];
    var applied = 0;
    int? ticked;
    for (final i in targets) {
      if (i < 0 || i >= acts.length || acts[i].state != ActionState.pending) continue;
      final a = acts[i];
      bool ok;
      if (a.type == 'mark_done') {
        DateTime day = today;
        if (a.date.isNotEmpty) {
          try {
            day = parseDateKey(a.date);
          } catch (_) {}
        }
        if (dayOnly(day).isAfter(today)) {
          ok = false;
        } else {
          ticked = (ticked ?? 0) + await markDone(day: day, ids: a.ids, all: a.all);
          ok = true; // nothing left to tick still counts as handled
        }
      } else {
        ok = await _runAction(a);
      }
      if (ok) {
        acts[i] = a.withState(ActionState.applied);
        applied++;
      }
    }
    await _saveActions(msg, acts);
    await refresh();
    unawaited(_reschedule());
    if (ticked != null) {
      return ticked == 0 ? 'Already all done' : ticked == 1 ? 'Ticked 1 item' : 'Ticked $ticked items';
    }
    return applied == 0 ? 'Nothing changed' : applied == 1 ? 'Done' : 'Added $applied items';
  }

  Future<void> dismissActions(ChatMessage msg) async {
    final acts = actionsFromJson(msg.actionsJson)
        .map((a) => a.state == ActionState.pending ? a.withState(ActionState.dismissed) : a)
        .toList();
    await _saveActions(msg, acts);
    notifyListeners();
  }

  Future<void> _saveActions(ChatMessage msg, List<NudgeAction> acts) async {
    final json = jsonEncode(acts.map((a) => a.toJson()).toList());
    if (msg.id != null) await db.updateChatActions(msg.id!, json);
    chat = chat.map((m) => m.id == msg.id ? m.copyWith(actionsJson: json) : m).toList();
  }

  Future<bool> _runAction(NudgeAction a) async {
    switch (a.type) {
      case 'create_task':
      case 'create_habit':
        final d = a.draft(today);
        if (d == null) return false;
        if (a.type == 'create_habit') {
          d.type = ItemType.habit;
          if (d.repeatRule == 'never') d.repeatRule = 'daily';
        }
        await db.insertItem(d.toItem(AppDb.nowIso()));
        return true;
      case 'update_task':
        final it = await db.getItem(a.id!);
        if (it == null) return false;
        var u = it;
        final c = a.changes;
        if (c['title'] is String && (c['title'] as String).trim().isNotEmpty) u = u.copyWith(title: c['title']);
        if (c['time'] != null) {
          final t = DraftItem.fromJson({'title': 'x', 'time': c['time']}, today)?.time;
          if (t != null) u = u.copyWith(time: t);
        }
        // Only one-off items move to another date. For a repeating item the
        // date is its start date; changing it would hide its history.
        if (c['date'] is String &&
            RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(c['date']) &&
            !RepeatRule.parse(u.repeatRule).repeats) {
          await db.setDone(u.id!, u.date, false); // clear the old day's tick
          u = u.copyWith(date: c['date']);
        }
        if (c['repeat'] is String) u = u.copyWith(repeatRule: RepeatRule.parse(c['repeat']).toString());
        if (c['category'] is String) u = u.copyWith(category: c['category']);
        await db.updateItem(u);
        return true;
      case 'delete_task':
        await db.deleteItem(a.id!);
        return true;
      case 'add_profile_fact':
        await db.addFact(ProfileFact(text: a.text, source: FactSource.chat, createdAt: AppDb.nowIso()));
        return true;
    }
    return false;
  }

  // ---------------------------------------------------------------- facts
  Future<void> addFact(String text) async {
    if (text.trim().isEmpty) return;
    await db.addFact(ProfileFact(text: text.trim(), source: FactSource.user, createdAt: AppDb.nowIso()));
    facts = await db.facts();
    notifyListeners();
  }

  Future<void> editFact(ProfileFact f, String text) async {
    // An edited fact belongs to the user now, so auto-learning won't replace it.
    await db.updateFact(ProfileFact(id: f.id, text: text.trim(), source: FactSource.user, createdAt: f.createdAt));
    facts = await db.facts();
    notifyListeners();
  }

  Future<void> deleteFact(ProfileFact f) async {
    if (f.id == null) return;
    await db.deleteFact(f.id!);
    // Remember removed auto facts so they are not learned again.
    if (f.source == FactSource.auto) {
      final hidden = await _hiddenFacts();
      hidden.add(f.text);
      await db.setKv('hidden_facts', jsonEncode(hidden.toList()));
    }
    facts = await db.facts();
    notifyListeners();
  }

  Future<Set<String>> _hiddenFacts() async {
    final s = await db.getKv('hidden_facts');
    if (s == null) return <String>{};
    try {
      return (jsonDecode(s) as List).map((e) => e.toString()).toSet();
    } catch (_) {
      return <String>{};
    }
  }

  Future<void> _learnIfDue() async {
    final key = dateKey(today);
    if (await db.getKv('learn_date') == key) return;
    final hidden = await _hiddenFacts();
    final userTexts = facts.where((f) => f.source != FactSource.auto).map((f) => f.text.toLowerCase()).toSet();
    final learned = learnFacts(items, checkIns, now())
        .where((t) => !hidden.contains(t) && !userTexts.contains(t.toLowerCase()))
        .toList();
    await db.replaceAutoFacts(learned);
    await db.setKv('learn_date', key);
    facts = await db.facts();
    notifyListeners();
  }

  // ---------------------------------------------------------------- daily tip
  String tip = '';
  bool tipFromAi = false;
  bool _tipDismissed = false;

  /// The Today card shows the tip until it is tapped; a new one comes tomorrow.
  bool get showTip => tip.isNotEmpty && !_tipDismissed;

  Future<void> dismissTip() async {
    _tipDismissed = true;
    notifyListeners();
    await db.setKv('tip_dismissed', dateKey(today));
  }

  Future<void> loadTip({bool force = false}) async {
    final key = dateKey(today);
    _tipDismissed = await db.getKv('tip_dismissed') == key;
    if (!force && await db.getKv('tip_date') == key) {
      tip = await db.getKv('tip_text') ?? '';
      tipFromAi = await db.getKv('tip_ai') == '1';
      if (tip.isNotEmpty) {
        notifyListeners();
        return;
      }
    }
    tip = localTip(items, idx, now(), name);
    tipFromAi = false;
    notifyListeners();
    if (!aiReady || items.isEmpty) return;
    try {
      final raw = await _client().complete([
        {'role': 'system', 'content': tipSystemPrompt(now())},
        {'role': 'user', 'content': 'USER DATA:\n${_context()}'},
      ], temperature: 0.5, maxTokens: 800);
      final t = (extractJsonObject(raw)?['tip'] ?? '').toString().trim();
      if (t.isNotEmpty) {
        tip = t;
        tipFromAi = true;
        await db.setKv('tip_text', t);
        await db.setKv('tip_ai', '1');
        await db.setKv('tip_date', key);
        notifyListeners();
      }
    } catch (_) {
      // keep the local tip
    }
  }
}
