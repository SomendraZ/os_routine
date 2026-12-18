-- Run only against an empty, disposable PostgreSQL database.
\set ON_ERROR_STOP on
do $$ begin create role anon nologin; exception when duplicate_object then null; end $$;
do $$ begin create role authenticated nologin; exception when duplicate_object then null; end $$;
create schema auth;
create table auth.users (id uuid primary key, raw_user_meta_data jsonb);
create function auth.uid() returns uuid language sql stable
as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
grant usage on schema auth to authenticated, anon;
\ir ../../supabase/migrations/20261209000000_routine_os.sql

insert into auth.users values
 ('00000000-0000-0000-0000-000000000001','{"full_name":"First User"}'),
 ('00000000-0000-0000-0000-000000000002','{"full_name":"Second User"}');

\ir ../../supabase/migrations/20261209000100_historical_completion.sql
\ir ../../supabase/migrations/20261209000200_timetable_lifecycle.sql
\ir ../../supabase/migrations/20261209000300_remove_preparation_date.sql
\ir ../../supabase/migrations/20261210000500_routine_day_4am.sql
\ir ../../supabase/migrations/20261210000600_sleep_based_routine_day.sql
\ir ../../supabase/migrations/20261216000000_routine_analytics_archive.sql
create or replace function public.routine_today() returns date language sql volatile set search_path = ''
as $$ select date '2026-12-16' $$;
insert into public.routine_templates(id, user_id, start_date, end_date, routine_data, day_start_minutes)
values ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000001',
  date '2026-12-01', date '2026-12-01', '{}'::jsonb, 360);
with pinned as (
  insert into public.daily_routines(user_id, routine_date, routine_type, routine_template_id, routine_snapshot)
  values ('00000000-0000-0000-0000-000000000001', date '2026-12-01', 'regular',
    '10000000-0000-0000-0000-000000000001',
    '{"activities":[{"id":"sleep"}]}'::jsonb)
  returning *
)
select public.initialize_routine_logs(pinned) from pinned;

set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
do $$
declare
  owner_id uuid := auth.uid();
  pinned public.daily_routines;
  saved public.daily_routines;
begin
  select * into strict pinned from public.daily_routines where routine_date = date '2026-12-01';
  perform public.delete_timetable_version(pinned.routine_template_id, owner_id);
  select * into strict saved from public.daily_routines where id = pinned.id;
  if saved.routine_template_id is not null
      or saved.historical_template_id is distinct from pinned.routine_template_id
      or saved.day_start_minutes is distinct from 360
      or saved.routine_snapshot is distinct from pinned.routine_snapshot then
    raise exception 'Deleted timetable altered the historical plan';
  end if;
  perform public.set_activity_completion(saved.routine_date, 'sleep', saved.generation, true,
    gen_random_uuid(), 0, null, saved.routine_type, null, owner_id);
  if not exists (select 1 from public.activity_logs where daily_routine_id = saved.id
      and activity_id = 'sleep' and is_completed and revision = 1) then
    raise exception 'Detached plan lost its completion history';
  end if;
  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
  if exists (select 1 from public.daily_routines where id = saved.id)
      or exists (select 1 from public.activity_logs where daily_routine_id = saved.id) then
    raise exception 'Detached plan leaked to another owner';
  end if;
end $$;
reset role;
\echo Historical analytics preservation checks passed.

-- Apply the permanent-deletion migration to the detached history above.
\ir ../../supabase/migrations/20261217000000_purge_timetable_history.sql
do $$
begin
  if exists (select 1 from public.daily_routines where historical_template_id is not null)
      or exists (select 1 from public.activity_logs)
      or exists (select 1 from public.completion_operations) then
    raise exception 'The confirmed orphan survived migration cleanup';
  end if;
end $$;

insert into public.routine_templates(id, user_id, start_date, end_date, routine_data, archived)
values
 ('10000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000001',
  date '2026-12-14', date '2026-12-20', '{"regular":{"activities":[{"id":"study"}]}}', false),
 ('10000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000001',
  date '2026-12-10', date '2026-12-13', '{"regular":{"activities":[{"id":"study"}]}}', true);
with pinned as (
  insert into public.daily_routines(user_id, routine_date, routine_type, routine_template_id, routine_snapshot)
  values
   ('00000000-0000-0000-0000-000000000001', date '2026-12-14', 'regular',
    '10000000-0000-0000-0000-000000000002', '{"activities":[{"id":"study"}]}'),
   ('00000000-0000-0000-0000-000000000001', date '2026-12-13', 'regular',
    '10000000-0000-0000-0000-000000000003', '{"activities":[{"id":"study"}]}')
  returning *
)
select public.initialize_routine_logs(pinned) from pinned;
insert into public.daily_routines(user_id, routine_date, routine_type)
values ('00000000-0000-0000-0000-000000000001', date '2026-12-17', 'cheat_day');

