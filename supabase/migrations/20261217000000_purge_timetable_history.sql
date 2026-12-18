begin;

-- Cheat Days have no planned snapshot. Record their owning version separately.
alter table public.daily_routines
  add column override_template_id uuid,
  add constraint daily_routines_override_template_fkey
    foreign key (override_template_id, user_id) references public.routine_templates(id, user_id),
  add constraint daily_routines_override_kind_check
    check (override_template_id is null or routine_type = 'cheat_day');

create index daily_routines_history_template_idx
  on public.daily_routines(user_id, historical_template_id)
  where historical_template_id is not null;
create index daily_routines_override_template_idx
  on public.daily_routines(user_id, override_template_id)
  where override_template_id is not null;

-- Detached history retains an explicit original ID. Unlinked legacy overrides
-- have no reliable owner and are deliberately outside this cleanup.
with orphans as (
  delete from public.daily_routines d
  where d.historical_template_id is not null
    and not exists (
      select 1 from public.routine_templates t
      where t.user_id = d.user_id and t.id = d.historical_template_id
    )
  returning user_id, routine_date
)
delete from public.completion_operations o
using orphans d
where o.user_id = d.user_id and o.routine_date = d.routine_date;

alter function public.change_today_routine(date, text, integer, uuid)
  rename to change_today_routine_unlinked;
revoke execute on function public.change_today_routine_unlinked(date, text, integer, uuid)
  from public, anon, authenticated;

create function public.change_today_routine(p_date date, p_mode text, p_generation integer, p_owner uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  owner_id uuid := public.lock_routine_owner(p_owner);
  previous public.daily_routines;
  source_id uuid;
begin
  select * into previous from public.daily_routines
    where user_id = owner_id and routine_date = p_date;

  if p_mode = 'cheat_day' and previous.routine_type is distinct from p_mode then
    source_id := previous.routine_template_id;
    if source_id is null then
      select id into source_id from public.routine_templates
        where user_id = owner_id and not archived and p_date between start_date and end_date;
    end if;
  end if;

  -- The underlying mode change validates the date and generation. Clear the
  -- old override link first so its kind constraint permits a mode change.
  if previous.override_template_id is not null and p_mode is distinct from 'cheat_day' then
    update public.daily_routines set override_template_id = null where id = previous.id;
  end if;
  perform public.change_today_routine_unlinked(p_date, p_mode, p_generation, p_owner);
  if source_id is not null then
    update public.daily_routines set override_template_id = source_id
      where user_id = owner_id and routine_date = p_date;
  end if;
end $$;
revoke all on function public.change_today_routine(date, text, integer, uuid)
  from public, anon, authenticated;
grant execute on function public.change_today_routine(date, text, integer, uuid) to authenticated;

-- A new RPC name prevents updated clients from calling the legacy preserving
-- RPC before the migration is deployed. Older clients use the same purge.
create function public.purge_timetable_version(p_template uuid, p_owner uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  owner_id uuid := public.lock_routine_owner(p_owner);
  day_ids uuid[];
  deleted_dates date[];
  activity_count bigint;
begin
  if p_template is null then raise exception 'A timetable ID is required.'; end if;
  select coalesce(array_agg(d.id), '{}'::uuid[]),
         coalesce(array_agg(d.routine_date), '{}'::date[])
    into day_ids, deleted_dates
    from public.daily_routines d
    where d.user_id = owner_id and p_template in
      (d.routine_template_id, d.historical_template_id, d.override_template_id);

  select count(*) into activity_count from public.activity_logs
    where user_id = owner_id and daily_routine_id = any(day_ids);
  delete from public.completion_operations
    where user_id = owner_id and routine_date = any(deleted_dates);
  -- The existing composite foreign key cascades to the activity logs.
  delete from public.daily_routines
    where user_id = owner_id and id = any(day_ids);
  delete from public.routine_templates where id = p_template and user_id = owner_id;
  return jsonb_build_object('id', p_template, 'dates', deleted_dates,
    'daily_routines', cardinality(day_ids), 'activity_logs', activity_count);
end $$;
revoke all on function public.purge_timetable_version(uuid, uuid) from public, anon, authenticated;
grant execute on function public.purge_timetable_version(uuid, uuid) to authenticated;

create or replace function public.delete_timetable_version(p_template uuid, p_owner uuid)
returns jsonb language sql security definer set search_path = '' as $$
  select public.purge_timetable_version(p_template, p_owner)
$$;

commit;
