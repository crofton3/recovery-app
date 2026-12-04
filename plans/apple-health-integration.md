# Plan: Apple Health integration (and retiring WHOOP)

Status: proposal · December 2026

## Goal

Replace WHOOP as the source of recovery, sleep and strain data with Apple Health, fed by the Apple Watch. At the same time, write what the app already logs (food, water, weight, runs, lifts) back into Health so Apple's Fitness and Health apps see the whole picture.

When this is done the app has no WHOOP code, no WHOOP secrets, and no WHOOP cron job. Your WHOOP history stays in the database and keeps showing up in Trends.

## Why this is a bigger change than swapping one API for another

| | WHOOP today | Apple Health |
|---|---|---|
| Where data is read | Server: the `whoop-sync` edge function calls the WHOOP API | **Only on the device.** HealthKit has no web API, so the iPhone (or Watch) has to read it and push it up |
| Auth | OAuth tokens in `whoop_tokens` | A one-time permission sheet on the phone. No tokens, nothing stored server-side |
| Recovery score | Given to us (`recovery_score`) | **Doesn't exist.** We compute our own "Readiness" score |
| Strain | Given to us (0–21) | **Doesn't exist.** We compute a "Load" from active energy and workout effort |
| Sleep performance | Given to us (%) | We compute it from time asleep against a sleep need |
| HRV | RMSSD | **SDNN** (a different measure, usually a lower number). Not comparable to old WHOOP values |

The HRV point matters: old WHOOP HRV and new Apple HRV shouldn't be plotted as one line or used as one baseline. The plan keeps them apart.

## Data we read from Health

| Health type | Used for |
|---|---|
| `heartRateVariabilitySDNN` | Readiness (main input) |
| `restingHeartRate` | Readiness |
| `sleepAnalysis` (asleep core / deep / REM, awake, in bed) | Sleep ring, sleep stages, Readiness |
| `respiratoryRate`, `appleSleepingWristTemperature` | Shown as context; flag illness-like nights (optional, phase 3) |
| `activeEnergyBurned`, `appleExerciseTime`, `stepCount` | Load ring |
| `workoutEffortScore` / `estimatedWorkoutEffortScore` (watchOS 11+) | Load: weights each workout by how hard it was |
| `HKWorkout` (all types) | Load; show non-app workouts (e.g. a Fitness+ class) on the calendar |
| `vo2Max`, `walkingSpeed`, `walkingStepLength`, `walkingAsymmetryPercentage`, `walkingDoubleSupportPercentage` | **Achilles-specific gait trends.** Walking asymmetry is a great objective return-to-normal signal after Achilles surgery |
| `bodyMass` | Prefill body weight in Trends if logged elsewhere (e.g. a smart scale) |

The gait metrics are the best thing Apple Health gives you that WHOOP never did. The phone collects them passively whenever you walk with it in a pocket. Plotting "walking asymmetry, left vs right" next to rehab phases is probably the most useful new chart in the app.

## Data we write to Health

| What the app logs | Health type |
|---|---|
| Fuel entries | `dietaryEnergyConsumed`, `dietaryProtein`, `dietaryCarbohydrates`, `dietaryFatTotal` (one sample per food row, so edits and deletes map 1:1) |
| Water | `dietaryWater` |
| Body check-in | `bodyMass`, `waistCircumference` |
| GPS runs (iPhone) | `HKWorkout` (running) with `HKWorkoutRoute` and distance |
| Strength sessions | `HKWorkout` (`traditionalStrengthTraining`), start/end from the session |

Each sample written by the app carries our row's id in `HKMetadataKeySyncIdentifier` with a version, so re-saving updates rather than duplicates, and a delete in the app deletes the Health sample.

Runs and lifts recorded **on the Watch** are saved to Health by the Watch workout session itself, so the phone mustn't write them a second time (see the Watch plan).

## Our own scores

All three are pure Swift functions in a new `Data/Readiness.swift`, unit tested with fixed inputs, the same way `StrainTarget` and `RunEngine` are tested today.

**Readiness (0–100), replaces WHOOP Recovery**

- Baselines: rolling 30-day mean and SD of overnight HRV (natural log) and resting HR, excluding the night being scored.
- `hrvZ = (ln(hrvToday) − mean) / sd`, `rhrZ = −(rhrToday − mean) / sd`, `sleepRatio = asleep / sleepNeed` (capped at 1.1).
- `readiness = clamp(50 + 18·hrvZ + 10·rhrZ + 25·(sleepRatio − 0.85), 0, 100)`. These weights are a starting point. Tune them against how you actually feel over the first month.
- **Calibrating state:** fewer than 7 nights of HRV means no score. Show "Calibrating · 4 of 7 nights" instead of a fake number.
- Same colour bands as now (green / yellow / red), always with a word ("Ready", "Steady", "Take it easy").

**Load (0–21-ish scale, replaces Strain)**

- Effort-weighted workout minutes plus active energy above a resting floor, mapped onto a log curve so the scale feels like the old strain number.
- `StrainTarget` stays, renamed `LoadTarget`, still driven by Readiness. Drop the manual "copy from the WHOOP app" override.

**Sleep (percent of need)**

- Need = 8 h baseline (a setting) + 0 to 45 min extra when yesterday's Load was high.
- A night belongs to the date you wake up: sleep samples ending between 12:00 the day before and 12:00 that day. This is the same rule WHOOP used, so the history lines up.

## Database

New migration `2026121x_health_daily.sql`:

