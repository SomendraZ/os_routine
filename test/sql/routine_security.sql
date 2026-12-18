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
select length(set_config('routine_test.template', ((pg_read_file(:'sample_path')::jsonb - 'sunday') ||
  jsonb_build_object('sunday_revision', pg_read_file(:'sample_path')::jsonb->'sunday'))::text, false)) as template_bytes;
create or replace function public.routine_today() returns date language sql volatile set search_path = ''
as $$ select date '2026-12-12' $$;
select set_config('routine_test.today', public.routine_today()::text, false);

set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);

do $$
declare
  today date := current_setting('routine_test.today')::date;
  sample jsonb := current_setting('routine_test.template')::jsonb;
  owner_id uuid := auth.uid();
  op uuid := '10000000-0000-0000-0000-000000000001';
  initial public.daily_routines;
  revised public.daily_routines;
  preferred text;
  template_id uuid;
begin
  perform public.import_timetable(today, today, sample, false, owner_id);
  select id into template_id from public.routine_templates where start_date = today;
  preferred := case when extract(isodow from today) = 7 then 'sunday_revision' else 'regular' end;
  perform public.set_activity_completion(today, 'sleep', 1, true, op, 0, null, preferred, template_id, owner_id);
  initial := public.initialize_today_routine(today, owner_id);
  if initial.generation is distinct from 1 then raise exception 'Initialization failed'; end if;
  if (select count(*) from public.activity_logs) < 8 then raise exception 'Missing initialized activity logs'; end if;

  perform public.set_activity_completion(today, 'sleep', 1, true, op, 0, null, initial.routine_type, initial.routine_template_id, owner_id);
  if (select revision from public.activity_logs where activity_id = 'sleep') <> 1 then
    raise exception 'Idempotency failed';
  end if;

  begin
    perform public.set_activity_completion(today, 'sleep', 1, false, gen_random_uuid(), 0, null, initial.routine_type, initial.routine_template_id, owner_id);
    raise 'Stale revision was accepted' using errcode = 'XX000';
  exception when raise_exception then null;
  end;
  begin
    perform public.import_timetable(today, today, sample, true, owner_id);
    raise 'Pinned version was overwritten' using errcode = 'XX000';
  exception when raise_exception then null;
  end;
  begin
    perform public.change_today_routine(today, 'cheat_day', 0, owner_id);
    raise 'Stale routine reset was accepted' using errcode = 'XX000';
  exception when raise_exception then null;
  end;
  if not (select is_completed from public.activity_logs where activity_id = 'sleep') then
    raise exception 'A failed reset lost progress';
  end if;

  perform public.change_today_routine(today, 'cheat_day', 1, owner_id);
  select * into revised from public.daily_routines;
  if revised.generation <> 2 or revised.routine_snapshot is not null
     or exists(select 1 from public.activity_logs) then raise exception 'Reset failed'; end if;
  begin
    perform public.set_activity_completion(today, 'sleep', 1, true, gen_random_uuid(), 1, null, initial.routine_type, initial.routine_template_id, owner_id);
    raise 'Old generation was restored' using errcode = 'XX000';
  exception when raise_exception then null;
  end;
  preferred := case when extract(isodow from today) = 7 then 'sunday_revision' else 'regular' end;
  perform public.change_today_routine(today, preferred, 2, owner_id);
  if not exists(select 1 from public.activity_logs where routine_generation = 3) then
    raise exception 'New activity records were not initialized';
  end if;

  perform public.import_timetable(today + 3, today + 5, sample, false, owner_id);
  begin
    perform public.import_timetable(today + 4, today + 7, sample, true, owner_id);
    raise 'Unsafe partial overlap accepted' using errcode = 'XX000';
  exception when raise_exception then null;
  end;
  perform public.import_timetable(today + 2, today + 7, sample, true, owner_id);
  if (select count(*) from public.routine_templates where archived) <> 1 then
    raise exception 'Future replacement did not archive the previous version';
  end if;
  begin
    perform public.import_timetable(today + 8, today + 8, sample - 'regular', false, owner_id);
    raise 'Invalid timetable accepted' using errcode = 'XX000';
  exception when raise_exception then null;
  end;

  perform public.save_routine_settings('{"theme":"light","activity_reminders":{"sleep":false}}',owner_id);
  perform public.save_routine_settings('{"activity_reminders":{"gaming":false}}',owner_id);
  if not exists(select 1 from public.user_settings
    where theme = 'light' and activity_reminders = '{"sleep":false,"gaming":false}') then
    raise exception 'Settings patch lost a concurrent field';
  end if;
  if (select count(*) from jsonb_array_elements(public.routine_snapshot(today,owner_id)->'templates') as t
    where t->'archived' = 'false'::jsonb) <> 2 then
    raise exception 'Effective templates missing from snapshot';
  end if;
