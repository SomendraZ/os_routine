begin;

-- Archived versions still exist and count as versions for overlap protection.
-- A legacy conflict aborts this entire migration without modifying any records.
create extension if not exists btree_gist;
set local search_path = public, extensions, pg_catalog;
lock table public.routine_templates in access exclusive mode;

do $$
declare conflicts jsonb;
begin
  select jsonb_agg(jsonb_build_object(
    'user', a.user_id, 'first_id', a.id, 'first_start', a.start_date,
    'first_end', a.end_date, 'second_id', b.id, 'second_start', b.start_date,
    'second_end', b.end_date
  )) into conflicts
  from public.routine_templates a
  join public.routine_templates b on a.user_id = b.user_id and a.id < b.id
    and a.start_date <= b.end_date and b.start_date <= a.end_date;
  if conflicts is not null then
    raise exception using message = 'Resolve legacy timetable overlaps before applying this migration.',
      detail = conflicts::text;
  end if;
end $$;

alter table public.routine_templates add constraint routine_templates_owner_dates_excl
  exclude using gist (user_id with =, daterange(start_date, end_date, '[]') with &&);

create or replace function public.validate_timetable(p_data jsonb) returns void language plpgsql set search_path = ''
as $$
declare mode_key text; routine jsonb; activity jsonb; activity_id text;
  seen text[]; previous_activities jsonb[]; starts int[]; ends int[]; raw_start int; raw_end int;
  start_min int; end_min int; crosses boolean; i int;
