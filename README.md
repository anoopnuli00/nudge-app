# Nudge: checklist, reminders and habits

A personal Android app for daily checklists, reminders and habits, with **Nudge**, an AI helper that runs on a free AI tier. The spec and designs are in `docs/`.

It costs nothing to build or run:

- **No server, no login.** All data stays on the phone in SQLite.
- **Voice to text.** The phone's own speech engine turns speech into words.
- **Reminders.** These are local phone notifications.
- **AI.** You paste a free key from one of the providers below.
- **Install.** The APK goes straight onto your phone, so there is no Play Store fee.

## Install on your phone

1. Copy `output/nudge-arm64.apk` to the phone, or with the phone plugged in run `adb install -r output/nudge-arm64.apk`. It fits almost every phone from the last 7 years. If Android says the app is not compatible, use `output/nudge-universal.apk` instead.
2. Open it. Android will ask you to allow installs from this source once.
3. When asked, allow notifications and the microphone.

## Install on an iPhone (free, needs this Mac)

iPhones only install apps from the App Store, or from a Mac running Xcode. The free way is Xcode with your normal Apple ID. The catch: a free Apple ID's install stops opening after **7 days**, and you then reinstall from the Mac in about a minute. Your data stays as long as you don't delete the app. Apple's paid developer account ($99 a year) removes the 7-day limit.

One-time setup:

1. Install **Xcode** from the Mac App Store (free, big download). Current Xcode needs a recent macOS. This Mac is on macOS 14 (Sonoma), so update macOS first if the App Store says Xcode needs a newer version. An iPhone on a new iOS version also needs a recent Xcode.
2. In Terminal:
   ```bash
   sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer
   sudo xcodebuild -runFirstLaunch
   ```
   Then open Xcode once, go to **Settings → Components** and install the iOS platform.
3. In Xcode, go to **Settings → Accounts** and add your Apple ID.
4. Open `ios/Runner.xcworkspace` in Xcode. Select **Runner → Signing & Capabilities** and pick your **Personal Team**. If Xcode says the bundle ID is taken, change `com.anoop.nudge` to something only you would use, such as `com.yourname.nudge`.
5. Plug in the iPhone and tap **Trust**. On the iPhone, turn on **Settings → Privacy & Security → Developer Mode** and restart when asked.

To install (and every 7 days after that):

```bash
flutter run --release        # with the iPhone plugged in and unlocked
```

The first time, the iPhone will block the app until you allow it: open **Settings → General → VPN & Device Management**, tap your Apple ID, then **Trust**.

How the iPhone version differs from Android:

- **Voice note** keeps only your words, not a voice clip. iOS cuts a clip off whenever speech listening stops. You can still record clips with the mic on **New task**.
- **Reminders** always fire on the exact minute, so the "Exact timing" setting isn't shown. iOS keeps at most 64 scheduled notifications, so the app schedules the soonest 60 and adds more each time you open it.
- **Done / Snooze:** press and hold a reminder (or pull it down) to see the buttons.

## Turn on Nudge AI (free, about 2 minutes)

In the app, go to Settings (the profile icon on Today), then **Nudge AI (free)**:

| Provider | Get a key | Free limits (Dec 2026, may change) |
| --- | --- | --- |
| **Groq** (default, fastest) | console.groq.com/keys | Around 1,000 requests a day. No card. |
| Google Gemini | aistudio.google.com/apikey | Daily limits shown in AI Studio. No card. Google may use free-tier prompts to improve its products. |
| OpenRouter | openrouter.ai/keys | Only models ending in `:free`. About 50 requests a day. |

Paste the key, then tap **Fetch models** to pick from the provider's current list (free model names change often), then **Test**.

Without a key, or offline, the app still works:

- Voice notes become tasks using an on-phone parser.
- The daily tip comes from your own stats.

## Build it yourself

```bash
flutter test                 # logic, AI parsing, database tests
flutter test --dart-define=PLATFORM=ios test/flows_test.dart test/screens_render_test.dart test/ios_test.dart
                             # the same screens and flows as an iPhone
flutter analyze
flutter build apk --release  # signed with keys/nudge-release.jks
```

Release signing reads `android/key.properties`, which holds the keystore password. Back up `keys/` and `android/key.properties` somewhere private. You need the same key to install updates over the existing app without losing data.

## Code map

| Path | What it holds |
| --- | --- |
| `lib/data/` | SQLite tables (`user`, `item`, `check_in`, `profile_fact`, `chat_message`) |
| `lib/logic/` | Repeat rules, streak rules, stats maths, profile learner, offline speech parser (unit tested) |
| `lib/ai/` | One OpenAI-compatible client for Groq, Gemini and OpenRouter; prompts; the JSON action parser. Nothing changes until you tap. |
| `lib/notify/` | Local reminders: 7 days ahead, topped up on each app open, with Done and Snooze 15 min buttons |
| `lib/screens/` | Welcome, Today, Stats, Habits, Voice note, Nudge, New task, Settings |
