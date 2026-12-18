begin;

-- Normalize the old top-level key without modifying any activity records.
create or replace function public.normalize_sunday_timetable(p_data jsonb) returns jsonb
language plpgsql immutable set search_path = '' as $$
begin
  if p_data ? 'sunday_revision' then
    if p_data ? 'sunday' then
      raise exception 'Use either sunday or the legacy Sunday key, not both.';
    end if;
    p_data := (p_data - 'sunday_revision') ||
      jsonb_build_object('sunday', p_data->'sunday_revision');
  end if;
  if p_data->'sunday'->>'name' = 'Sunday Revision' then
    p_data := jsonb_set(p_data, '{sunday,name}', to_jsonb('Sunday'::text));
  end if;
  return p_data;
end $$;
revoke all on function public.normalize_sunday_timetable(jsonb) from public, anon, authenticated;

alter table public.daily_routines drop constraint if exists daily_routines_routine_type_check;
update public.routine_templates
  set routine_data = public.normalize_sunday_timetable(routine_data)
  where routine_data ? 'sunday_revision' or routine_data->'sunday'->>'name' = 'Sunday Revision';
update public.daily_routines
  set routine_type = 'sunday',
      routine_snapshot = case when routine_snapshot->>'name' = 'Sunday Revision'
        then jsonb_set(routine_snapshot, '{name}', to_jsonb('Sunday'::text))
        else routine_snapshot end
  where routine_type = 'sunday_revision'
     or (routine_type = 'sunday' and routine_snapshot->>'name' = 'Sunday Revision');
alter table public.daily_routines add constraint daily_routines_routine_type_check
  check (routine_type in ('regular', 'day_off', 'sunday', 'cheat_day'));
create or replace function public.validated_timetable_start(p_data jsonb) returns integer language plpgsql set search_path = ''
as $$
declare mode_key text; routine jsonb; activity jsonb; activity_id text;
  seen text[]; previous_activities jsonb[]; starts int[]; ends int[]; raw_start int; raw_end int;
  cutoff int; expected int; sleep_count int;
  mode_starts int[] := '{}'; start_labels text[] := '{}';
  start_min int; end_min int; crosses boolean; i int;
