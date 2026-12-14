# Checklist and habit app — hand-over pack

What is in here:

- `PRODUCT.md` — full description of the app: features, every screen, the Nudge AI helper, voice flow, data, streak rules, tech and build order.
- `screens/` — a picture of each screen (390 × 844 phone), plus `0-screen-map.png` showing how the screens connect.
- `designs/` — the source of each screen as HTML. Use the inline styles for exact sizes, colours and spacing. The `{{...}}` parts and the `<script>` blocks are only for the clickable mockup; the data in them is sample data.

| Screen | Picture | Source |
| --- | --- | --- |
| Welcome | screens/1-welcome.png | designs/Welcome.dc.html |
| Today | screens/2-today.png | designs/Main.dc.html |
| Stats | screens/3-stats.png | designs/Stats.dc.html |
| Habits | screens/4-habits.png | designs/Habits.dc.html |
| Voice note | screens/5-voice-note.png | designs/Voice.dc.html |
| AI helper (Nudge) | screens/6-ai-helper.png | designs/Assistant.dc.html |
| New task | screens/7-new-task.png | designs/AddTask.dc.html |

## Starter prompt for your coding agent

Unzip this folder into your new project (for example as `docs/`), then paste:

```
Build an Android-first mobile app with Expo (React Native, Expo Router, TypeScript).
It is a personal checklist, reminder and habit app with a built-in AI helper called Nudge.

Read these first:
- docs/PRODUCT.md: features, screens, data model, streak rules, AI behaviour.
- docs/screens/: a picture of every screen. Match them closely.
- docs/designs/: one HTML file per screen. Copy layout, colours, font (Poppins),
  corner sizes and spacing from the inline styles. Ignore the <script> parts;
  the data in them is only sample data for the mockup.

Rules:
- All data in expo-sqlite on the phone. No login.
- Local notifications with expo-notifications.
- Speech to text with expo-speech-recognition; record clips with expo-audio.
- AI through the Claude API. Read the key from expo-secure-store (Settings screen to paste it).
  Nudge replies as JSON: { message, actions: [...] }. Never change data until the user taps.
- Work in the build order from PRODUCT.md. After each step, tell me how to test it on my phone.

Start with step 1.
```
