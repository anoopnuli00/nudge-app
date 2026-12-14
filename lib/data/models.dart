import 'dart:convert';

/// Date helpers. Dates are stored as 'yyyy-MM-dd' strings and handled as
/// local midnight DateTimes in code.
DateTime dayOnly(DateTime d) => DateTime(d.year, d.month, d.day);
String dateKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
DateTime parseDateKey(String s) {
  final p = s.split('-');
  return DateTime(int.parse(p[0]), int.parse(p[1]), int.parse(p[2]));
}

DateTime addDays(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);
bool sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// Monday of the week containing [d].
DateTime weekStart(DateTime d) => addDays(dayOnly(d), -(d.weekday - 1));

enum ItemType { task, reminder, habit }

ItemType itemTypeFrom(String? s) =>
    ItemType.values.firstWhere((t) => t.name == s, orElse: () => ItemType.task);

class Item {
  final int? id;
  final ItemType type;
  final String title;
  final String notes;
  final String category;
  final String date; // start date, yyyy-MM-dd
  final String? time; // HH:mm, null = all day
  final String repeatRule; // see RepeatRule
  final int? remindBeforeMin;
  /// Reminders only: ping every this many minutes between the user's wake
  /// and sleep times, every day (e.g. "Drink water" every 120). Null = off.
  final int? intervalMin;
  final bool smartTiming;
  final String? voiceClipPath;
  final String createdAt;
  final int bestStreak;
  final bool archived;

  const Item({
    this.id,
    required this.type,
    required this.title,
    this.notes = '',
    this.category = '',
    required this.date,
    this.time,
    this.repeatRule = 'never',
    this.remindBeforeMin,
    this.intervalMin,
    this.smartTiming = false,
    this.voiceClipPath,
    required this.createdAt,
    this.bestStreak = 0,
    this.archived = false,
  });

  /// An "every N hours" reminder: no checkbox, not counted in progress.
  bool get isInterval => intervalMin != null;

  /// Tag shown on rows: the category if set, else the type.
  String get tag {
    if (category.isNotEmpty) return category;
    switch (type) {
      case ItemType.habit:
        return 'Habit';
      case ItemType.reminder:
        return 'Reminder';
      case ItemType.task:
        return 'Task';
    }
  }

  Item copyWith({
    int? id,
    ItemType? type,
    String? title,
    String? notes,
    String? category,
    String? date,
    String? time,
    bool clearTime = false,
    String? repeatRule,
    int? remindBeforeMin,
    bool clearRemind = false,
    int? intervalMin,
    bool clearInterval = false,
    bool? smartTiming,
    String? voiceClipPath,
    bool clearVoice = false,
    int? bestStreak,
    bool? archived,
  }) =>
      Item(
        id: id ?? this.id,
        type: type ?? this.type,
        title: title ?? this.title,
        notes: notes ?? this.notes,
        category: category ?? this.category,
        date: date ?? this.date,
        time: clearTime ? null : (time ?? this.time),
        repeatRule: repeatRule ?? this.repeatRule,
        remindBeforeMin: clearRemind ? null : (remindBeforeMin ?? this.remindBeforeMin),
        intervalMin: clearInterval ? null : (intervalMin ?? this.intervalMin),
        smartTiming: smartTiming ?? this.smartTiming,
        voiceClipPath: clearVoice ? null : (voiceClipPath ?? this.voiceClipPath),
        createdAt: createdAt,
        bestStreak: bestStreak ?? this.bestStreak,
        archived: archived ?? this.archived,
      );

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'type': type.name,
        'title': title,
        'notes': notes,
        'category': category,
        'date': date,
        'time': time,
        'repeat_rule': repeatRule,
        'remind_before_min': remindBeforeMin,
        'interval_min': intervalMin,
        'smart_timing': smartTiming ? 1 : 0,
        'voice_clip_path': voiceClipPath,
        'created_at': createdAt,
        'best_streak': bestStreak,
        'archived': archived ? 1 : 0,
      };

  factory Item.fromMap(Map<String, Object?> m) => Item(
        id: m['id'] as int?,
        type: itemTypeFrom(m['type'] as String?),
        title: (m['title'] as String?) ?? '',
        notes: (m['notes'] as String?) ?? '',
        category: (m['category'] as String?) ?? '',
        date: m['date'] as String,
        time: m['time'] as String?,
        repeatRule: (m['repeat_rule'] as String?) ?? 'never',
        remindBeforeMin: m['remind_before_min'] as int?,
        intervalMin: m['interval_min'] as int?,
        smartTiming: (m['smart_timing'] as int? ?? 0) == 1,
        voiceClipPath: m['voice_clip_path'] as String?,
        createdAt: (m['created_at'] as String?) ?? '',
        bestStreak: (m['best_streak'] as int?) ?? 0,
        archived: (m['archived'] as int? ?? 0) == 1,
      );
}

