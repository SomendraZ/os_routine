begin;

create table public.profiles (
  id uuid primary key references auth.users on delete cascade,
  full_name text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table public.routine_templates (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users on delete cascade,
  start_date date not null,
  end_date date not null check (end_date >= start_date),
  routine_data jsonb not null,
  version bigint generated always as identity,
  archived boolean not null default false,
  created_at timestamptz not null default now(),
  unique (id, user_id)
);
create index routine_template_dates on public.routine_templates(user_id, start_date, end_date)
where not archived;
create table public.daily_routines (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users on delete cascade,
  routine_date date not null,
  routine_type text not null check (routine_type in ('regular','day_off','sunday_revision','cheat_day')),
  routine_template_id uuid,
  routine_snapshot jsonb,
  generation integer not null default 1 check (generation > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (user_id, routine_date),
  unique (id, user_id),
  foreign key (routine_template_id, user_id) references public.routine_templates(id, user_id),
  check ((routine_snapshot is null) = (routine_template_id is null))
);
create table public.activity_logs (
  user_id uuid not null,
  daily_routine_id uuid not null,
  activity_id text not null,
  routine_generation integer not null,
  is_completed boolean not null default false,
  completed_at timestamptz,
  revision integer not null default 0,
  updated_at timestamptz not null default now(),
  primary key (daily_routine_id, activity_id, routine_generation),
  foreign key (daily_routine_id, user_id) references public.daily_routines(id, user_id) on delete cascade,
  check (is_completed = (completed_at is not null))
);
create table public.user_settings (
  user_id uuid primary key references auth.users on delete cascade,
  theme text not null default 'dark' check (theme in ('dark','light')),
  notifications_enabled boolean not null default true,
  sound_enabled boolean not null default true,
  vibration_enabled boolean not null default true,
  activity_reminders jsonb not null default '{}',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table public.completion_operations (
  user_id uuid not null references auth.users on delete cascade,
  operation_id uuid not null,
  routine_date date not null,
  primary key (user_id, operation_id)
);

alter table public.profiles enable row level security;
alter table public.routine_templates enable row level security;
alter table public.daily_routines enable row level security;
alter table public.activity_logs enable row level security;
alter table public.user_settings enable row level security;
alter table public.completion_operations enable row level security;
create policy own_profile on public.profiles for select to authenticated using (id = (select auth.uid()));
create policy own_template on public.routine_templates for select to authenticated using (user_id = (select auth.uid()));
create policy own_day on public.daily_routines for select to authenticated using (user_id = (select auth.uid()));
create policy own_log on public.activity_logs for select to authenticated using (user_id = (select auth.uid()));
create policy own_settings on public.user_settings for select to authenticated using (user_id = (select auth.uid()));
revoke all on public.profiles, public.routine_templates, public.daily_routines, public.activity_logs,
  public.user_settings, public.completion_operations from public, anon, authenticated;
grant select on public.profiles, public.routine_templates, public.daily_routines,
  public.activity_logs, public.user_settings to authenticated;

create function public.routine_today() returns date language sql volatile set search_path = ''
as $$ select ((clock_timestamp() at time zone 'Asia/Kolkata') - interval '2 hours')::date $$;

-- Serialize mutations and snapshot initialization per account.
create function public.lock_routine_owner(p_owner uuid) returns uuid language plpgsql set search_path = ''
as $$
declare owner_id uuid := auth.uid();
begin
  if owner_id is null then raise exception 'Sign in to continue.'; end if;
  if p_owner is distinct from owner_id then raise exception 'The active account changed.'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(owner_id::text, 0));
  return owner_id;
end $$;

create function public.validate_timetable(p_data jsonb) returns void language plpgsql set search_path = ''
as $$
declare mode_key text; routine jsonb; activity jsonb; activity_id text;
  seen text[]; starts int[]; ends int[]; raw_start int; raw_end int;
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
    seen := '{}'; starts := '{}'; ends := '{}';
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
        or end_min <= start_min then
        raise exception 'Invalid duration or midnight flag for %.', activity_id;
      end if;
      for i in 1..cardinality(starts) loop
        if start_min < ends[i] and end_min > starts[i] then raise exception 'Overlapping activity %.', activity_id; end if;
      end loop;
      seen := array_append(seen, activity_id);
      starts := array_append(starts, start_min);
      ends := array_append(ends, end_min);
    end loop;
  end loop;
end $$;

create function public.initialize_routine_logs(p_day public.daily_routines) returns void
language sql set search_path = ''
as $$
  insert into public.activity_logs (user_id, daily_routine_id, activity_id, routine_generation)
  select p_day.user_id, p_day.id, item->>'id', p_day.generation
  from jsonb_array_elements(p_day.routine_snapshot->'activities') item
  on conflict do nothing
$$;

create function public.initialize_today_routine(p_date date, p_owner uuid) returns public.daily_routines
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
  mode_key := case when extract(isodow from p_date) = 7 then 'sunday_revision' else 'regular' end;
  insert into public.daily_routines(user_id, routine_date, routine_type, routine_template_id, routine_snapshot)
  values (owner_id, p_date, mode_key, template.id, template.routine_data->mode_key)
  returning * into existing;
  perform public.initialize_routine_logs(existing);
  return existing;
end $$;

create function public.change_today_routine(p_date date, p_mode text, p_generation integer, p_owner uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare owner_id uuid := public.lock_routine_owner(p_owner);
  current_day public.daily_routines; template public.routine_templates; old_mode text;
begin
  if p_date is distinct from public.routine_today() then raise exception 'Only today’s routine can be changed.'; end if;
  old_mode := case when extract(isodow from p_date) = 7 then 'sunday_revision' else 'regular' end;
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

create function public.set_activity_completion(p_date date, p_activity text, p_generation integer,
  p_completed boolean, p_operation uuid, p_revision integer, p_previous uuid,
  p_mode text, p_template uuid, p_owner uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare owner_id uuid := public.lock_routine_owner(p_owner); current_day public.daily_routines;
begin
  if exists(select 1 from public.completion_operations where user_id = owner_id and operation_id = p_operation) then return; end if;
  if p_date is distinct from public.routine_today() then raise exception 'A queued completion was rejected because its routine day already ended.'; end if;
  if p_previous is not null and not exists (
    select 1 from public.completion_operations where user_id = owner_id and operation_id = p_previous
  ) then raise exception 'A queued completion was rejected because an earlier change could not be applied.'; end if;
  if p_completed is null or p_operation is null then raise exception 'Invalid completion request.'; end if;
  select * into current_day from public.daily_routines where user_id = owner_id and routine_date = p_date;
  if not found then current_day := public.initialize_today_routine(p_date, p_owner); end if;
  if current_day.generation is distinct from p_generation
    or current_day.routine_type is distinct from p_mode
    or current_day.routine_template_id is distinct from p_template then
    raise exception 'A queued completion was rejected because the routine was reset.';
  end if;
  update public.activity_logs set is_completed = p_completed,
    completed_at = case when p_completed then now() else null end, revision = revision + 1, updated_at = now()
    where user_id = owner_id and daily_routine_id = current_day.id and activity_id = p_activity
      and routine_generation = p_generation and revision = p_revision;
  if not found then raise exception 'A queued completion was rejected because the activity changed on another device.'; end if;
  insert into public.completion_operations values (owner_id, p_operation, p_date);
end $$;

create function public.import_timetable(p_start date, p_end date, p_data jsonb, p_replace boolean, p_owner uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare owner_id uuid := public.lock_routine_owner(p_owner); current_date_ist date := public.routine_today();
  new_id uuid; current_day public.daily_routines;
begin
  if p_start is null or p_end is null or p_end < p_start then raise exception 'Provide a valid inclusive date range.'; end if;
  perform public.validate_timetable(p_data);
  if exists(select 1 from public.routine_templates t where t.user_id = owner_id and not t.archived
    and t.start_date <= p_end and t.end_date >= p_start
    and (p_replace is not true or t.start_date <= current_date_ist or t.start_date < p_start or t.end_date > p_end
      or exists(select 1 from public.daily_routines d where d.routine_template_id = t.id))) then
    raise exception 'Only wholly covered future versions without pinned days can be replaced. Choose a different date range.';
  end if;
  update public.routine_templates set archived = true where user_id = owner_id and not archived
    and start_date <= p_end and end_date >= p_start;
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

create function public.save_routine_settings(p_settings jsonb, p_owner uuid) returns void
language plpgsql security definer set search_path = ''
as $$
declare owner_id uuid := public.lock_routine_owner(p_owner);
begin
  if p_settings ? 'activity_reminders' then
    if jsonb_typeof(p_settings->'activity_reminders') <> 'object' then raise exception 'Invalid reminder preferences.'; end if;
    if exists(select 1 from jsonb_each(p_settings->'activity_reminders')
      where jsonb_typeof(value) <> 'boolean' or key !~ '^[a-z][a-z0-9_]{0,63}$') then
      raise exception 'Invalid activity reminder preference.';
    end if;
  end if;
  insert into public.user_settings(user_id, theme, notifications_enabled, sound_enabled, vibration_enabled, activity_reminders)
  values (owner_id, coalesce(p_settings->>'theme','dark'), coalesce((p_settings->>'notifications_enabled')::boolean,true),
    coalesce((p_settings->>'sound_enabled')::boolean,true), coalesce((p_settings->>'vibration_enabled')::boolean,true),
    coalesce(p_settings->'activity_reminders','{}'))
  on conflict (user_id) do update set
    theme = case when p_settings ? 'theme' then excluded.theme else public.user_settings.theme end,
    notifications_enabled = case when p_settings ? 'notifications_enabled' then excluded.notifications_enabled else public.user_settings.notifications_enabled end,
    sound_enabled = case when p_settings ? 'sound_enabled' then excluded.sound_enabled else public.user_settings.sound_enabled end,
    vibration_enabled = case when p_settings ? 'vibration_enabled' then excluded.vibration_enabled else public.user_settings.vibration_enabled end,
    activity_reminders = public.user_settings.activity_reminders || excluded.activity_reminders, updated_at = now();
end $$;

create function public.routine_snapshot(p_date date, p_owner uuid) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare owner_id uuid := public.lock_routine_owner(p_owner);
begin
  if p_date = public.routine_today() then perform public.initialize_today_routine(p_date, p_owner); end if;
  return jsonb_build_object(
    'templates', coalesce((select jsonb_agg(to_jsonb(t) order by t.start_date desc)
      from public.routine_templates t where t.user_id = owner_id), '[]'),
    'days', coalesce((select jsonb_object_agg(d.routine_date, to_jsonb(d) || jsonb_build_object(
      'completed', coalesce((select jsonb_agg(l.activity_id) from public.activity_logs l
        where l.daily_routine_id = d.id and l.routine_generation = d.generation and l.is_completed), '[]'),
      'revisions', coalesce((select jsonb_object_agg(l.activity_id,l.revision) from public.activity_logs l
        where l.daily_routine_id = d.id and l.routine_generation = d.generation), '{}')))
      from public.daily_routines d where d.user_id = owner_id), '{}'),
    'settings', coalesce((select to_jsonb(s) from public.user_settings s where s.user_id = owner_id), '{}')
  );
end $$;

create function public.create_routine_profile() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.profiles(id, full_name)
  values (new.id, left(coalesce(new.raw_user_meta_data->>'full_name',''),120))
  on conflict (id) do update set full_name = excluded.full_name, updated_at = now()
    where public.profiles.full_name is distinct from excluded.full_name;
  return new;
end $$;
create trigger routine_profile after insert or update of raw_user_meta_data on auth.users
for each row execute function public.create_routine_profile();
insert into public.profiles(id, full_name)
select id, left(coalesce(raw_user_meta_data->>'full_name',''),120) from auth.users on conflict do nothing;

revoke all on function public.routine_today(), public.lock_routine_owner(uuid), public.validate_timetable(jsonb),
 public.initialize_routine_logs(public.daily_routines), public.create_routine_profile(),
 public.initialize_today_routine(date,uuid), public.change_today_routine(date,text,integer,uuid),
 public.set_activity_completion(date,text,integer,boolean,uuid,integer,uuid,text,uuid,uuid), public.import_timetable(date,date,jsonb,boolean,uuid),
 public.save_routine_settings(jsonb,uuid), public.routine_snapshot(date,uuid) from public, anon, authenticated;
grant execute on function public.initialize_today_routine(date,uuid), public.change_today_routine(date,text,integer,uuid),
 public.set_activity_completion(date,text,integer,boolean,uuid,integer,uuid,text,uuid,uuid), public.import_timetable(date,date,jsonb,boolean,uuid),
 public.save_routine_settings(jsonb,uuid), public.routine_snapshot(date,uuid) to authenticated;

commit;

