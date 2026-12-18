begin;

-- Retain the original parser boundary when a finalized routine is detached.
alter table public.daily_routines
  add column day_start_minutes integer check (day_start_minutes between 0 and 1439),
  add column historical_template_id uuid,
  drop constraint daily_routines_check,
  add constraint daily_routines_snapshot_template_check check (
    (routine_snapshot is null) = (routine_template_id is null and historical_template_id is null)
    and (routine_template_id is null or historical_template_id is null)
  );

create or replace function public.delete_timetable_version(p_template uuid, p_owner uuid)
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
      and d.routine_date >= public.routine_today()
      and d.routine_date between target.start_date and target.end_date
  ) then
    raise exception 'A saved Cheat Day is shared by overlapping legacy timetables. Resolve the conflict before deleting.';
  end if;

  -- Detach verified past plans, keeping their IDs and completion logs.
  update public.daily_routines
    set day_start_minutes = target.day_start_minutes, historical_template_id = target.id,
      routine_template_id = null
    where user_id = owner_id and routine_template_id = target.id
      and routine_date < public.routine_today() and routine_snapshot is not null;

  with affected as (
    select id, routine_date from public.daily_routines
    where user_id = owner_id and (
      routine_template_id = target.id or (
        routine_template_id is null and routine_type = 'cheat_day'
        and routine_date >= public.routine_today()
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

-- Saved days can be corrected after the original timetable is deleted.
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

commit;