create function public.reject_test_timetable_deletion() returns trigger language plpgsql as $$
begin
  if current_setting('routine_test.reject_delete', true) = 'yes' then
    raise exception 'Test deletion failure';
  end if;
  return old;
end $$;
create trigger reject_test_timetable_deletion before delete on public.routine_templates
for each row execute function public.reject_test_timetable_deletion();

set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
do $$
declare
  owner_id uuid := auth.uid();
  target uuid := '10000000-0000-0000-0000-000000000002';
  retained uuid := '10000000-0000-0000-0000-000000000003';
  receipt uuid := gen_random_uuid();
  result jsonb;
begin
  perform public.set_activity_completion(date '2026-12-14', 'study', 1, true,
    receipt, 0, null, 'regular', target, owner_id);
  perform public.change_today_routine(date '2026-12-16', 'cheat_day', 0, owner_id);
  if not exists (select 1 from public.daily_routines where override_template_id = target) then
    raise exception 'New override was not linked';
  end if;

  perform set_config('routine_test.reject_delete', 'yes', true);
  begin
    perform public.purge_timetable_version(target, owner_id);
    raise 'Deletion unexpectedly succeeded' using errcode = 'XX000';
  exception when raise_exception then
    if sqlerrm <> 'Test deletion failure' then raise; end if;
  end;
  if not exists (select 1 from public.daily_routines where routine_template_id = target)
      or (select count(*) from public.activity_logs) <> 2 then
    raise exception 'Deletion failure did not roll back dependent records';
  end if;
  perform set_config('routine_test.reject_delete', 'no', true);
  result := public.purge_timetable_version(target, owner_id);
  if (result->>'daily_routines')::int <> 2 or (result->>'activity_logs')::int <> 1
      or exists (select 1 from public.routine_templates where id = target)
      or exists (select 1 from public.daily_routines where routine_template_id = target or override_template_id = target)
      or not exists (select 1 from public.daily_routines where routine_template_id = retained)
      or not exists (select 1 from public.daily_routines where routine_date = date '2026-12-17')
      or (select count(*) from public.activity_logs) <> 1 then
    raise exception 'Deletion removed the wrong records';
  end if;
  if (public.purge_timetable_version(target, owner_id)->>'daily_routines')::int <> 0 then
    raise exception 'Repeated purge found deleted records';
  end if;
  perform public.initialize_today_routine(date '2026-12-16', owner_id);
  if exists (select 1 from public.daily_routines where routine_date = date '2026-12-16') then
    raise exception 'Removed schedule regenerated';
  end if;
end $$;
reset role;
do $$
begin
  if exists (select 1 from public.completion_operations where routine_date = date '2026-12-14') then
    raise exception 'Purged history left a completion receipt';
  end if;
end $$;
\echo Permanent timetable deletion checks passed.

\ir ../../supabase/migrations/20261217000100_materialize_imported_routine_days.sql
select length(set_config('routine_test.import_payload', ((pg_read_file(:'sample_path')::jsonb - 'sunday') ||
  jsonb_build_object('sunday_revision', pg_read_file(:'sample_path')::jsonb->'sunday'))::text, false)) as template_bytes;
create or replace function public.routine_today() returns date language sql volatile set search_path = ''
as $$ select coalesce(nullif(current_setting('routine_test.import_today',true),'')::date, date '2026-12-16') $$;

create function public.reject_test_history_generation() returns trigger language plpgsql as $$
begin
  if current_setting('routine_test.reject_generation', true) = 'yes' then
    raise exception 'Test history generation failure';
  end if;
  return new;
end $$;
create trigger reject_test_history_generation before insert on public.daily_routines
for each row execute function public.reject_test_history_generation();
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
do $$
declare
  owner_id uuid := auth.uid();
  payload jsonb := current_setting('routine_test.import_payload')::jsonb;
  data jsonb;
  target uuid;
  day_record public.daily_routines;
  planned_count int;
