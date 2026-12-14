import 'package:flutter/material.dart';

/// Colours, gradients and text styles taken from docs/PRODUCT.md and the
/// inline styles in docs/designs/*.dc.html.
class AppColors {
  static const background = Color(0xFFF4F4FB);
  static const card = Color(0xFFFFFFFF);
  static const primary = Color(0xFF6C6CF0);
  static const primaryDark = Color(0xFF5A5AE0);
  static const primaryLight = Color(0xFFA88BF2);
  static const pink = Color(0xFFF2557A);
  static const text = Color(0xFF1E1F2E);
  static const textBody = Color(0xFF4A4D63);
  static const muted = Color(0xFF6B6E85);
  static const faint = Color(0xFF8A8CA3);
  static const softPurple = Color(0xFFEAE8FD);
  static const softPurple2 = Color(0xFFE6E4FB);
  static const softBlue = Color(0xFFE3F1FF);
  static const softBlueText = Color(0xFF1F64B8);
  static const softPink = Color(0xFFFFE8EE);
  static const softPinkText = Color(0xFFC2304F);
  static const softGreen = Color(0xFFE2F6EC);
  static const softGreenText = Color(0xFF1E8A5A);
  static const softOrange = Color(0xFFFFF1E2);
  static const streakOrange = Color(0xFFC2610C);
  static const green = Color(0xFF2FB37A);
  static const red = Color(0xFFD93A62);
  static const divider = Color(0xFFECECF4);
  static const track = Color(0xFFE4E3F7);
  static const disabled = Color(0xFFE4E3F1);
}

class AppGradients {
  /// Progress card, streak card, voice header.
  static const hero = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF6C6CF0), Color(0xFF9C86F2), Color(0xFFD9A0E8)],
    stops: [0, 0.6, 1],
  );

  /// Buttons, mic button, user chat bubbles.
  static const button = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF6C6CF0), Color(0xFFA88BF2)],
  );
}

class AppShadows {
  static const soft = [
    BoxShadow(color: Color(0x0F3C3C78), blurRadius: 24, offset: Offset(0, -6)),
  ];
  static const primary = [
    BoxShadow(color: Color(0x666C6CF0), blurRadius: 24, offset: Offset(0, 10)),
  ];
  static const pink = [
    BoxShadow(color: Color(0x66F2557A), blurRadius: 24, offset: Offset(0, 10)),
  ];
}

class AppText {
  static const _f = 'Poppins';
  static const screenTitle =
      TextStyle(fontFamily: _f, fontSize: 24, fontWeight: FontWeight.w600, color: AppColors.text);
  static const sectionTitle =
      TextStyle(fontFamily: _f, fontSize: 20, fontWeight: FontWeight.w600, color: AppColors.text);
  static const cardTitle =
      TextStyle(fontFamily: _f, fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.text);
  static const body = TextStyle(fontFamily: _f, fontSize: 14, color: AppColors.text);
  static const bodySmall = TextStyle(fontFamily: _f, fontSize: 13, color: AppColors.textBody);
  static const label = TextStyle(fontFamily: _f, fontSize: 12, color: AppColors.muted);
  static const tiny = TextStyle(fontFamily: _f, fontSize: 11, color: AppColors.muted);
  static const overline = TextStyle(
      fontFamily: _f, fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.muted, letterSpacing: 0.6);
}

ThemeData buildTheme() {
  final base = ThemeData(
    useMaterial3: true,
    fontFamily: 'Poppins',
    scaffoldBackgroundColor: AppColors.background,
    colorScheme: ColorScheme.fromSeed(
      seedColor: AppColors.primary,
      primary: AppColors.primary,
      secondary: AppColors.pink,
      surface: AppColors.card,
    ),
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: AppColors.text, displayColor: AppColors.text),
    splashFactory: InkSparkle.splashFactory,
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

/// Tag colours (background, text) for the coloured chips on rows.
(Color, Color) tagColors(String tag) {
  switch (tag.toLowerCase()) {
    case 'habit':
      return (AppColors.softPurple, AppColors.primaryDark);
    case 'work':
      return (AppColors.softBlue, AppColors.softBlueText);
    case 'reminder':
      return (AppColors.softPink, AppColors.softPinkText);
    case 'health':
      return (AppColors.softGreen, AppColors.softGreenText);
    case 'bills':
      return (AppColors.softOrange, AppColors.streakOrange);
    case 'task':
      return (AppColors.softBlue, AppColors.softBlueText);
    default:
      return (const Color(0xFFEFEFF5), AppColors.muted);
  }
}
