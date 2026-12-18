begin;

alter table public.routine_templates add column materialized_through date;

-- The caller holds the owner lock. Materialize only elapsed routine days,
-- preserving previously selected modes, pinned plans and completion revisions.
create function public.materialize_routine_days(p_owner uuid, p_through date)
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
            then 'sunday_revision' else 'regular' end) as mode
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
revoke all on function public.materialize_routine_days(uuid,date) from public, anon, authenticated;

alter function public.import_timetable(date,date,jsonb,boolean,uuid)
  rename to import_timetable_definition;
revoke all on function public.import_timetable_definition(date,date,jsonb,boolean,uuid)
  from public, anon, authenticated;

create function public.import_timetable(p_start date, p_end date, p_data jsonb,
  p_replace boolean, p_owner uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare owner_id uuid := public.lock_routine_owner(p_owner);
begin
  perform public.import_timetable_definition(p_start,p_end,p_data,p_replace,p_owner);
  perform public.materialize_routine_days(owner_id, public.routine_today());
end $$;
revoke all on function public.import_timetable(date,date,jsonb,boolean,uuid) from public, anon, authenticated;
grant execute on function public.import_timetable(date,date,jsonb,boolean,uuid) to authenticated;

alter function public.routine_snapshot(date,uuid) rename to routine_snapshot_base;
revoke all on function public.routine_snapshot_base(date,uuid) from public, anon, authenticated;

create function public.routine_snapshot(p_date date, p_owner uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare owner_id uuid := public.lock_routine_owner(p_owner);
begin
  perform public.materialize_routine_days(owner_id, public.routine_today());
  return public.routine_snapshot_base(p_date, p_owner);
end $$;
revoke all on function public.routine_snapshot(date,uuid) from public, anon, authenticated;
grant execute on function public.routine_snapshot(date,uuid) to authenticated;

create function public.import_timetable_and_snapshot(p_start date, p_end date,
  p_data jsonb, p_owner uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform public.import_timetable(p_start,p_end,p_data,false,p_owner);
  return public.routine_snapshot_base(public.routine_today(), p_owner);
end $$;
revoke all on function public.import_timetable_and_snapshot(date,date,jsonb,uuid) from public, anon, authenticated;
grant execute on function public.import_timetable_and_snapshot(date,date,jsonb,uuid) to authenticated;

commit;
