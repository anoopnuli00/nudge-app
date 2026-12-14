# Checklist and habit app — product description

Copy of the shared doc, 10 Dec 2026. Read this first, then look at `screens/` (pictures) and `designs/` (screen source files).

## Overview

A personal phone app for daily checklists, reminders and good habits. You add things by typing or by speaking, keep streaks going, see how you did each week and month, and talk to a built-in AI helper called **Nudge** that learns how you work and plans around it.

- **Who it is for:** one person, the owner. No teams, no sharing in version 1.
- **Main promise:** fewer missed tasks and longer habit streaks, with less typing.
- **Working names:** the app has no name yet. The AI helper is called Nudge for now.

**Choices assumed here (change them if you want):**

| Topic | Choice for version 1 | Why |
| --- | --- | --- |
| Platform | Android phone first, built so iPhone can come later | One codebase, easy to test on your own phone |
| Data storage | Saved only on the phone, works offline, no login | Private, simple, nothing to host |
| AI | Claude API (your own API key) | Strong at understanding plain speech and planning |
| Voice to text | The phone's built-in speech recognition | Free, fast, works for English and Indian accents |

## Core features

| Feature | What it does | Screen |
| --- | --- | --- |
| Daily checklist | List of today's tasks and habits, tick to mark done, progress ring for the day | Today |
| Reminders | Phone notification before a task (15 min, 30 min, 1 hour), repeat daily, weekdays or custom days | New task |
| Habits and streaks | Good habits you check in every day; count of days in a row, best streak, last 7 days | Habits |
| Stats | Week and month view: % done, tasks done, streaks, bar chart, month habit map | Stats |
| Voice notes | Speak, see the words live, AI turns them into tasks, reminders or habits; voice clip can be attached to a task | Voice note, New task |
| Nudge AI helper | Chat helper that learns your patterns, gives tips, moves tasks, plans a day or week | AI helper, tip card on Today |

**Not in version 1:** sharing with other people, login and cloud sync, calendar sync, home screen widget, dark mode.

## Design and style

Pictures of every screen are in `screens/`. The source of each screen is in `designs/` (HTML; copy sizes and colours from the inline styles, ignore the `<script>` parts and the sample data). Live canvas: https://claude.ai/artifact/VoGgQzHXvTTHLkJGb2bQos

The look is soft and light: white cards on a pale lavender background, a purple gradient for main actions, and pink for "add" and "record".

**Colours**

| Name | Hex | Used for |
| --- | --- | --- |
| Background | #F4F4FB | Screen background |
| Card | #FFFFFF | Cards, bottom bar |
| Primary | #6C6CF0 | Main colour, selected tab, links |
| Primary light | #A88BF2 | End of gradient on buttons |
| Gradient | #6C6CF0 → #9C86F2 → #D9A0E8 | Progress card, streak card, voice header |
| Accent pink | #F2557A | Add (+) button, record button, alerts |
| Text | #1E1F2E | Main text |
| Muted text | #6B6E85 | Labels, times, hints |
| Soft purple | #EAE8FD | Habit tags, selected chips |
| Soft blue | #E3F1FF (text #1F64B8) | Work tags |
| Soft pink | #FFE8EE (text #C2304F) | Reminder tags |
| Streak orange | #C2610C | Streak counts |
| Good green | #2FB37A | "Day done" dots |

**Type:** Poppins. Screen titles 24px semi-bold, card titles 14–15px, labels 11–12px. Body text 13–14px or more.

**Shapes:** cards with 18–24px round corners, buttons 12–18px, the main mic button is a circle. Spacing in steps of 4 (mostly 8, 12, 16, 20). Phone frame 390 × 844.

**Icons:** simple line icons, 1.8–2px stroke (Lucide icons match well). No emoji.

**Bottom bar** (on Today, Stats, Habits): Today · Stats · big round mic button in the middle · Habits · Nudge. A pink round + button floats above the bar on Today.

## Screens

Seven screens. The first time the app opens it shows Welcome; after that it always opens on Today. See `screens/0-screen-map.png` for how they connect. Today is the hub. Saving on Voice note or New task returns to Today, and the "New habit" button on Habits also opens New task.

### 1. Welcome (first open only) — `designs/Welcome.dc.html`

- Drawing at the top: purple-pink rings around a gradient square with a white tick.
- Heading "Hi there! What should we call you?" and one line about Nudge.
- One text box: "Your name". Border turns purple when there is text.
- "Let's start" button: grey and disabled while empty, purple gradient once a name is typed. Shows "Nice to meet you, (name)!".
- Tap "Let's start" → save the name → go to Today. Never show this screen again.
- Small line: "You can change this later in Settings".

### 2. Today (home) — `designs/Main.dc.html`