```sql
create table public.health_daily (
  id uuid primary key default gen_random_uuid(),
  date date unique not null,
  readiness numeric,            -- our score, null while calibrating
  hrv_sdnn numeric,             -- ms, overnight average
  rhr numeric,
  sleep_hours numeric,
  sleep_need_hours numeric,
  sleep_deep_hours numeric,
  sleep_rem_hours numeric,
  load numeric,                 -- our score
  active_kcal numeric,
  exercise_min numeric,
  steps integer,
  walking_asymmetry numeric,    -- percent
  walking_speed numeric,        -- m/s
  vo2max numeric,
  source text default 'apple_health',
  synced_at timestamptz default now()
);
```

Plus a view `recovery_daily` that unions `whoop_daily` (mapped: `recovery_score → readiness`, `strain → load`, `hrv → hrv_rmssd`) and `health_daily`, with a `source` column. Trends reads the view, so the chart runs continuously across the switch, with a marker on the day you changed devices and HRV drawn as two separate series.

RLS and policies follow the existing single-user pattern. Add schema tests to `supabase/tests/database/schema.test.sql`.

**Security note:** the database still has no sign-in (see `docs/content/security.mdx`). Health data is more sensitive than lift logs. Only daily summaries go up, never raw samples, but this is a good moment to do the auth work too.

## iOS changes

1. **Capability & plist**: add the HealthKit entitlement and background delivery to `AchillesRecovery`, plus `NSHealthShareUsageDescription` and `NSHealthUpdateUsageDescription` in `project.yml` / `Info.plist`.
2. **`Data/HealthStore.swift`** (new, `@MainActor @Observable`)
   - `requestAuthorization()` for the read and write sets above.
   - `dailySummary(for date:)` using `HKStatisticsCollectionQuery` (sums and averages) and `HKSampleQuery` (sleep stages).
   - `HKObserverQuery` + `enableBackgroundDelivery` (hourly for HRV, sleep, RHR) so the morning score is ready before you open the app.
   - `HKAnchoredObjectQuery` for workouts, so only new ones are processed.
   - `upsertDaily()` writes to `health_daily` through the existing `API`.
3. **`Data/HealthWriter.swift`**: called from `FuelStore`, `AppStore` (water), `TrendsStore` (body), `RunStore`, `TrainStore` after their existing Supabase writes succeed.
4. **`AppStore`**: replace `whoop: WhoopDaily?` with `today: RecoveryDaily?`; `syncWhoop` becomes `refreshHealth`; remove `connectWhoop`, `whoopConnected`, `whoopMessage`.
5. **Today**: `WhoopCard` becomes `RecoveryCard`. The same ring cluster, labelled Readiness / Load / Sleep. "Connect WHOOP" becomes "Allow Apple Health", shown only when permission hasn't been asked.
6. **Trends**: read `recovery_daily`; add a Gait card (walking asymmetry and speed with rehab-phase bands behind them).
7. **Settings**: sleep need, and a "Write to Apple Health" toggle per category.
8. **`DemoBackend`**: replace WHOOP demo rows with demo `health_daily` rows so screenshots and tests still work.
9. **Tests**: `ReadinessTests` (baselines, calibrating state, clamping), `SleepWindowTests` (day attribution around midnight and naps), `LoadTests`, and an update to `DemoBackendTests`.

HealthKit doesn't run in this repo's Linux CI, so keep HealthKit calls behind a small `HealthSource` protocol and test the scoring against a fake.

## Removing WHOOP

Do this last, once a week of Health data looks right.

- [ ] Delete `WhoopConnector.swift`, WHOOP code in `AppStore`, `WhoopDaily` (replaced by `RecoveryDaily`), and the WHOOP copy in `TodayView` / `TrendsView`.
- [ ] Delete `supabase/functions/whoop-auth` and `whoop-sync`, and their `config.toml` entries.
- [ ] Migration: `select cron.unschedule('whoop-sync-twice-daily');`, then `drop table whoop_tokens, whoop_oauth_state;`. **Keep `whoop_daily`** as read-only history.
- [ ] `supabase secrets unset WHOOP_CLIENT_ID WHOOP_CLIENT_SECRET`, and delete the app in the WHOOP developer dashboard.
- [ ] Docs: replace `whoop.mdx` with `apple-health.mdx`, and update `_meta.js`, README, DESIGN.md (the "WHOOP recovery" token descriptions), data-model, troubleshooting, and screenshots.
- [ ] Update the security and schema SQL tests that mention WHOOP tables.

## Order of work

| Phase | What | Size |
|---|---|---|
| 1 | HealthKit permission, read HRV / RHR / sleep / active energy, `health_daily` table, Readiness + Load + Sleep scoring with tests, Today card switched over | ~3–4 days |
| 2 | Background delivery, Trends on `recovery_daily`, gait card | ~2 days |
| 3 | Write-back (food, water, weight, runs, lifts) with sync identifiers | ~2 days |
| 4 | Remove WHOOP (code, functions, cron, tables, secrets, docs) | ~1 day |

Phase 1 can ship while WHOOP is still connected. Running both for a few days lets you sanity-check the Readiness score against WHOOP Recovery before you take the band off for good.

## Open questions

- **Free Apple ID:** the README says the app runs on a free developer account. Check that HealthKit and background delivery provision on a Personal Team for your Xcode version. If they don't, Health needs the $99 program, and so does a Watch app that you don't want to reinstall every 7 days.
- Is 8 h the right default sleep need for you?
- Do you want Health's walking metrics shown in the Achilles tab as well as Trends?
