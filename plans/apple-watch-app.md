# Plan: Apple Watch app

Status: built, not yet run on a real Watch · December 2026 · Depends on: [Apple Health integration](apple-health-integration.md), phase 1

## Goal

A deliberately simple Watch companion. It does the few things that are better on the wrist than on the phone, and nothing else:

1. **Glance at recovery**: the three rings from whichever source is selected (WHOOP Recovery / Strain / Sleep, or Apple Health Readiness / Load / Sleep), plus rehab phase and day. The watch app works the same whether you wear WHOOP, rely on the Watch, or both.
2. **Log the daily pain & swelling check**: crown to pick, one tap to save.
3. **Log sets during a lift** without touching the phone.
4. **Run/walk intervals with haptics**: the watch taps your wrist at each change, with live heart rate and no phone needed.
5. **Add water** in one tap.
6. **See the next milestone.**

Everything else (food entry, schedule editing, PT log, trends, settings) stays on the iPhone.

Design mockups: [`design/watch-mockups/index.html`](../design/watch-mockups/index.html).

## Design rules for the Watch

These are Recovery Aurora (see `DESIGN.md`) adapted to watchOS:

- **True black background** (`#000`) instead of `bg #070B14`, so OLED pixels switch off and the screen blends into the bezel. Cards stay `card #0F1626`.
- One idea per screen, and one glowing hero numeral per screen.
- **Two taps at most** to any action from the app's home screen.
- The Digital Crown is the input for numbers (pain, swelling, reps, weight). No keyboards.
- Haptics replace voice cues where they can. Voice is optional, through AirPods.
- Same colour per metric as the phone, always paired with a word or an SF Symbol.
- Touch targets fill the width. Text is at least 15 pt.

## Screens

