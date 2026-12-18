begin;

create function public.routine_day_start_minutes() returns integer
language sql immutable set search_path = ''
as $$ select 240 $$;

create or replace function public.routine_today() returns date
language sql volatile set search_path = ''
as $$
  select ((clock_timestamp() at time zone 'Asia/Kolkata')
    - make_interval(mins => public.routine_day_start_minutes()))::date
$$;

revoke all on function public.routine_day_start_minutes() from public, anon, authenticated;

create or replace function public.validate_timetable(p_data jsonb) returns void language plpgsql set search_path = ''
as $$
declare mode_key text; routine jsonb; activity jsonb; activity_id text;
  seen text[]; previous_activities jsonb[]; starts int[]; ends int[]; raw_start int; raw_end int;
  cutoff constant int := public.routine_day_start_minutes();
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
      start_min := (raw_start + 1440 - cutoff) % 1440;
      end_min := start_min + (raw_end + 1440 - raw_start) % 1440;
      crosses := raw_end < raw_start;
      if (activity ? 'crosses_midnight' and jsonb_typeof(activity->'crosses_midnight') <> 'boolean')
        or (activity->'crosses_midnight' is not distinct from 'true'::jsonb) <> crosses
        or raw_start = raw_end or end_min > 1440 then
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

commit;
