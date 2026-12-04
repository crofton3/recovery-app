-- Additive: leaves all exercises, schedules and historical sets intact.
alter table public.workout_sets add column if not exists recovery jsonb;