class CheckIn {
  final int? id;
  final int itemId;
  final String date;
  final bool done;
  final String? doneAt; // ISO timestamp

  const CheckIn({this.id, required this.itemId, required this.date, required this.done, this.doneAt});

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'item_id': itemId,
        'date': date,
        'done': done ? 1 : 0,
        'done_at': doneAt,
      };

  factory CheckIn.fromMap(Map<String, Object?> m) => CheckIn(
        id: m['id'] as int?,
        itemId: m['item_id'] as int,
        date: m['date'] as String,
        done: (m['done'] as int? ?? 0) == 1,
        doneAt: m['done_at'] as String?,
      );
}

class UserProfile {
  final String name;
  final String wakeTime; // HH:mm
  final String sleepTime; // HH:mm
  final String createdAt;
  const UserProfile({required this.name, this.wakeTime = '07:00', this.sleepTime = '23:00', required this.createdAt});

  Map<String, Object?> toMap() =>
      {'id': 1, 'name': name, 'wake_time': wakeTime, 'sleep_time': sleepTime, 'created_at': createdAt};
  factory UserProfile.fromMap(Map<String, Object?> m) => UserProfile(
        name: (m['name'] as String?) ?? '',
        wakeTime: (m['wake_time'] as String?) ?? '07:00',
        sleepTime: (m['sleep_time'] as String?) ?? '23:00',
        createdAt: (m['created_at'] as String?) ?? '',
      );
}

enum FactSource { auto, chat, user }

class ProfileFact {
  final int? id;
  final String text;
  final FactSource source;
  final bool active;
  final String createdAt;
  const ProfileFact({this.id, required this.text, required this.source, this.active = true, required this.createdAt});

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'text': text,
        'source': source.name,
        'active': active ? 1 : 0,
        'created_at': createdAt,
      };
  factory ProfileFact.fromMap(Map<String, Object?> m) => ProfileFact(
        id: m['id'] as int?,
        text: (m['text'] as String?) ?? '',
        source: FactSource.values.firstWhere((s) => s.name == m['source'], orElse: () => FactSource.user),
        active: (m['active'] as int? ?? 1) == 1,
        createdAt: (m['created_at'] as String?) ?? '',
      );
}

class ChatMessage {
  final int? id;
  final String role; // 'user' or 'nudge'
  final String text;
  final String? actionsJson; // JSON list of NudgeAction maps
  final String createdAt;
  const ChatMessage({this.id, required this.role, required this.text, this.actionsJson, required this.createdAt});

  List<Map<String, dynamic>> get actions {
    if (actionsJson == null || actionsJson!.isEmpty) return const [];
    try {
      final v = jsonDecode(actionsJson!);
      if (v is List) return v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    } catch (_) {}
    return const [];
  }

  ChatMessage copyWith({String? actionsJson}) =>
      ChatMessage(id: id, role: role, text: text, actionsJson: actionsJson ?? this.actionsJson, createdAt: createdAt);

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'role': role,
        'text': text,
        'actions_json': actionsJson,
        'created_at': createdAt,
      };
  factory ChatMessage.fromMap(Map<String, Object?> m) => ChatMessage(
        id: m['id'] as int?,
        role: (m['role'] as String?) ?? 'nudge',
        text: (m['text'] as String?) ?? '',
        actionsJson: m['actions_json'] as String?,
        createdAt: (m['created_at'] as String?) ?? '',
      );
}