end $$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
do $$
begin
  if exists(select 1 from public.routine_templates) or exists(select 1 from public.daily_routines)
    or exists(select 1 from public.activity_logs) or exists(select 1 from public.user_settings)
    or (select count(*) from public.profiles) <> 1 then raise exception 'RLS exposed another account'; end if;
  begin
    perform public.routine_snapshot(current_setting('routine_test.today')::date, '00000000-0000-0000-0000-000000000001');
    raise 'Cross-account RPC succeeded' using errcode = 'XX000';
  exception when raise_exception then null;
  end;
  begin
    delete from public.daily_routines;
    raise 'Direct log deletion was permitted' using errcode = 'XX000';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;
\echo RoutineOS PostgreSQL checks passed.


-- Upgrade a populated database and move the test clock forward two routine days.
\ir ../../supabase/migrations/20261209000100_historical_completion.sql
create or replace function public.routine_today() returns date language sql volatile set search_path = ''
as $$ select current_setting('routine_test.today')::date + 2 $$;
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);

do $$
declare
  anchor date := current_setting('routine_test.today')::date;
  owner_id uuid := auth.uid();
  prior public.daily_routines;
  pinned public.daily_routines;
  template_id uuid;
  mode_key text;
  operation uuid := gen_random_uuid();
begin
  select * into prior from public.daily_routines where routine_date = anchor;
  perform public.set_activity_completion(anchor, 'sleep', prior.generation, true, operation, 0, null, prior.routine_type, prior.routine_template_id, owner_id);
  if not exists(select 1 from public.activity_logs where activity_id = 'sleep' and completed_at is not null and is_completed) then
    raise exception 'Historical completion did not set completed_at';
  end if;
  perform public.set_activity_completion(anchor, 'sleep', prior.generation, false, gen_random_uuid(), 1, operation, prior.routine_type, prior.routine_template_id, owner_id);
  if not exists(select 1 from public.activity_logs where activity_id = 'sleep' and completed_at is null and not is_completed and revision = 2) then
    raise exception 'Historical uncompletion did not clear completed_at';
  end if;
  select * into pinned from public.daily_routines where routine_date = anchor;
  if pinned is distinct from prior then raise exception 'Historical snapshot or mode changed'; end if;
  begin
    perform public.change_today_routine(anchor, 'cheat_day', prior.generation, owner_id);
    raise 'Historical reset was allowed' using errcode = 'XX000';
  exception when raise_exception then null;
  end;
  begin
    perform public.set_activity_completion(anchor + 3, 'sleep', 1, true, gen_random_uuid(), 0, null, 'regular', prior.routine_template_id, owner_id);
    raise 'Future completion was allowed' using errcode = 'XX000';
  exception when raise_exception then null;
  end;
  begin
    perform public.set_activity_completion(anchor, 'invented', prior.generation, true, gen_random_uuid(), 0, null, prior.routine_type, prior.routine_template_id, owner_id);
    raise 'Invented activity was allowed' using errcode = 'XX000';
  exception when raise_exception then null;
  end;
  begin
    perform public.set_activity_completion(anchor, 'sleep', prior.generation - 1, true, gen_random_uuid(), 2, null, prior.routine_type, prior.routine_template_id, owner_id);
    raise 'Stale historical generation was allowed' using errcode = 'XX000';
  exception when raise_exception then null;
  end;

  perform public.import_timetable(anchor + 1, anchor + 1, current_setting('routine_test.template')::jsonb, false, owner_id);
  select id into template_id from public.routine_templates where start_date = anchor + 1;
  mode_key := case when extract(isodow from anchor + 1) = 7 then 'sunday_revision' else 'regular' end;
  perform public.set_activity_completion(anchor + 1, 'sleep', 1, true, gen_random_uuid(), 0, null, mode_key, template_id, owner_id);
  if not exists(select 1 from public.daily_routines where routine_date = anchor + 1
    and routine_type = mode_key and routine_template_id = template_id and routine_snapshot is not null) then
    raise exception 'First historical edit failed to pin its timetable';
  end if;
