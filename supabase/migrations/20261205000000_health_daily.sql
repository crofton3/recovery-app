-- Apple Health as a second source of recovery, sleep and load, next to WHOOP.
-- The iPhone reads HealthKit and uploads one summary per day. Raw samples never leave the phone.
create table if not exists public.health_daily (
  id uuid primary key default gen_random_uuid(),
  date date unique not null,
  readiness numeric,               -- our score, null while calibrating
  baseline_nights integer,         -- earlier nights of HRV the score was compared against
  hrv_sdnn numeric,                -- ms, overnight average
  rhr numeric,
  sleep_hours numeric,
  sleep_need_hours numeric,
  sleep_deep_hours numeric,
  sleep_rem_hours numeric,
  load numeric,                    -- our score, 0 to 21
  active_kcal numeric,
  exercise_min numeric,
  steps integer,
  walking_asymmetry numeric,       -- percent
  walking_speed numeric,           -- m/s
  walking_step_length numeric,     -- m
  walking_double_support numeric,  -- percent
  vo2max numeric,
  body_mass_lb numeric,            -- logged in Health by something other than this app
  workouts jsonb not null default '[]'::jsonb, -- workouts recorded outside this app
  source text default 'apple_health',
  synced_at timestamptz default now()
);

alter table public.health_daily enable row level security;

-- Single-user, no login yet (same pattern as the other tables).
create policy "anon_all_health_daily" on public.health_daily for all to anon using (true) with check (true);
create policy "auth_all_health_daily" on public.health_daily for all to authenticated using (true) with check (true);

alter table public.user_settings
  add column if not exists recovery_source text not null default 'whoop'
    check (recovery_source in ('whoop', 'apple_health', 'auto')),
  add column if not exists sleep_need_hours numeric not null default 8
    check (sleep_need_hours between 4 and 12);

-- One row per date per source, in shared terms. The two HRV measures differ, so they stay in separate columns.
-- security_invoker keeps the underlying tables' row level security in force.
create or replace view public.recovery_daily with (security_invoker = true) as
  select date, 'whoop'::text as source,
         recovery_score as score, strain as load,
         hrv as hrv_rmssd, null::numeric as hrv_sdnn,
         rhr, sleep_hours, sleep_performance,
         null::integer as baseline_nights
    from public.whoop_daily
  union all
  select date, 'apple_health'::text,
         readiness, load,
         null::numeric, hrv_sdnn,
         rhr, sleep_hours,
         round(least(100, sleep_hours / nullif(coalesce(sleep_need_hours, 8), 0) * 100)),
         baseline_nights
    from public.health_daily;

grant select on public.recovery_daily to anon, authenticated;
