begin;

create or replace function public.routine_snapshot(p_date date, p_owner uuid) returns jsonb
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
    'activity_logs', coalesce((select jsonb_agg((to_jsonb(l) - 'user_id') ||
        jsonb_build_object('routine_date', d.routine_date)
        order by d.routine_date, l.routine_generation, l.activity_id)
      from public.activity_logs l join public.daily_routines d
        on d.id = l.daily_routine_id and d.user_id = l.user_id
      where l.user_id = owner_id), '[]'),
    'settings', coalesce((select to_jsonb(s) from public.user_settings s where s.user_id = owner_id), '{}')
  );
end $$;

create or replace function public.roadmap_save_progress(p_owner uuid, p_id uuid, p_version integer,
    p_node text, p_expected uuid, p_operation uuid, p_values jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare owner_id uuid := public.roadmap_owner(p_owner);
  current_version integer; target public.roadmap_nodes; previous public.roadmap_progress;
  key text; value jsonb; maximum integer; revision integer;
begin
  perform pg_advisory_xact_lock(hashtextextended('roadmap:' || owner_id::text, 0));
  if exists(select 1 from public.roadmap_receipts where user_id = owner_id and operation_id = p_operation) then return 'applied'; end if;
  select version into current_version from public.study_roadmaps where id = p_id and user_id = owner_id;
  if current_version is null then return 'removed'; end if;
  if current_version is distinct from p_version then return 'conflict'; end if;
  select * into target from public.roadmap_nodes where roadmap_id = p_id and user_id = owner_id
    and external_id = p_node and archived_at is null and trackable;
  if not found then return 'removed'; end if;
  select * into previous from public.roadmap_progress where node_id = target.id;
  if previous.token is distinct from p_expected then return 'conflict'; end if;
  if p_operation is null or jsonb_typeof(p_values) is distinct from 'object'
      or octet_length(p_values::text) > 1024 then raise exception 'Invalid topic progress.'; end if;
  for key, maximum in select * from (values ('learning',2),('understanding',5),('revision',3),
      ('problems',2147483647),('pyqs',2147483647)) as limits(k,m) loop
    value := p_values->key;
    if jsonb_typeof(value) is distinct from 'number' or value::text !~ '^[0-9]+$'
        or value::text::numeric > maximum then raise exception 'Invalid progress count or status.'; end if;
  end loop;
  foreach key in array array['python','cpp','practical'] loop
    if jsonb_typeof(p_values->key) is distinct from 'boolean' then raise exception 'Invalid implementation progress.'; end if;
  end loop;
  -- Preserve values from older definitions when practice metadata changes.
  foreach key in array array['python','cpp','practical','problems','pyqs'] loop
    if not coalesce(case when key in ('python','cpp') then (target.metadata->'implementation_languages') ? key
      else target.metadata->key = 'true'::jsonb end,false)
      and p_values->key is distinct from coalesce(previous.values->key,
        case when key in ('problems','pyqs') then '0'::jsonb else 'false'::jsonb end) then
      raise exception 'This practice field does not apply to the topic.';
    end if;
  end loop;
  revision := (p_values->>'revision')::integer;
  p_values := (select jsonb_object_agg(k, p_values->k)
    from unnest(array['learning','understanding','revision','python','cpp','practical','problems','pyqs']) as keys(k));
  if revision <> coalesce((previous.values->>'revision')::integer,0) then
    insert into public.roadmap_revision_history(node_id,user_id,revision) values (target.id,owner_id,revision);
  end if;
  p_values := p_values || jsonb_build_object(
    'completed_at', case when p_values->>'learning' = '2' then coalesce(previous.values->'completed_at','null'::jsonb) end,
    'last_revised_at', case when revision = 3 and previous.values->>'revision' is distinct from '3'
      then to_jsonb(now()) else previous.values->'last_revised_at' end);
  if p_values->>'learning' = '2' and p_values->>'completed_at' is null then
    p_values := jsonb_set(p_values,'{completed_at}',to_jsonb(now()));
  end if;
  insert into public.roadmap_progress(node_id,user_id,token,values)
    values (target.id,owner_id,p_operation,p_values)
    on conflict(node_id) do update set token = excluded.token, values = excluded.values, updated_at = now();
  insert into public.roadmap_receipts(user_id,operation_id,roadmap_id) values (owner_id,p_operation,p_id);
  return 'applied';
end $$;

commit;
