// Runs widget tests as Android (default) or as iPhone:
//   flutter test --dart-define=PLATFORM=ios test/flows_test.dart test/screens_render_test.dart
// iOS mode brings iOS scrolling, page transitions, text fields and every
// defaultTargetPlatform check in the app. Goldens get an _ios suffix.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart' as ft;

const _platformName = String.fromEnvironment('PLATFORM', defaultValue: 'android');

const TargetPlatform kTestPlatform = _platformName == 'ios' ? TargetPlatform.iOS : TargetPlatform.android;

/// Added to golden file names, so iPhone renders sit next to Android ones.
const String goldenSuffix = kTestPlatform == TargetPlatform.iOS ? '_ios' : '';

void testWidgets(String description, ft.WidgetTesterCallback callback, {bool? skip}) => ft.testWidgets(
      description,
      callback,
      skip: skip,
      variant: ft.TargetPlatformVariant.only(kTestPlatform),
    );