end $$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
do $$
begin
  begin
    perform public.set_activity_completion(current_setting('routine_test.today')::date, 'sleep', 1, true, gen_random_uuid(), 0, null, 'regular', null, auth.uid());
    raise 'Another account could edit history' using errcode = 'XX000';
  exception when raise_exception then null;
  end;
end $$;
reset role;
\echo Historical completion migration checks passed.

-- The previous fixture deliberately created an archived overlapping version.
-- Resolve it explicitly in this disposable database before applying the constraint.
delete from public.routine_templates where archived
  and user_id = '00000000-0000-0000-0000-000000000001';
\ir ../../supabase/migrations/20261209000200_timetable_lifecycle.sql

create function public.test_block_timetable_delete() returns trigger language plpgsql as $$
begin
  if current_setting('routine_test.block_delete', true) = 'yes' then
    raise exception 'Fixture forced a failure';
  end if;
  return old;
end $$;
create trigger test_block_timetable_delete before delete on public.routine_templates
  for each row execute function public.test_block_timetable_delete();

set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);

do $$
declare
  anchor date := current_setting('routine_test.today')::date;
  sample jsonb := current_setting('routine_test.template')::jsonb;
  owner_id uuid := auth.uid();
  target uuid;
  replacement uuid;
  active uuid;
  upcoming uuid;
  prior public.daily_routines;
  result jsonb;
  conflict record;
begin
  select * into prior from public.daily_routines where routine_date = anchor;
  target := prior.routine_template_id;
  select id into active from public.routine_templates where start_date = anchor + 2;
  if active is null then raise exception 'Missing active fixture'; end if;
  perform public.initialize_today_routine(anchor + 2, owner_id);
  perform public.change_today_routine(anchor + 2, 'cheat_day', 1, owner_id);
  for conflict in select * from (values
    (anchor + 2, anchor + 7),
    (anchor + 7, anchor + 8),
    (anchor + 4, anchor + 5),
    (anchor + 1, anchor + 2)
  ) as dates(first_day, last_day) loop
    begin
      perform public.import_timetable(conflict.first_day, conflict.last_day, sample, true, owner_id);
      raise 'Overlapping dates were accepted' using errcode = 'XX000';
    exception when exclusion_violation then null;
    end;
  end loop;
  if jsonb_array_length(public.timetable_conflicts(anchor + 7, anchor + 8, owner_id)) <> 1 then
    raise exception 'Overlap probe missed the inclusive boundary';
  end if;
  perform public.import_timetable(anchor + 8, anchor + 8, sample, false, owner_id);
  select id into upcoming from public.routine_templates where start_date = anchor + 8;

  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
  perform public.import_timetable(anchor, anchor, sample, false, auth.uid());
  begin
    perform public.delete_timetable_version(target, auth.uid());
    raise 'Deleted another account''s timetable' using errcode = 'XX000';
  exception when raise_exception then null;
  end;
  perform set_config('request.jwt.claim.sub', owner_id::text, true);

  perform set_config('routine_test.block_delete', 'yes', true);
  begin
    perform public.delete_timetable_version(target, owner_id);
    raise 'Expected fixture failure' using errcode = 'XX000';
  exception when raise_exception then
    if sqlerrm <> 'Fixture forced a failure' then raise; end if;
  end;
  if not exists(select 1 from public.daily_routines where id = prior.id)
    or not exists(select 1 from public.activity_logs where daily_routine_id = prior.id) then
    raise exception 'Failed deletion did not roll back';
  end if;
  perform set_config('routine_test.block_delete', 'no', true);

  result := public.delete_timetable_version(target, owner_id);
  if (result->>'daily_routines')::int <> 1 or (result->>'activity_logs')::int = 0
    or exists(select 1 from public.routine_templates where id = target)
    or exists(select 1 from public.daily_routines where id = prior.id)
    or exists(select 1 from public.activity_logs where daily_routine_id = prior.id)
    or not exists(select 1 from public.daily_routines where routine_date = anchor + 1) then
    raise exception 'Deletion selected the wrong records';
  end if;
  perform public.import_timetable(anchor, anchor, sample, false, owner_id);
  select id into replacement from public.routine_templates where start_date = anchor;
  if replacement = target then raise exception 'Replacement reused identity'; end if;
  begin
    perform public.set_activity_completion(anchor, 'sleep', 1, true,
      gen_random_uuid(), 0, null, 'regular', target, owner_id);
    raise 'Stale completion was accepted' using errcode = 'XX000';
  exception when raise_exception then null;
  end;
  if exists(select 1 from public.daily_routines where routine_date = anchor) then
    raise exception 'Stale completion recreated a daily routine';
  end if;
  result := public.delete_timetable_version(active, owner_id);
  if (result->>'daily_routines')::int <> 1
    or exists(select 1 from public.daily_routines where routine_date = anchor + 2)
    then raise exception 'Covered Cheat Day was not removed'; end if;
  result := public.delete_timetable_version(upcoming, owner_id);
  if (result->>'daily_routines')::int <> 0 then
    raise exception 'Upcoming deletion touched unrelated records';
  end if;
  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
  if not exists(select 1 from public.routine_templates where start_date = anchor) then
    raise exception 'Another account lost its timetable';
  end if;