| # | Screen | Shows | Actions |
|---|---|---|---|
| 1 | **Today** (home) | Recovery or Readiness ring hero (labelled by source), small Load and Sleep rings, "Phase 2 · Day 41" | Tap a ring → value detail. Scroll → the cards below |
| 2 | **Check-in** | Pain 0–10, then swelling 0–3 | Crown to pick, then **Log**. Auto-hides once logged today |
| 3 | **Workout** | Next exercise, "3 × 12", last time's value, set dots | **Done set** (crown adjusts reps/weight first). Then a rest timer with a haptic at the end |
| 4 | **Run/walk** | RUN / WALK in big type, time left in the interval, distance, heart rate, pace | Start / pause / end. Swipe for the workout controls page |
| 5 | **Water** | Ring toward the daily target | **+8 oz** / **+16 oz** (follows the app's oz units) |
| 6 | **Milestone** | Current phase, next milestone, days since surgery | Read-only |
| — | **Complications** | Circular: Readiness. Rectangular: phase, day and last pain. Corner: water. Smart Stack: next workout or check-in due | Tap opens the app on that screen |
| — | **Notifications** | Workout reminder, 8 PM check-in | Actionable: "Start", "Log pain…" |

## Architecture

```
iPhone app (source of truth) ──── Supabase
   ▲    │ WatchConnectivity
   │    ▼   applicationContext: today snapshot
   │        transferUserInfo:   queued writes from watch
Watch app ── HealthKit (on watch): HR, workouts, sleep
   └── WidgetKit complications (read App Group snapshot)
```

### Targets (`ios/project.yml`)

- `AchillesWatch`: `type: application`, `platform: watchOS`, deployment target watchOS 10.0. Add it as a dependency of `AchillesRecovery` so it installs together.
- `AchillesWatchWidgets`: watchOS WidgetKit extension for complications and the Smart Stack.
- Shared sources: `Shared/`, `Design/Theme.swift`, `Data/RunEngine.swift`, `Data/WeeklyProgram.swift`, `Data/Readiness.swift`, and the plain model structs from `Models.swift` (split those out of the UIKit-dependent file first).
- App Group `group.<bundle>.achilles` so the watch app and its complications share the latest snapshot.
- HealthKit entitlement on the watch target.

### Data flow

- **Phone → Watch:** after every refresh, the phone sends a small `WatchSnapshot` (today's scores, phase, day, today's plan with last-time values, water so far and target, whether the check-in is done, next milestone) via `updateApplicationContext`. Only the latest one matters, and it arrives even if the watch app is closed.
- **Watch → Phone:** each action (check-in, set, water) becomes a `WatchWrite` with a client-generated UUID, sent with `transferUserInfo`. It's queued, survives the phone being out of range, and is delivered in order. The phone writes it to Supabase using the existing stores, then sends a fresh snapshot. The UUID makes retries idempotent.
- **Offline:** the watch applies writes to its local snapshot right away (optimistic), so the UI never waits on the phone.
- **Later (optional):** let the watch call Supabase directly over Wi-Fi/LTE when the phone is unreachable. It isn't needed for v1.

### Workouts on the watch

- **Runs:** `HKWorkoutSession` (`.running`, outdoor) + `HKLiveWorkoutBuilder` gives heart rate, distance and route from the watch's own GPS. `RunEngine` (shared) drives the run/walk segments. Use `WKInterfaceDevice.play(.start / .stop / .notification)` for segment changes, with distinct haptics for "run" and "walk" plus a countdown tap 5 s before each change.
- **Lifts:** `HKWorkoutSession` (`.traditionalStrengthTraining`) runs while sets are logged, so the session gets heart rate and calories, and shows up in Activity rings.
- **Mirroring to the phone:** `startMirroringToCompanionDevice()` lets the phone show the existing Run Live Activity / Dynamic Island for a run started on the watch.
- **Saving:** the watch saves the `HKWorkout` to Health. The phone sees it through its anchored workout query (from the Health plan), matches it to the watch's `RunRecord` or session by UUID in the workout metadata, and writes `runs` / `workout_sessions` in Supabase. The phone must **not** also write that workout to Health (check `HKSource` / metadata).
- After a watch run, ask "How did the Achilles feel?" (0–10) before the summary.

### Complications & Smart Stack

- WidgetKit families: `accessoryCircular`, `accessoryRectangular`, `accessoryCorner`, `accessoryInline`.
- The timeline reads the App Group snapshot. The phone calls `WidgetCenter.reloadAllTimelines()` indirectly, via `transferCurrentComplicationUserInfo` when scores change (that has a daily budget, so use it for the morning score and the check-in).
- Smart Stack relevance (`RelevantContext`): the workout widget is relevant around its scheduled time, and the check-in widget from 7 PM until it's logged.

### Notifications

The existing local notifications (`NotificationPlanner`) already show on the watch. Add categories with actions: `WORKOUT` → "Start" (opens screen 3) and `CHECKIN` → "Log" (opens screen 2). Write a custom long-look notification for the check-in with a quick 0–10 picker.

## What was built

Phases 0 to 5 are written. Two things from the plan were left out, and a few things differ:

- **Left out:** mirroring a Watch run to the phone's Live Activity (`startMirroringToCompanionDevice`), and the actionable notification categories and long-look notification. Watch-opening notification actions need Watch-local notifications, which is a bigger change.
- **Differs:** no model split was needed, because the model files only import Foundation. `RunRecord` moved to its own file so the Watch can use it. Runs and lifts from the Watch are deduplicated by who wrote them (the Watch's bundle ID starts with the phone's) and by run ID, not by metadata on the workout. Watch runs are distance-based (miles), like the phone, not time-based like the mockup.
- **Config:** `APP_BUNDLE_ID` replaces `PRODUCT_BUNDLE_IDENTIFIER` in `Local.xcconfig`, so the Watch app, widgets and App Group are named from one value.

## Order of work

| Phase | What | Size |
|---|---|---|
| 0 | Split models out of UIKit files; add an empty `AchillesWatch` target that builds; App Group | ~0.5 day |
| 1 | WatchConnectivity snapshot + write queue; Today, Check-in, Water, Milestone screens | ~3 days |
| 2 | Run/walk workout session with haptics, HR, mirroring to the phone Live Activity, save + dedupe | ~3–4 days |
| 3 | Strength workout session + set logging with crown + rest timer | ~2–3 days |
| 4 | Complications, Smart Stack, actionable notifications | ~2 days |
| 5 | Docs page "Apple Watch", screenshots, tests | ~1 day |

## Testing

- Unit tests (iOS test target, run on the simulator): `WatchSnapshot` encoding, `WatchWrite` idempotency (the same UUID twice gives one row), workout de-duplication.
- `RunEngine` is already tested and shared, so the interval logic doesn't need new tests.
- Manual checklist on a real watch: a run with the phone left at home, check-in while the phone is out of range (it syncs later), complication updates after the morning score, mirrored Live Activity.

## Things that need a Mac / your hardware

Nothing in this plan can be built or run in the cloud container, which is Linux. You need Xcode on a Mac, a paired Apple Watch, and a signing team that supports HealthKit and watchOS apps. On a free Apple ID, apps expire after 7 days and have to be reinstalled. A watch app makes that more annoying, which is a real reason to consider the paid developer program.
