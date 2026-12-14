import 'package:flutter/material.dart';

import 'data/models.dart';
import 'screens/new_task_screen.dart';
import 'screens/nudge_chat_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/voice_note_screen.dart';
import 'widgets/motion.dart';

/// One place for pushing the full-screen pages, each with its transition.

Future<void> openNewTask(BuildContext context, {Item? item, ItemType type = ItemType.task, DateTime? date}) =>
    Navigator.of(context).push(SlideUpRoute(builder: (_) => NewTaskScreen(item: item, initialType: type, date: date)));

/// Voice note grows out of the mic button that opened it.
Future<void> openVoiceNote(BuildContext context) => Navigator.of(context)
    .push(CircularRevealRoute(origin: centerOf(context), builder: (_) => const VoiceNoteScreen()));

/// Nudge grows out of whatever opened it (tab, tip card, insight row).
Future<void> openNudge(BuildContext context, {String? ask}) => Navigator.of(context)
    .push(CircularRevealRoute(origin: centerOf(context), builder: (_) => NudgeChatScreen(initialAsk: ask)));

Future<void> openSettings(BuildContext context) =>
    Navigator.of(context).push(SlideUpRoute(builder: (_) => const SettingsScreen()));
