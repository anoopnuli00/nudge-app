import 'dart:convert';

import '../logic/draft_item.dart';
import 'llm_client.dart';

/// Kinds of change Nudge may propose. Nothing is applied until the user taps.
const nudgeActionTypes = {'create_task', 'create_habit', 'update_task', 'delete_task', 'add_profile_fact', 'mark_done'};

enum ActionState { pending, applied, dismissed }

/// One proposed change, kept as a plain map so it can be stored in
/// chat_message.actions_json and shown as a button.
class NudgeAction {
  final String type;
  final String label;
  final int? id; // update/delete target
  final Map<String, dynamic> item; // create_* fields
  final Map<String, dynamic> changes; // update fields
  final String text; // add_profile_fact
  final List<int> ids; // mark_done: these items...
  final bool all; // mark_done: ...or everything due that day
  final String date; // mark_done: YYYY-MM-DD, '' = today
  final ActionState state;

  const NudgeAction({
    required this.type,
    required this.label,
    this.id,
    this.item = const {},
    this.changes = const {},
    this.text = '',
    this.ids = const [],
    this.all = false,
    this.date = '',
    this.state = ActionState.pending,
  });

  bool get isCreate => type == 'create_task' || type == 'create_habit';

  NudgeAction withState(ActionState s) => NudgeAction(
        type: type,
        label: label,
        id: id,
        item: item,
        changes: changes,
        text: text,
        ids: ids,
        all: all,
        date: date,
        state: s,
      );

  /// mark_done keeping only [known] ids; null if nothing is left to tick.
  NudgeAction? withKnownIds(Set<int> known) {
    if (type != 'mark_done' || all) return this;
    final kept = ids.where(known.contains).toList();
    if (kept.isEmpty) return null;
    return NudgeAction(type: type, label: label, ids: kept, date: date, state: state);
  }

  Map<String, dynamic> toJson() => {
        'type': type,
        'label': label,
        if (id != null) 'id': id,
        if (item.isNotEmpty) 'item': item,
        if (changes.isNotEmpty) 'changes': changes,
        if (text.isNotEmpty) 'text': text,
        if (ids.isNotEmpty) 'ids': ids,
        if (all) 'all': true,
        if (date.isNotEmpty) 'date': date,
        'state': state.name,
      };

  static NudgeAction? fromJson(Map<String, dynamic> m) {
    final type = (m['type'] ?? '').toString();
    if (!nudgeActionTypes.contains(type)) return null;
    final idRaw = m['id'] ?? m['item_id'];
    final id = idRaw is num ? idRaw.toInt() : int.tryParse('${idRaw ?? ''}');
    Map<String, dynamic> asMap(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};
    var item = asMap(m['item']);
    if (item.isEmpty && (type == 'create_task' || type == 'create_habit')) {
      // Model put the fields at the top level.
      item = Map<String, dynamic>.from(m)..removeWhere((k, _) => k == 'type' || k == 'label' || k == 'state');
    }
    if (type == 'create_habit') item['type'] = 'habit';
    final changes = asMap(m['changes']);
    final text = (m['text'] ?? m['fact'] ?? '').toString().trim();
    final state = ActionState.values.firstWhere((s) => s.name == m['state'], orElse: () => ActionState.pending);
    final ids = <int>[];
    if (m['ids'] is List) {
      for (final v in m['ids'] as List) {
        final n = v is num ? v.toInt() : int.tryParse('$v');
        if (n != null && !ids.contains(n)) ids.add(n);
      }
    }
    if (type == 'mark_done' && id != null && !ids.contains(id)) ids.add(id);
    final all = m['all'] == true || m['all'] == 'true' || m['ids'] == 'all';
    final ds = (m['date'] ?? '').toString();
    final date = RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(ds) ? ds : '';

    // Validate shape.
    if ((type == 'update_task' || type == 'delete_task') && id == null) return null;
    if (type == 'update_task' && changes.isEmpty) return null;
    if ((type == 'create_task' || type == 'create_habit') && (item['title'] ?? '').toString().trim().isEmpty) {
      return null;
    }
    if (type == 'add_profile_fact' && text.isEmpty) return null;
    if (type == 'mark_done' && !all && ids.isEmpty) return null;

    var label = (m['label'] ?? '').toString().trim();
    if (label.isEmpty) {
      label = switch (type) {
        'create_task' => 'Add "${item['title']}"',
        'create_habit' => 'Start "${item['title']}"',
        'update_task' => 'Apply change',
        'delete_task' => 'Delete it',
        'mark_done' => 'Tick them off',
        _ => 'Remember this',
      };
    }
    if (type == 'mark_done') {
      return NudgeAction(type: type, label: label, ids: all ? const [] : ids, all: all, date: date, state: state);
    }
    return NudgeAction(type: type, label: label, id: id, item: item, changes: changes, text: text, state: state);
  }

  DraftItem? draft(DateTime today) => isCreate ? DraftItem.fromJson(item, today) : null;
}

class NudgeReply {
  final String message;
  final List<NudgeAction> actions;
  const NudgeReply(this.message, this.actions);

  String actionsJson() => jsonEncode(actions.map((a) => a.toJson()).toList());
}

/// Parses Nudge's JSON reply. Drops unknown action types and update/delete
/// actions that point at ids the app does not know. If the reply is not JSON,
/// the raw text becomes the message with no actions.
NudgeReply parseNudgeReply(String raw, Set<int> knownIds) {
  final obj = extractJsonObject(raw);
  if (obj == null) {
    final text = raw.trim();
    if (text.isEmpty) throw const LlmException(LlmErrorKind.badReply, 'empty');
    return NudgeReply(text, const []);
  }
  final message = (obj['message'] ?? obj['reply'] ?? obj['text'] ?? '').toString().trim();
  final list = obj['actions'] is List ? obj['actions'] as List : const [];
  final actions = <NudgeAction>[];
  for (final a in list) {
    if (a is! Map) continue;
    final act = NudgeAction.fromJson(Map<String, dynamic>.from(a));
    if (act == null) continue;
    if ((act.type == 'update_task' || act.type == 'delete_task') && !knownIds.contains(act.id)) continue;
    final checked = act.withKnownIds(knownIds);
    if (checked == null) continue;
    actions.add(checked);
  }
  if (message.isEmpty && actions.isEmpty) throw const LlmException(LlmErrorKind.badReply, 'no message');
  return NudgeReply(message.isEmpty ? 'Here is what I suggest:' : message, actions.take(12).toList());
}

List<NudgeAction> actionsFromJson(String? json) {
  if (json == null || json.isEmpty) return const [];
  try {
    final v = jsonDecode(json);
    if (v is! List) return const [];
    return v.whereType<Map>().map((m) => NudgeAction.fromJson(Map<String, dynamic>.from(m))).whereType<NudgeAction>().toList();
  } catch (_) {
    return const [];
  }
}

/// Parses the voice-to-items reply {"items": [...]}.
List<DraftItem> parseVoiceItems(String raw, DateTime today) {
  final obj = extractJsonObject(raw);
  if (obj == null) throw const LlmException(LlmErrorKind.badReply, 'not json');
  final list = obj['items'] is List ? obj['items'] as List : const [];
  return list
      .whereType<Map>()
      .map((m) => DraftItem.fromJson(Map<String, dynamic>.from(m), today))
      .whereType<DraftItem>()
      .take(10)
      .toList();
}
