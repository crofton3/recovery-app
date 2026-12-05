-- Run with `supabase test db` after `supabase db start`. CI runs this on every PR.
begin;
create extension if not exists pgtap with schema extensions;
select plan(21);

-- Every table the app uses exists.
select has_table('public', t, t || ' exists')
from unnest(array['user_settings','daily_logs','daily_status','checkins']) as t;

select has_table('public', 'schedule_items', 'schedule_items exists');
select col_not_null('public', 'schedule_items', 'plan', 'schedule_items.plan is not null');
select is(
  (select column_default from information_schema.columns
   where table_schema = 'public' and table_name = 'schedule_items' and column_name = 'plan'),
  '''[]''::jsonb',
  'schedule_items.plan defaults to an empty list'
);

select col_type_is('public', 'workout_sets', 'recovery', 'jsonb', 'workout_sets.recovery holds set observations');

select col_type_is('public', 'user_settings', 'program_notes', 'text', 'user_settings.program_notes holds the personal plan');

select has_table('public', 'runs', 'runs exists');
select col_not_null('public', 'runs', 'route', 'runs.route is not null');
select throws_ok(
  $$ insert into public.runs (date, started_at, duration_s, distance_m, pain) values (current_date, now(), 60, 100, 11) $$,
  '23514', null, 'runs.pain must be 0 to 10'
);

select is(
  (select count(*)::int from pg_extension where extname in ('pg_cron', 'pg_net')),
  2,
  'pg_cron and pg_net are installed for the WHOOP sync job'
);

select ok(
  exists (select 1 from cron.job where jobname = 'whoop-sync-twice-daily'),
  'WHOOP sync cron job is scheduled'
);

select has_table('public', 'health_daily', 'health_daily exists');
select has_view('public', 'recovery_daily', 'recovery_daily view exists');
select is(
  (select column_default from information_schema.columns
   where table_schema = 'public' and table_name = 'user_settings' and column_name = 'recovery_source'),
  '''whoop''::text',
  'the recovery source starts as WHOOP'
);
select throws_ok(
  $$ insert into public.user_settings (recovery_source) values ('fitbit') $$,
  '23514', null, 'user_settings.recovery_source only takes known sources'
);

insert into public.whoop_daily (date, recovery_score, hrv, strain) values ('2000-01-01', 60, 70, 12);
insert into public.health_daily (date, readiness, hrv_sdnn, load, sleep_hours, sleep_need_hours)
  values ('2000-01-01', 55, 45, 9, 6, 8);
select results_eq(
  $$ select source, score, load, hrv_rmssd, hrv_sdnn, sleep_performance
       from public.recovery_daily where date = '2000-01-01' order by source desc $$,
  $$ values ('whoop', 60::numeric, 12::numeric, 70::numeric, null::numeric, null::numeric),
            ('apple_health', 55::numeric, 9::numeric, null::numeric, 45::numeric, 75::numeric) $$,
  'recovery_daily has one row per source and keeps the HRV measures apart'
);
insert into public.health_daily (date, load) values ('2000-01-02', 5);
select is(
  (select sleep_performance from public.recovery_daily where date = '2000-01-02'),
  null::numeric,
  'recovery_daily leaves sleep performance empty when no sleep was measured'
);
select ok(
  (select reloptions @> array['security_invoker=true'] from pg_class where oid = 'public.recovery_daily'::regclass),
  'recovery_daily respects row level security'
);

select * from finish();
rollback;