begin
  if jsonb_typeof(p_data) is distinct from 'object' then
    raise exception 'Expected a combined timetable object.';
  end if;
  if (select count(*) from jsonb_object_keys(p_data)) <> 3 then
    raise exception 'Include exactly regular, day_off and sunday.';
  end if;
  foreach mode_key in array array['regular','day_off','sunday'] loop
    routine := p_data->mode_key;
    if jsonb_typeof(routine) is distinct from 'object'
      or jsonb_typeof(routine->'name') is distinct from 'string'
      or btrim(routine->>'name') = ''
      or jsonb_typeof(routine->'activities') is distinct from 'array' then
      raise exception 'Invalid routine definition for %.', mode_key;
    end if;
    if jsonb_array_length(routine->'activities') = 0 then raise exception 'Routine % needs activities.', mode_key; end if;
    select count(*), min(value->>'start_time') into sleep_count, activity_id
      from jsonb_array_elements(routine->'activities')
      where value->>'category' = 'sleep';
    if sleep_count = 0 then
      raise exception 'A Sleep activity is required to automatically determine the routine day start time. Mode: %.', mode_key;
    end if;
    if sleep_count > 1 then
      raise exception 'Use the sleep category for the primary Sleep activity only in %. Change the category of any naps.', mode_key;
    end if;
    if coalesce(activity_id, '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then
      raise exception 'Invalid Sleep start time in %.', mode_key;
    end if;
    cutoff := extract(epoch from activity_id::time)::int / 60;
    mode_starts := array_append(mode_starts, cutoff);
    start_labels := array_append(start_labels, format('%s (%s)', mode_key, activity_id));
    seen := '{}'; previous_activities := '{}'; starts := '{}'; ends := '{}';
    for activity in select value from jsonb_array_elements(routine->'activities') loop
      activity_id := activity->>'id';
      if jsonb_typeof(activity->'id') is distinct from 'string' or activity_id !~ '^[a-z][a-z0-9_]{0,63}$'
        or activity_id = any(seen) then
        raise exception 'Invalid or duplicate activity ID in %.', mode_key;
      end if;
      if jsonb_typeof(activity->'name') is distinct from 'string'
        or (btrim(activity->>'name') = '' or length(activity->>'name') > 120)
        or coalesce(activity->>'category','') not in ('sleep','study','revision','class','break','travel','personal','gaming','free_time') then
        raise exception 'Invalid activity name or category for %.', activity_id;
      end if;
      if coalesce(activity->>'start_time','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
        or coalesce(activity->>'end_time','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then
        raise exception 'Invalid HH:mm for %.', activity_id;
      end if;
      raw_start := extract(epoch from (activity->>'start_time')::time)::int / 60;
      raw_end := extract(epoch from (activity->>'end_time')::time)::int / 60;
      start_min := (raw_start + 1440 - cutoff) % 1440;
      end_min := start_min + (raw_end + 1440 - raw_start) % 1440;
      crosses := raw_end < raw_start;
      if (activity ? 'crosses_midnight' and (
          jsonb_typeof(activity->'crosses_midnight') <> 'boolean'
          or (activity->'crosses_midnight' = 'true'::jsonb) <> crosses))
        or raw_start = raw_end or end_min > 1440 then
        raise exception 'Invalid duration or midnight flag for %.', activity_id;
      end if;
      for i in 1..cardinality(starts) loop
        if start_min < ends[i] and end_min > starts[i] then
          raise exception '%: % (% to %) overlaps % (% to %).',
            routine->>'name', previous_activities[i]->>'name',
            to_char(date '2000-01-01' + (previous_activities[i]->>'start_time')::time, 'HH12:MI AM'),
            to_char(date '2000-01-01' + (previous_activities[i]->>'end_time')::time, 'HH12:MI AM'),
            activity->>'name',
            to_char(date '2000-01-01' + (activity->>'start_time')::time, 'HH12:MI AM'),
            to_char(date '2000-01-01' + (activity->>'end_time')::time, 'HH12:MI AM');
        end if;
      end loop;
      previous_activities := array_append(previous_activities, activity);
      seen := array_append(seen, activity_id);
      starts := array_append(starts, start_min);
      ends := array_append(ends, end_min);
    end loop;
    expected := 0;
    for i in select idx from generate_subscripts(starts, 1) idx order by starts[idx] loop
      if starts[i] <> expected then
        raise exception 'Missing time before % in %. Cover the full 24 hours.',
          previous_activities[i]->>'name', mode_key;
      end if;
      expected := ends[i];
    end loop;
    if expected <> 1440 then
      raise exception 'Missing time at the end of %. Cover the full 24 hours.', mode_key;
    end if;
  end loop;
  if mode_starts[1] <> mode_starts[2] or mode_starts[1] <> mode_starts[3] then
    raise exception 'Sleep must start at the same time in every mode. Detected %.',
      array_to_string(start_labels, ', ');
  end if;
  return mode_starts[1];
end $$;

create or replace function public.initialize_today_routine(p_date date, p_owner uuid) returns public.daily_routines
language plpgsql security definer set search_path = ''
as $$
declare owner_id uuid := public.lock_routine_owner(p_owner); existing public.daily_routines;
  template public.routine_templates; mode_key text;
begin
  if p_date is distinct from public.routine_today() then raise exception 'Only the current IST routine day can be initialized.'; end if;
  select * into existing from public.daily_routines where user_id = owner_id and routine_date = p_date;
  if found then return existing; end if;
  select * into template from public.routine_templates where user_id = owner_id and not archived and p_date between start_date and end_date;
  if not found then return null; end if;
  mode_key := case when extract(isodow from p_date) = 7 then 'sunday' else 'regular' end;
  insert into public.daily_routines(user_id, routine_date, routine_type, routine_template_id, routine_snapshot)
  values (owner_id, p_date, mode_key, template.id, template.routine_data->mode_key)
  returning * into existing;
  perform public.initialize_routine_logs(existing);
  return existing;
end $$;

create or replace function public.change_today_routine_unlinked(p_date date, p_mode text, p_generation integer, p_owner uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare owner_id uuid := public.lock_routine_owner(p_owner);
  current_day public.daily_routines; template public.routine_templates; old_mode text;
begin
  if p_date is distinct from public.routine_today() then raise exception 'Only today’s routine can be changed.'; end if;
  old_mode := case when extract(isodow from p_date) = 7 then 'sunday' else 'regular' end;
  if p_mode is null or (p_mode not in (old_mode, 'cheat_day') and not (old_mode = 'regular' and p_mode = 'day_off')) then
    raise exception 'That routine type is unavailable on this date.';
  end if;
  select * into current_day from public.daily_routines where user_id = owner_id and routine_date = p_date;
  if coalesce(current_day.generation, 0) is distinct from p_generation then raise exception 'Routine changed on another device. Review the new routine and try again.'; end if;
  if coalesce(current_day.routine_type, old_mode) = p_mode then return; end if;
  if p_mode <> 'cheat_day' then
    select * into template from public.routine_templates
      where user_id = owner_id and not archived and p_date between start_date and end_date;
  end if;
  insert into public.daily_routines(user_id, routine_date, routine_type, routine_template_id, routine_snapshot)
  values (owner_id, p_date, p_mode, template.id, template.routine_data->p_mode)
  on conflict (user_id, routine_date) do update
    set routine_type = excluded.routine_type, routine_template_id = excluded.routine_template_id,
      routine_snapshot = excluded.routine_snapshot, generation = public.daily_routines.generation + 1,
      updated_at = now()
  returning * into current_day;
  delete from public.activity_logs where daily_routine_id = current_day.id;
  perform public.initialize_routine_logs(current_day);
end $$;

create or replace function public.set_activity_completion(p_date date, p_activity text, p_generation integer,
  p_completed boolean, p_operation uuid, p_revision integer, p_previous uuid,
  p_mode text, p_template uuid, p_owner uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare owner_id uuid := public.lock_routine_owner(p_owner); current_day public.daily_routines;
  template public.routine_templates; mode_key text;
begin
  if exists(select 1 from public.completion_operations where user_id = owner_id and operation_id = p_operation) then return; end if;
  if p_date is null or p_date > public.routine_today() then
    raise exception 'Future routine activities cannot be completed.';
  end if;
  if p_previous is not null and not exists (
    select 1 from public.completion_operations where user_id = owner_id and operation_id = p_previous
  ) then raise exception 'A queued completion was rejected because an earlier change could not be applied.'; end if;
  if p_completed is null or p_operation is null then raise exception 'Invalid completion request.'; end if;
  select * into current_day from public.daily_routines where user_id = owner_id and routine_date = p_date;
  if not found then
    select * into template from public.routine_templates
      where user_id = owner_id and not archived and p_date between start_date and end_date;
    if not found then raise exception 'No routine was configured for this date.'; end if;
    mode_key := case when extract(isodow from p_date) = 7 then 'sunday' else 'regular' end;
    if p_template is distinct from template.id or p_mode is distinct from mode_key or p_generation is distinct from 1 then
      raise exception 'The routine changed before this completion could sync.';
    end if;
    insert into public.daily_routines(user_id, routine_date, routine_type, routine_template_id, routine_snapshot)
      values (owner_id, p_date, mode_key, template.id, template.routine_data->mode_key)
      returning * into current_day;
    perform public.initialize_routine_logs(current_day);
  end if;
  if current_day.generation is distinct from p_generation
    or current_day.routine_type is distinct from p_mode
    or current_day.routine_template_id is distinct from p_template then
    raise exception 'A queued completion was rejected because the routine was reset.';
  end if;
  if current_day.routine_type = 'cheat_day' or not exists (
    select 1 from jsonb_array_elements(current_day.routine_snapshot->'activities') as activity
      where activity->>'id' = p_activity
  ) then
    raise exception 'This activity is not in the saved routine.';
  end if;
  update public.activity_logs set is_completed = p_completed,
    completed_at = case when p_completed then now() else null end, revision = revision + 1, updated_at = now()
    where user_id = owner_id and daily_routine_id = current_day.id and activity_id = p_activity
      and routine_generation = p_generation and revision = p_revision;
  if not found then raise exception 'A queued completion was rejected because the activity changed on another device.'; end if;
  insert into public.completion_operations values (owner_id, p_operation, p_date);
end $$;

create or replace function public.import_timetable_definition(p_start date, p_end date, p_data jsonb, p_replace boolean, p_owner uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare owner_id uuid := public.lock_routine_owner(p_owner); current_date_ist date; start_minutes integer;
  new_id uuid; current_day public.daily_routines;
begin
  if p_start is null or p_end is null or p_end < p_start then raise exception 'Provide a valid inclusive date range.'; end if;
  p_data := public.normalize_sunday_timetable(p_data);
  start_minutes := public.validated_timetable_start(p_data);
  if exists (
    select 1 from public.routine_templates
    where user_id = owner_id and start_date <= p_end and end_date >= p_start
  ) then
    raise exception using errcode = '23P01',
      message = 'Timetable overlaps. Choose different dates or delete the existing timetable first.';
  end if;
  insert into public.routine_templates(user_id, start_date, end_date, routine_data, day_start_minutes)
  values (owner_id, p_start, p_end, p_data, start_minutes) returning id into new_id;
  current_date_ist := public.routine_today();
  if current_date_ist between p_start and p_end then
    update public.daily_routines set routine_template_id = new_id, routine_snapshot = p_data->routine_type,
      generation = generation + 1, updated_at = now()
      where user_id = owner_id and routine_date = current_date_ist and routine_snapshot is null and routine_type <> 'cheat_day'
      returning * into current_day;
    if found then perform public.initialize_routine_logs(current_day); end if;
  end if;
end $$;

create or replace function public.materialize_routine_days(p_owner uuid, p_through date)
returns void language plpgsql security definer set search_path = '' as $$
declare
  template public.routine_templates;
  first_day date;
  last_day date;
  saved public.daily_routines;
begin
  for template in
    select * from public.routine_templates
    where user_id = p_owner and not archived and start_date <= p_through
      and (materialized_through is null
        or materialized_through < least(end_date, p_through))
  loop
    first_day := greatest(template.start_date,
      coalesce(template.materialized_through + 1, template.start_date));
    last_day := least(template.end_date, p_through);

    for saved in
      insert into public.daily_routines as d
        (user_id, routine_date, routine_type, routine_template_id, routine_snapshot)
      select p_owner, dates.routine_date, modes.mode, template.id,
        template.routine_data->modes.mode
      from pg_catalog.generate_series(0, last_day - first_day) as n(offset_days)
      cross join lateral (select first_day + n.offset_days as routine_date) dates
      left join public.daily_routines existing
        on existing.user_id = p_owner and existing.routine_date = dates.routine_date
      cross join lateral (
        select coalesce(existing.routine_type,
          case when extract(isodow from dates.routine_date) = 7
            then 'sunday' else 'regular' end) as mode
      ) modes
      where modes.mode <> 'cheat_day' and existing.routine_snapshot is null
      on conflict (user_id, routine_date) do update
        set routine_template_id = excluded.routine_template_id,
            routine_snapshot = excluded.routine_snapshot,
            generation = d.generation + 1,
            updated_at = now()
        where d.routine_snapshot is null and d.routine_type <> 'cheat_day'
      returning d.*
    loop
      perform public.initialize_routine_logs(saved);
    end loop;

    update public.routine_templates set materialized_through = last_day
      where id = template.id and user_id = p_owner;
  end loop;
end $$;

commit;
