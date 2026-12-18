begin;

-- NULL preserves the original active-date behavior of pre-existing versions.
alter table public.routine_templates add column day_start_minutes integer
  check (day_start_minutes between 0 and 1439);

create function public.routine_date_at(p_owner uuid, p_now timestamptz) returns date
language sql stable set search_path = ''
as $$
  with local_clock as (select p_now at time zone 'Asia/Kolkata' as wall_time)
  select (wall_time - make_interval(mins => coalesce((
    select t.day_start_minutes
    from public.routine_templates t
    where t.user_id = p_owner and not t.archived
      and t.start_date <= wall_time::date and t.end_date >= wall_time::date - 1
    order by (wall_time::date between t.start_date and t.end_date) desc,
      t.start_date desc
    limit 1
  ), public.routine_day_start_minutes())))::date
  from local_clock
$$;

create or replace function public.routine_today() returns date
language sql volatile set search_path = ''
as $$
  select public.routine_date_at(auth.uid(), clock_timestamp())
$$;

create function public.validated_timetable_start(p_data jsonb) returns integer language plpgsql set search_path = ''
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

create or replace function public.validate_timetable(p_data jsonb) returns void
language plpgsql set search_path = ''
as $$
begin
  perform public.validated_timetable_start(p_data);
end $$;

revoke all on function public.validated_timetable_start(jsonb),
  public.routine_date_at(uuid, timestamptz) from public, anon, authenticated;

create or replace function public.import_timetable(p_start date, p_end date, p_data jsonb, p_replace boolean, p_owner uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare owner_id uuid := public.lock_routine_owner(p_owner); current_date_ist date; start_minutes integer;
  new_id uuid; current_day public.daily_routines;
begin
  if p_start is null or p_end is null or p_end < p_start then raise exception 'Provide a valid inclusive date range.'; end if;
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

commit;