- Top: profile icon, greeting by time of day plus the name ("Good evening, (name)"), today's date, bell button with a red dot when reminders are waiting.
- Week strip Mon–Sun. Today is a purple pill. Past days show a green dot if the day was good. Tap a day to see its list.
- Progress card (gradient): ring with % done, "4 of 7 done", and the overall streak ("12-day streak"). Updates live as tasks are ticked.
- Nudge tip card: one short tip from the AI. Tap opens the AI helper.
- "Today's checklist" with "3 left". Each row: tick box, title, time, coloured tag (Habit, Work, Reminder), wave icon if it has a voice note. Ticked rows show struck-through text.
- Pink + button → New task. Mic button in the bottom bar → Voice note.
- Swipe a row left to delete, right to move to tomorrow (not drawn, suggested).

### 3. Stats — `designs/Stats.dc.html`

- Title "Your stats" with the date range and ‹ › arrows to go back or forward.
- Week / Month switch.
- Three small tiles: Done %, Tasks done, Streak — each with a short change line ("+6% vs last week").
- Bar chart "Tasks completed": Week = one bar per day Mon–Sun; Month = one bar per month for the last 6 months. The current bar is the gradient, the rest light purple, future days empty.
- AI insight line under the chart ("Tuesday was your best day...").
- Month habit map: a calendar of the month, each day shaded by how many habits were done (4 shades, Less → More). Today has a pink outline.

### 4. Habits — `designs/Habits.dc.html`

- Title "Good habits", "3 of 5 checked in today", and a "New habit" button.
- Streak card (gradient): longest active streak ("21 days"), which habit, a bar showing how close it is to the best ever ("13 more days to beat your best").
- One card per habit: coloured icon, name, "12-day streak" in orange (or "Streak broken · start again today" in red), a big check-in button, and 7 small bars for the last 7 days (purple = done, pink = missed, dashed = today not yet) with "Best 34".

### 5. Voice note — `designs/Voice.dc.html`

- Gradient header with close (X), language chip ("English · Auto"), "Voice note", a live dot with "Listening · 00:14", and a moving sound wave.
- "What you said" card: the words appear live as you speak.
- "Nudge made 3 items" card: each item the AI found, with title, details (date, time, list), and a tag (Reminder, Task, Habit). Tap a row to keep or skip it.
- Bottom: Discard · pink pause/record button · "Save 3" button.

### 6. AI helper (Nudge) — `designs/Assistant.dc.html`

- Header: back arrow, Nudge icon, "Learns how you work".
- "What Nudge knows about you" card: small chips of learned facts ("Most active 7–10 AM", "Skips tasks after 10 PM"). Tap a chip to edit or remove it.
- Chat: your messages on the right (gradient), Nudge on the left (white). Nudge answers can hold action buttons ("Move to 8:30 PM" / "Keep as is") and plan cards ("Add all to Saturday").
- Bottom: quick-ask chips ("Plan my week", "Why did my streak break?", "Clear overdue"), a text box, and a pink mic button.

### 7. New task — `designs/AddTask.dc.html`

- Close (X), title "New habit / task / reminder" (follows the switch).
- Switch: Task · Habit · Reminder.
- Card: Title box, Notes box, voice clip player (play, wave, length) and a mic button to record one.
- Card: Starts (date), Time, Remind me (15 min / 30 min / 1 hour before).
- Card: Repeat (Never, Daily, Weekdays, Custom) and Category chips (Habit, Work, Health, Bills, + New).
- "Smart timing" switch: lets Nudge move the task to a time you usually get things done.
- Big "Save" button fixed at the bottom.

## Nudge, the AI helper

Nudge is not a separately trained model. It is the Claude API plus a small "profile" of you that the app builds from your own data and sends with each request. That is what makes it feel personal, and it is cheap and easy to change.

**What Nudge learns (the profile)**

- Your name and wake/sleep times (asked once, editable).
- When you usually finish tasks (for example 7–10 AM), and when you usually skip them (after 10 PM).
- Which habits you miss most, and on which days.
- Repeating things you mention: bill dates, weekly chores, people you call.
- Facts you tell it directly ("I go to the gym Mon, Wed, Fri").

The app works out the time-based facts itself from your task history once a day (simple counting, no AI needed). Facts from chat are saved when Nudge suggests one and you accept it. All facts show as chips on the AI helper screen; you can edit or delete any of them.

**What Nudge can do**

| Action | Example |
| --- | --- |
| Turn speech or text into items | "Call the bank tomorrow at 11" → reminder for Fri 11:00 AM |
| Suggest a better time | Reading keeps failing after 10 PM → suggest 8:30 PM |
| Plan a day or a week | "Plan my Saturday, keep it light" → 4 items with times |
| Explain stats | "Why did my streak break?" → points to the missed days |
| Clean up | "Clear overdue" → move or delete old open tasks |
| Daily tip | One short tip on the Today screen each morning |

