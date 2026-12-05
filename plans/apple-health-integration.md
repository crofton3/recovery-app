# Plan: Apple Health integration (alongside WHOOP)

Status: built, December 2026. How it works now is in `docs/content/apple-health.mdx`.

Differences from the proposal: connecting Apple Health moves an untouched WHOOP setting to Auto; `health_daily` also stores baseline nights, step length, double support, outside weight and outside workouts; respiratory rate and wrist temperature (marked optional) were left out; check-ins have no entry screen in the app, so they are copied to Health during each sync. Not yet checked on a real iPhone and Watch.

## Goal

Add Apple Health, fed by the Apple Watch, as a **second** source of recovery, sleep and strain data next to WHOOP. You choose which source the app uses, and can switch at any time. At the same time, write what the app already logs (food, water, weight, runs, lifts) back into Health so Apple's Fitness and Health apps see the whole picture.

WHOOP stays fully supported. If you ever decide to drop it, the last section is an optional checklist for removing it cleanly.

## Choosing a source

A new **Recovery source** setting, stored in `user_settings.recovery_source`:

| Setting | What the Today rings and Trends show |
|---|---|
| **WHOOP** | Today's behaviour: WHOOP Recovery / Strain / Sleep. Apple Health is still read for gait, steps and workouts if allowed |
| **Apple Health** | Our Readiness / Load / Sleep scores computed from Watch data. WHOOP isn't synced (the cron can stay or be paused) |
| **Auto** (default once both are connected) | WHOOP for a day if it has a recovery score, otherwise Apple Health. This covers days the strap is charging or left at home |

- Both sources keep syncing into their own tables (`whoop_daily`, `health_daily`), so switching is instant and loses nothing.
- Ring labels follow the source: "Recovery / Strain" for WHOOP, "Readiness / Load" for Apple Health, so a WHOOP score is never passed off as ours or the other way round. A small chip on the card names the source ("WHOOP" / "Apple Watch").
- Trends can overlay both on the same chart while you wear both, which is the easiest way to see whether the Readiness formula tracks WHOOP Recovery for you.
- Gait metrics (walking asymmetry, speed) come from Health whatever the setting, because WHOOP doesn't have them.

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

**Readiness (0–100), the Apple Health counterpart to WHOOP Recovery**

- Baselines: rolling 30-day mean and SD of overnight HRV (natural log) and resting HR, excluding the night being scored.
- `hrvZ = (ln(hrvToday) − mean) / sd`, `rhrZ = −(rhrToday − mean) / sd`, `sleepRatio = asleep / sleepNeed` (capped at 1.1).
- `readiness = clamp(50 + 18·hrvZ + 10·rhrZ + 25·(sleepRatio − 0.85), 0, 100)`. These weights are a starting point. Tune them against how you actually feel over the first month.
- **Calibrating state:** fewer than 7 nights of HRV means no score. Show "Calibrating · 4 of 7 nights" instead of a fake number.
- Same colour bands as now (green / yellow / red), always with a word ("Ready", "Steady", "Take it easy").

**Load (0–21-ish scale, the counterpart to Strain)**

- Effort-weighted workout minutes plus active energy above a resting floor, mapped onto a log curve so the scale feels like the old strain number.
- `StrainTarget` is reused for Load, driven by Readiness. The manual "copy from the WHOOP app" override only applies when the source is WHOOP.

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

Plus a view `recovery_daily` with one row per date **per source** (`source` = `whoop` or `apple_health`), mapping `whoop_daily` columns onto the same names (`recovery_score → score`, `strain → load`, `hrv → hrv_rmssd`). The app picks rows by the Recovery source setting, and Auto resolves per date. Trends can show one source or overlay both. HRV is always drawn as two separate series (RMSSD vs SDNN).

Also: `alter table user_settings add column recovery_source text default 'whoop' check (recovery_source in ('whoop','apple_health','auto'));`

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
4. **`AppStore`**: keep `whoop`, `syncWhoop`, `connectWhoop` as they are. Add `health: HealthDaily?`, `refreshHealth()`, `recoverySource`, and a computed `today: RecoveryDaily?` that applies the setting (including Auto's per-day fallback). On launch, refresh whichever sources are connected.
5. **Today**: `WhoopCard` becomes `RecoveryCard`, driven by `today`. The same ring cluster; labels and the source chip follow the source. Connect buttons for both ("Connect WHOOP", "Allow Apple Health"), each shown only when that source isn't set up. The strain-target override stays for WHOOP.
6. **Trends**: read `recovery_daily`; add a Gait card (walking asymmetry and speed with rehab-phase bands behind them).
7. **Settings**: Recovery source (WHOOP / Apple Health / Auto), sleep need, and a "Write to Apple Health" toggle per category.
8. **`DemoBackend`**: add demo `health_daily` rows alongside the WHOOP ones so screenshots and tests cover both sources.
9. **Tests**: `ReadinessTests` (baselines, calibrating state, clamping), `SleepWindowTests` (day attribution around midnight and naps), `LoadTests`, `RecoverySourceTests` (Auto picks WHOOP when present and Health otherwise), and an update to `DemoBackendTests`.

HealthKit doesn't run in this repo's Linux CI, so keep HealthKit calls behind a small `HealthSource` protocol and test the scoring against a fake.

## Optional, later: dropping WHOOP

Not part of this work. Do this only if you decide to stop wearing WHOOP. Your WHOOP history stays in `whoop_daily` and Trends keeps showing it.

- [ ] Set Recovery source to Apple Health, or just leave it on Auto. With no new WHOOP data, Auto already falls back to Health, so this alone is enough. The steps below only clean up.
- [ ] Delete `WhoopConnector.swift`, the WHOOP sync code in `AppStore`, and the WHOOP connect UI. Keep the read path for `whoop_daily` history.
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
| 4 | Recovery source setting with Auto fallback, both-source overlay in Trends, docs page `apple-health.mdx` | ~1 day |
| (later, optional) | Drop WHOOP, if you decide to | ~1 day |

Nothing here changes how WHOOP works today, and the default source stays WHOOP until you switch it. Wearing both for a few weeks lets you see how closely Readiness follows WHOOP Recovery for you before you rely on it.

## Open questions

- **Free Apple ID:** the README says the app runs on a free developer account. Check that HealthKit and background delivery provision on a Personal Team for your Xcode version. If they don't, Health needs the $99 program, and so does a Watch app that you don't want to reinstall every 7 days.
- Is 8 h the right default sleep need for you?
- Do you want Health's walking metrics shown in the Achilles tab as well as Trends?
- Should Auto prefer Apple Health instead of WHOOP when both have a score for the same day?