begin
  if jsonb_typeof(p_data) is distinct from 'object' then
    raise exception 'Expected a combined timetable object.';
  end if;
  if (select count(*) from jsonb_object_keys(p_data)) <> 3 then
    raise exception 'Include exactly regular, day_off and sunday_revision.';
  end if;
  foreach mode_key in array array['regular','day_off','sunday_revision'] loop
    routine := p_data->mode_key;
    if jsonb_typeof(routine) is distinct from 'object'
      or jsonb_typeof(routine->'name') is distinct from 'string'
      or btrim(routine->>'name') = ''
      or jsonb_typeof(routine->'activities') is distinct from 'array' then
      raise exception 'Invalid routine definition for %.', mode_key;
    end if;
    if jsonb_array_length(routine->'activities') = 0 then raise exception 'Routine % needs activities.', mode_key; end if;
    seen := '{}'; previous_activities := '{}'; starts := '{}'; ends := '{}';
    for activity in select value from jsonb_array_elements(routine->'activities') loop
      activity_id := activity->>'id';
      if jsonb_typeof(activity->'id') is distinct from 'string' or activity_id !~ '^[a-z][a-z0-9_]{0,63}$'
        or activity_id = any(seen) then
        raise exception 'Invalid or duplicate activity ID in %.', mode_key;
      end if;
      if jsonb_typeof(activity->'name') is distinct from 'string'
        or length(btrim(activity->>'name')) not between 1 and 120
        or coalesce(activity->>'category','') not in ('sleep','study','revision','class','break','travel','personal','gaming','free_time') then
        raise exception 'Invalid activity name or category for %.', activity_id;
      end if;
      if coalesce(activity->>'start_time','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
        or coalesce(activity->>'end_time','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then
        raise exception 'Invalid HH:mm for %.', activity_id;
      end if;
      raw_start := extract(epoch from (activity->>'start_time')::time)::int / 60;
      raw_end := extract(epoch from (activity->>'end_time')::time)::int / 60;
      start_min := (raw_start + 1320) % 1440;
      end_min := (raw_end + 1320) % 1440;
      if end_min = 0 then end_min := 1440; end if;
      crosses := raw_start >= 120 and raw_end <= 120;
      if (activity ? 'crosses_midnight' and jsonb_typeof(activity->'crosses_midnight') <> 'boolean')
        or (activity->'crosses_midnight' is not distinct from 'true'::jsonb) <> crosses
        or raw_start = raw_end or end_min <= start_min then
        raise exception 'Invalid duration or midnight flag for %.', activity_id;
      end if;
      for i in 1..cardinality(starts) loop
        if start_min < ends[i] and end_min > starts[i] then
          raise exception '%: % (% ? %) overlaps % (% ? %).',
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
  end loop;
end $$;

-- Retain the old RPC signature for deployed clients. p_replace cannot bypass
-- the constraint or the explicit overlap check.
create or replace function public.import_timetable(p_start date, p_end date, p_data jsonb, p_replace boolean, p_owner uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare owner_id uuid := public.lock_routine_owner(p_owner); current_date_ist date := public.routine_today();
  new_id uuid; current_day public.daily_routines;
begin
  if p_start is null or p_end is null or p_end < p_start then raise exception 'Provide a valid inclusive date range.'; end if;
  perform public.validate_timetable(p_data);
  if exists (
    select 1 from public.routine_templates
    where user_id = owner_id and start_date <= p_end and end_date >= p_start
  ) then
    raise exception using errcode = '23P01',
      message = 'Timetable overlaps. Choose different dates or delete the existing timetable first.';
  end if;
  insert into public.routine_templates(user_id, start_date, end_date, routine_data)
  values (owner_id, p_start, p_end, p_data) returning id into new_id;
  if current_date_ist between p_start and p_end then
    update public.daily_routines set routine_template_id = new_id, routine_snapshot = p_data->routine_type,
      generation = generation + 1, updated_at = now()
      where user_id = owner_id and routine_date = current_date_ist and routine_snapshot is null and routine_type <> 'cheat_day'
      returning * into current_day;
    if found then perform public.initialize_routine_logs(current_day); end if;
  end if;
end $$;

create function public.timetable_conflicts(p_start date, p_end date, p_owner uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare owner_id uuid := public.lock_routine_owner(p_owner);
begin
  if p_start is null or p_end is null or p_end < p_start then
    raise exception 'Provide a valid inclusive date range.';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('start_date', start_date, 'end_date', end_date)
      order by start_date)
    from public.routine_templates
    where user_id = owner_id and start_date <= p_end and end_date >= p_start
  ), '[]'::jsonb);
end $$;

create function public.delete_timetable_version(p_template uuid, p_owner uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare owner_id uuid := public.lock_routine_owner(p_owner);
  target public.routine_templates;
  deleted_dates date[];
  activity_count bigint;
begin
  select * into target from public.routine_templates
    where id = p_template and user_id = owner_id for update;
  if not found then raise exception 'Timetable not found for this account.'; end if;

  -- Cheat Day snapshots have no template foreign key. Never guess if another
  -- legacy version could own one of those rows.
  if exists (
    select 1 from public.daily_routines d
    join public.routine_templates other
      on other.user_id = d.user_id and other.id <> target.id
      and d.routine_date between other.start_date and other.end_date
    where d.user_id = owner_id and d.routine_type = 'cheat_day'
      and d.routine_template_id is null
      and d.routine_date between target.start_date and target.end_date
  ) then
    raise exception 'A saved Cheat Day is shared by overlapping legacy timetables. Resolve the conflict before deleting.';
  end if;

  with affected as (
    select id, routine_date from public.daily_routines
    where user_id = owner_id and (
      routine_template_id = target.id or (
        routine_template_id is null and routine_type = 'cheat_day'
        and routine_date between target.start_date and target.end_date
      )
    )
    for update
  )
  select coalesce(array_agg(routine_date), '{}'::date[]) into deleted_dates
  from affected;

  select count(*) into activity_count from public.activity_logs l
  join public.daily_routines d on d.id = l.daily_routine_id and d.user_id = l.user_id
  where d.user_id = owner_id and d.routine_date = any(deleted_dates);

  delete from public.completion_operations
    where user_id = owner_id and routine_date = any(deleted_dates);
  -- The existing composite foreign key cascades to this owner's activity logs.
  delete from public.daily_routines
    where user_id = owner_id and routine_date = any(deleted_dates);
  delete from public.routine_templates where id = target.id and user_id = owner_id;
  return jsonb_build_object('id', target.id, 'dates', deleted_dates,
    'daily_routines', cardinality(deleted_dates), 'activity_logs', activity_count);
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
  if p_template is null or not exists (
    select 1 from public.routine_templates
    where id = p_template and user_id = owner_id
  ) then
    raise exception 'The timetable for this completion no longer exists.';
  end if;
  select * into current_day from public.daily_routines where user_id = owner_id and routine_date = p_date;
  if not found then
    if p_date < date '2026-12-10' and p_date < public.routine_today() then
      raise exception 'No routine was configured for this date.';
    end if;
    select * into template from public.routine_templates
      where user_id = owner_id and not archived and p_date between start_date and end_date;
    if not found then raise exception 'No routine was configured for this date.'; end if;
    mode_key := case when extract(isodow from p_date) = 7 then 'sunday_revision' else 'regular' end;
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

revoke all on function public.timetable_conflicts(date,date,uuid),
  public.delete_timetable_version(uuid,uuid) from public, anon, authenticated;
grant execute on function public.timetable_conflicts(date,date,uuid),
  public.delete_timetable_version(uuid,uuid) to authenticated;

commit;
