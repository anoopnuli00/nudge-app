import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import 'notify/reminders.dart';
import 'screens/shell.dart';
import 'screens/welcome_screen.dart';
import 'state/app_state.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LucideIcons.forceCompileTimeTreeShaking();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark, // Android: dark icons
    statusBarBrightness: Brightness.light, // iOS: dark text on a light page
    systemNavigationBarColor: Colors.white,
    systemNavigationBarIconBrightness: Brightness.dark,
  ));
  final reminders = Reminders.instance;
  try {
    await reminders.init();
  } catch (e) {
    debugPrint('reminders init failed: $e');
  }
  final state = await AppState.load(reminders: reminders);
  runApp(ChangeNotifierProvider.value(value: state, child: const NudgeApp()));
}

class NudgeApp extends StatefulWidget {
  const NudgeApp({super.key});
  @override
  State<NudgeApp> createState() => _NudgeAppState();
}

class _NudgeAppState extends State<NudgeApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final s = context.read<AppState>();
      if (s.onboarded) s.onAppOpen();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState st) {
    if (st == AppLifecycleState.resumed) {
      final s = context.read<AppState>();
      if (s.onboarded) s.onAppOpen();
    }
  }

  @override
  Widget build(BuildContext context) {
    final onboarded = context.select<AppState, bool>((s) => s.onboarded);
    return MaterialApp(
      title: 'Nudge',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: onboarded ? const Shell() : const WelcomeScreen(),
    );
  }
}
