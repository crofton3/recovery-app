-- least() skips nulls, so a day with no sleep measured scored 100. Leave it empty instead.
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
         case when sleep_hours is not null
              then round(least(100, sleep_hours / nullif(coalesce(sleep_need_hours, 8), 0) * 100))
         end,
         baseline_nights
    from public.health_daily;