**How to call the AI**

- Send: a system prompt (who Nudge is, tone: short, plain words, kind), the profile, today's and the next 7 days' tasks, the last 14 days of results, and the user's message.
- Ask Claude to reply with JSON when it wants to change something: a short message plus a list of actions such as `create_task`, `update_task`, `delete_task`, `create_habit`, `add_profile_fact`. The app shows these as buttons; nothing changes until you tap.
- Use a small, fast model for voice-to-items and daily tips, a bigger model for planning chats.

**Privacy:** data stays on the phone. Only the parts needed for one request are sent to the AI. Keep the API key out of the app code (see the tech section).

## Voice to text

1. Tap the mic → Voice note screen opens and starts listening right away.
2. Speech is turned into words live on the phone (built-in speech recognition). The words show in "What you said" as you talk. The audio is also saved as a short clip.
3. Tap pause to stop. Tap again to go on.
4. When you stop, the text goes to Nudge with today's date and time. Nudge returns a list of items: type (task, reminder, habit, note), title, date, time, repeat, list.
5. The items show under "Nudge made 3 items". Tap any row to skip it.
6. "Save" adds the kept items. The voice clip is attached to each item it made, so you can play it later from New task.
7. "Discard" throws everything away.

**Other places:** the mic on New task records a clip for that one task (no AI split). The mic on the AI helper screen sends your speech as a chat message.

**Edge cases:** no internet → save the words as one plain task and split them later. Nothing heard for 8 seconds → stop and show "Didn't catch that, try again". Mixed English and Telugu or Hindi → keep the words as heard; Nudge still makes the items in English.

## Data and rules

Five tables on the phone (SQLite) are enough for version 1.

| Table | Main fields |
| --- | --- |
| user | name, wake_time, sleep_time, created_at |
| item | id, type (task / reminder / habit), title, notes, category, date, time, repeat_rule, remind_before_min, smart_timing (yes/no), voice_clip_path, created_at |
| check_in | id, item_id, date, done (yes/no), done_at |
| profile_fact | id, text, source (auto / chat / user), active (yes/no), created_at |
| chat_message | id, role (user / nudge), text, actions_json, created_at |

**Repeats:** a habit or repeating task is stored once in `item`. Each day it shows on Today if its repeat rule matches that day. Ticking it writes one `check_in` row for that date.

**Streak rules**

- A habit's streak = number of days in a row, ending today or yesterday, with a done check-in on every day the habit was due.
- Days the habit is not due (for example Tuesday for a Mon/Wed/Fri habit) do not break the streak.
- If today is not done yet, the streak still counts up to yesterday. It breaks only when a due day passes with no check-in.
- Best streak = the longest run ever. Keep it stored so it never has to be worked out from scratch.
- Overall streak (on Today) = days in a row where at least 80% of that day's items were done.

**Stats math**

- Done % = done check-ins ÷ items due in that period. Future days do not count.
- Change line = this period's % minus last period's %.
- Habit map shade per day: 0 habits done = lightest, then 1–33%, 34–66%, 67–100% of that day's habits.

**Reminders:** schedule a local phone notification at time minus remind_before. For repeating items, schedule the next 7 days and top up each time the app opens. Tapping the notification opens Today with that row highlighted. The notification has "Done" and "Snooze 15 min" buttons.

## Tech and build plan

| Need | Suggestion |
| --- | --- |
| App framework | Expo (React Native) with Expo Router — Android now, iPhone later from the same code |
| Storage | expo-sqlite (on the phone) |
| Notifications | expo-notifications (local, no server) |
| Speech to text | expo-speech-recognition (uses the phone's own engine, live words) |
| Voice clips | expo-audio |
| Charts and rings | react-native-svg (draw by hand, like the design) |
| Font and icons | @expo-google-fonts/poppins, lucide-react-native |
| AI | Claude API: a small model (Haiku) for voice-to-items and tips, Sonnet for planning chat |
| API key | For personal use: paste it once in Settings, keep it in expo-secure-store. If you ever share the app, move calls to a tiny server (for example a Cloudflare Worker) so the key is never in the app |

**Build order** (each step ends with something you can test on your phone)

1. Project setup, fonts, colours, bottom bar, empty screens with navigation.
2. Welcome screen and saving the name.
3. Database tables, New task screen, Today list with ticking and the progress ring.
4. Repeats, Habits screen, streak rules.
5. Reminders and notifications.
6. Stats screen (week, month, habit map).
7. Voice note: live speech to text and clip saving.
8. Nudge: API key in Settings, voice-to-items, then chat, tips and profile chips.
9. Polish: empty states, swipe actions, loading and error states, app icon.