begin
  perform set_config('routine_test.reject_generation', 'yes', true);
  begin
    perform public.import_timetable_and_snapshot(date '2026-12-10', date '2026-12-11', payload, owner_id);
    raise 'Import unexpectedly succeeded' using errcode = 'XX000';
  exception when raise_exception then
    if sqlerrm <> 'Test history generation failure' then raise; end if;
  end;
  if exists (select 1 from public.routine_templates where start_date = date '2026-12-10')
      or exists (select 1 from public.daily_routines where routine_date between date '2026-12-10' and date '2026-12-11') then
    raise exception 'Failed materialization left a partial import';
  end if;
  perform set_config('routine_test.reject_generation', 'no', true);
  data := public.import_timetable_and_snapshot(date '2026-12-10', date '2026-12-11', payload, owner_id);
  select id into strict target from public.routine_templates where start_date = date '2026-12-10';
  if (select count(*) from public.daily_routines where routine_template_id = target) <> 2
      or data->'days'->'2026-12-10'->>'routine_template_id' is distinct from target::text
      or data->'days'->'2026-12-11'->>'routine_template_id' is distinct from target::text then
    raise exception 'Historical plans were not returned by import';
  end if;
  select * into strict day_record from public.daily_routines where routine_date = date '2026-12-10';
  select count(*) into planned_count from public.activity_logs where daily_routine_id = day_record.id;
  if planned_count <> jsonb_array_length(payload->'regular'->'activities')
      or exists (select 1 from public.activity_logs where is_completed) then
    raise exception 'Imported plans have missing or fabricated completion records';
  end if;
  perform public.set_activity_completion(day_record.routine_date,
    payload->'regular'->'activities'->0->>'id', 1, true,
    gen_random_uuid(), 0, null, 'regular', target, owner_id);
  begin
    perform public.import_timetable_and_snapshot(date '2026-12-10', date '2026-12-11', payload, owner_id);
    raise 'Overlapping import unexpectedly succeeded' using errcode = 'XX000';
  exception when exclusion_violation then null;
  end;
  perform public.routine_snapshot(date '2026-12-16', owner_id);
  if (select count(*) from public.activity_logs where daily_routine_id = day_record.id) <> planned_count
      or not exists (select 1 from public.activity_logs where daily_routine_id = day_record.id and is_completed) then
    raise exception 'A repeated import or sync changed completion history';
  end if;
  data := public.import_timetable_and_snapshot(date '2026-12-16', date '2026-12-18', payload, owner_id);
  if data->'days'->'2026-12-16'->'routine_snapshot' is null
      or data->'days' ? '2026-12-17' then
    raise exception 'Import did not distinguish the current day from future plans';
  end if;
  perform set_config('routine_test.import_today', '2026-12-17', true);
  data := public.routine_snapshot(date '2026-12-17', owner_id);
  if not (data->'days' ? '2026-12-17') or data->'days' ? '2026-12-18' then
    raise exception 'Later sync did not advance through the new routine day';
  end if;
  perform public.purge_timetable_version(target, owner_id);
  data := public.routine_snapshot(date '2026-12-17', owner_id);
  if data->'days' ? '2026-12-10' or data->'days' ? '2026-12-11' then
    raise exception 'Synchronization restored a deleted timetable';
  end if;
end $$;
reset role;
\echo Historical routine import synchronization checks passed.

set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
do $$
declare
  owner_id uuid := auth.uid();
  payload jsonb := current_setting('routine_test.import_payload')::jsonb;
  saved public.daily_routines;
begin
  payload := jsonb_set(payload, '{sunday_revision,name}', '"Sunday Revision"');
  perform public.import_timetable_and_snapshot(date '2026-12-13', date '2026-12-13', payload, owner_id);
  select * into strict saved from public.daily_routines where routine_date = date '2026-12-13';
  perform public.set_activity_completion(saved.routine_date, 'sleep', 1, true,
    gen_random_uuid(), 0, null, 'sunday_revision', saved.routine_template_id, owner_id);
  perform set_config('routine_test.sunday_id', saved.id::text, false);
end $$;
reset role;

\ir ../../supabase/migrations/20261217000200_rename_sunday.sql
\ir ../../supabase/migrations/20261217000200_rename_sunday.sql
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
do $$
declare
  owner_id uuid := auth.uid();
  legacy jsonb := current_setting('routine_test.import_payload')::jsonb;
  saved public.daily_routines;
  data jsonb;
begin
  select * into strict saved from public.daily_routines
    where id = current_setting('routine_test.sunday_id')::uuid;
  if saved.routine_type <> 'sunday' or saved.routine_snapshot->>'name' <> 'Sunday'
      or not exists (select 1 from public.activity_logs where daily_routine_id = saved.id
        and activity_id = 'sleep' and is_completed and revision = 1)
      or exists (select 1 from public.routine_templates where routine_data ? 'sunday_revision') then
    raise exception 'Sunday migration changed identity, completion, or left legacy naming';
  end if;
  perform public.set_activity_completion(saved.routine_date, 'sleep', 1, false,
    gen_random_uuid(), 1, null, 'sunday', saved.routine_template_id, owner_id);
  perform set_config('routine_test.import_today', '2026-12-20', true);
  data := public.import_timetable_and_snapshot(date '2026-12-20', date '2026-12-20', legacy, owner_id);
  if data->'days'->'2026-12-20'->>'routine_type' is distinct from 'sunday' then
    raise exception 'Legacy JSON did not generate a canonical Sunday';
  end if;
  begin
    perform public.import_timetable_and_snapshot(date '2026-12-21', date '2026-12-21',
      legacy || jsonb_build_object('sunday', legacy->'sunday_revision'), owner_id);
    raise 'Conflicting aliases unexpectedly imported' using errcode = 'XX000';
  exception when raise_exception then
    if sqlerrm <> 'Use either sunday or the legacy Sunday key, not both.' then raise; end if;
  end;
end $$;
reset role;
\echo Canonical Sunday migration checks passed.
