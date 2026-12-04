-- Personal progression plan text, kept as data so it never has to be written into the app's code.
alter table public.user_settings add column if not exists program_notes text;