end $$;
reset role;
drop trigger test_block_timetable_delete on public.routine_templates;
drop function public.test_block_timetable_delete();
\echo Timetable lifecycle migration checks passed.

-- An older covering timetable can pin its first historical snapshot.
\ir ../../supabase/migrations/20261209000300_remove_preparation_date.sql
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);

do $$
declare
  first_date date := date '2026-12-01';
  last_date date := date '2026-12-09';
  owner_id uuid := auth.uid();
  contents jsonb := current_setting('routine_test.template')::jsonb;
  template_id uuid;
  operation uuid := gen_random_uuid();
  pinned public.daily_routines;
begin
  perform public.import_timetable(first_date, last_date, contents, false, owner_id);
  select id into template_id from public.routine_templates where start_date = first_date;
  perform public.set_activity_completion(first_date, 'sleep', 1, true,
    operation, 0, null, 'regular', template_id, owner_id);
  select * into pinned from public.daily_routines where routine_date = first_date;
  if pinned.routine_template_id is distinct from template_id
    or pinned.routine_snapshot is distinct from contents->'regular' then
    raise exception 'First historical completion did not pin the covering timetable';
  end if;

  perform public.set_activity_completion(first_date, 'sleep', 1, false,
    gen_random_uuid(), 1, operation, 'regular', template_id, owner_id);
  if not exists(select 1 from public.activity_logs where daily_routine_id = pinned.id
    and activity_id = 'sleep' and not is_completed and revision = 2)
    or (select d from public.daily_routines d where id = pinned.id) is distinct from pinned then
    raise exception 'Historical uncompletion changed the snapshot or left progress unchanged';
  end if;

  perform public.set_activity_completion(last_date, 'sleep', 1, true,
    gen_random_uuid(), 0, null, 'regular', template_id, owner_id);
  if not exists(select 1 from public.daily_routines where routine_date = last_date
    and routine_template_id = template_id) then raise exception 'End date was excluded'; end if;

  begin
    perform public.set_activity_completion(first_date - 1, 'sleep', 1, true,
      gen_random_uuid(), 0, null, 'regular', template_id, owner_id);
    raise 'Uncovered date was accepted' using errcode = 'XX000';
  exception when raise_exception then null;
  end;
  begin
    perform public.set_activity_completion(first_date, 'sleep', 2, true,
      gen_random_uuid(), 2, null, 'regular', template_id, owner_id);
    raise 'Wrong generation was accepted' using errcode = 'XX000';
  exception when raise_exception then null;
  end;
  begin
    perform public.set_activity_completion(first_date, 'invented', 1, true,
      gen_random_uuid(), 2, null, 'regular', template_id, owner_id);
    raise 'Unknown activity was accepted' using errcode = 'XX000';
  exception when raise_exception then null;
  end;
end $$;
reset role;
\echo Timetable coverage migration checks passed.
