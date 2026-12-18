begin;

create table public.study_roadmaps (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users on delete cascade,
  definition jsonb not null,
  version integer not null default 1 check (version > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, user_id)
);
create index study_roadmaps_owner on public.study_roadmaps(user_id);

-- The definition stores the ordered tree. This registry gives progress a
-- durable, owner-scoped foreign key even when a node leaves that tree.
create table public.roadmap_nodes (
  id uuid primary key default gen_random_uuid(),
  roadmap_id uuid not null,
  user_id uuid not null,
  external_id text not null,
  track_id text not null check (track_id in ('full_stack','full_stack_project','dsa','gate_cs')),
  metadata jsonb not null,
  trackable boolean not null,
  archived_at timestamptz,
  unique (roadmap_id, external_id),
  unique (id, user_id),
  foreign key (roadmap_id, user_id) references public.study_roadmaps(id, user_id) on delete cascade
);
create table public.roadmap_progress (
  node_id uuid primary key,
  user_id uuid not null,
  token uuid not null,
  values jsonb not null,
  updated_at timestamptz not null default now(),
  foreign key (node_id, user_id) references public.roadmap_nodes(id, user_id) on delete cascade
);
create table public.roadmap_revision_history (
  id uuid primary key default gen_random_uuid(),
  node_id uuid not null,
  user_id uuid not null,
  revision integer not null check (revision between 0 and 3),
  changed_at timestamptz not null default now(),
  foreign key (node_id, user_id) references public.roadmap_nodes(id, user_id) on delete cascade
);
create index roadmap_revision_history_node on public.roadmap_revision_history(node_id, changed_at);
create table public.roadmap_receipts (
  user_id uuid not null,
  operation_id uuid not null,
  roadmap_id uuid not null,
  primary key (user_id, operation_id),
  foreign key (roadmap_id, user_id) references public.study_roadmaps(id, user_id) on delete cascade
);

do $$
declare table_name text;
begin
  foreach table_name in array array['study_roadmaps','roadmap_nodes','roadmap_progress',
      'roadmap_revision_history','roadmap_receipts'] loop
    execute format('alter table public.%I enable row level security', table_name);
    execute format('revoke all on public.%I from public, anon, authenticated', table_name);
    if table_name <> 'roadmap_receipts' then
      execute format('grant select on public.%I to authenticated', table_name);
      execute format('create policy owner_read on public.%I for select to authenticated using (user_id = (select auth.uid()))', table_name);
    end if;
  end loop;
end $$;

create function public.roadmap_owner(p_owner uuid) returns uuid
language plpgsql set search_path = '' as $$
begin
  if auth.uid() is null or auth.uid() is distinct from p_owner then
    raise exception 'The active roadmap account changed.' using errcode = '42501';
  end if;
  return p_owner;
end $$;

create function public.roadmap_tree(p_definition jsonb)
returns table(track text, node jsonb, parent_type text, depth integer)
language sql immutable set search_path = '' as $$
  with recursive tree(track, node, parent_type, depth) as (
    select t->>'id', n, 'track'::text, 1
    from jsonb_array_elements(p_definition->'tracks') t
    cross join lateral jsonb_array_elements(t->'children') n
    union all
    select tree.track, child, tree.node->>'type', tree.depth + 1
    from tree cross join lateral jsonb_array_elements(tree.node->'children') child
    where tree.depth <= 12
  )
  select * from tree
$$;

create function public.roadmap_validate(p_definition jsonb) returns void
language plpgsql set search_path = '' as $$
declare item record; t jsonb; key text; seen text[] := array['full_stack','full_stack_project','dsa','gate_cs'];
  labels text[] := array['Full Stack','Full Stack Project','DSA','GATE CS'];
  i integer := 0; n integer := 0; kind text; node_id text; has_children boolean;
begin
  if jsonb_typeof(p_definition) is distinct from 'object'
      or (p_definition->'schema_version') is distinct from '2'::jsonb
      or jsonb_typeof(p_definition->'title') is distinct from 'string'
      or length(btrim(p_definition->>'title')) not between 1 and 160
      or octet_length(p_definition::text) > 1300000
      or jsonb_typeof(p_definition->'tracks') is distinct from 'array'
      or jsonb_array_length(p_definition->'tracks') <> 4 then
    raise exception 'Invalid roadmap definition.';
  end if;
  for t in select value from jsonb_array_elements(p_definition->'tracks') loop
    i := i + 1;
    if t->>'id' is distinct from seen[i] or t->>'name' is distinct from labels[i]
        or jsonb_typeof(t->'children') is distinct from 'array' then
      raise exception 'Invalid roadmap track or track order.';
    end if;
    foreach key in array array['target_date','revision_start_date'] loop
      if t ? key and (coalesce(t->>key,'') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
          or to_char((t->>key)::date, 'YYYY-MM-DD') is distinct from t->>key) then
        raise exception 'Invalid roadmap date.';
      end if;
    end loop;
  end loop;
  for item in select * from public.roadmap_tree(p_definition) loop
    n := n + 1;
    kind := item.node->>'type';
    node_id := item.node->>'id';
    if n > 5000 or item.depth > 12 or node_id is null
        or jsonb_typeof(item.node->'id') is distinct from 'string'
        or node_id !~ '^[A-Za-z0-9][A-Za-z0-9_.-]{0,119}$' or node_id = any(seen)
        or jsonb_typeof(item.node->'name') is distinct from 'string'
        or length(btrim(item.node->>'name')) not between 1 and 160
        or not coalesce(case item.parent_type
          when 'track' then kind = 'subject'
          when 'subject' then kind in ('chapter','topic','subtopic')
          when 'chapter' then kind in ('topic','subtopic')
          when 'topic' then kind = 'subtopic'
          when 'subtopic' then kind = 'subtopic'
          else false end, false)
        or (item.node ? 'children' and jsonb_typeof(item.node->'children') <> 'array') then
      raise exception 'Invalid roadmap node or hierarchy.';
    end if;
    seen := array_append(seen, node_id);
    has_children := coalesce(jsonb_array_length(item.node->'children'), 0) > 0;
    if not has_children and kind not in ('topic','subtopic') then
      raise exception 'Subjects and chapters require descendants.';
    end if;
    foreach key in array array['practical','problems','pyqs'] loop
      if item.node ? key and (jsonb_typeof(item.node->key) <> 'boolean'
          or (item.node->key = 'true'::jsonb and (has_children or not case key
            when 'practical' then item.track in ('full_stack','full_stack_project')
            when 'problems' then item.track = 'dsa'
            else item.track = 'gate_cs' end))) then
        raise exception 'Invalid roadmap practice metadata.';
      end if;
    end loop;
    if item.node ? 'implementation_languages' then
      if jsonb_typeof(item.node->'implementation_languages') <> 'array' or exists (
        select 1 from jsonb_array_elements(item.node->'implementation_languages') x
        group by x having x not in ('"python"'::jsonb,'"cpp"'::jsonb) or count(*) > 1
      ) or (jsonb_array_length(item.node->'implementation_languages') > 0
        and (item.track <> 'dsa' or has_children)) then
        raise exception 'Invalid implementation languages.';
      end if;
    end if;
  end loop;
end $$;

create function public.roadmap_snapshot(p_owner uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', r.id, 'version', r.version, 'created_at', r.created_at,
    'updated_at', r.updated_at, 'definition', r.definition, 'progress', coalesce((
      select jsonb_object_agg(n.external_id, p.values || jsonb_build_object(
        'token', p.token, 'updated_at', p.updated_at, 'history', coalesce((
          select jsonb_agg(jsonb_build_object('revision', h.revision, 'at', h.changed_at) order by h.changed_at, h.id)
          from public.roadmap_revision_history h where h.node_id = n.id
        ), '[]'::jsonb)))
      from public.roadmap_nodes n join public.roadmap_progress p on p.node_id = n.id
      where n.roadmap_id = r.id
    ), '{}'::jsonb)) order by r.created_at, r.id), '[]'::jsonb)
  from public.study_roadmaps r where r.user_id = public.roadmap_owner(p_owner)
$$;

create function public.roadmap_manage(p_owner uuid, p_id uuid, p_version integer,
    p_definition jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare owner_id uuid := public.roadmap_owner(p_owner); current_roadmap public.study_roadmaps;
begin
  perform pg_advisory_xact_lock(hashtextextended('roadmap:' || owner_id::text, 0));
  if p_id is not null then
    select * into current_roadmap from public.study_roadmaps where id = p_id and user_id = owner_id for update;
    if not found then raise exception 'Roadmap no longer exists.' using errcode = 'P0002'; end if;
    if current_roadmap.version is distinct from p_version then
      raise exception 'Roadmap changed on another device. Refresh before continuing.' using errcode = '40001';
    end if;
    if p_definition is null then
      delete from public.study_roadmaps where id = p_id;
      return p_id;
    end if;
    if current_roadmap.definition = p_definition then return p_id; end if;
  elsif p_definition is null then
    raise exception 'Missing roadmap definition.';
  end if;
  perform public.roadmap_validate(p_definition);
  if p_id is null then
    select id into p_id from public.study_roadmaps where user_id = owner_id and definition = p_definition limit 1;
    if found then return p_id; end if;
    insert into public.study_roadmaps(user_id, definition) values (owner_id, p_definition) returning id into p_id;
  else
    update public.study_roadmaps set definition = p_definition, version = version + 1, updated_at = now() where id = p_id;
  end if;
  -- A stable ID identifies the same node across updates. A removed node's
  -- record and revision history survive and can be reactivated later.
  update public.roadmap_nodes set archived_at = now() where roadmap_id = p_id and archived_at is null;
  insert into public.roadmap_nodes(roadmap_id,user_id,external_id,track_id,metadata,trackable)
    select p_id, owner_id, node->>'id', track, node - 'children',
      coalesce(jsonb_array_length(node->'children'),0) = 0 and node->>'type' in ('topic','subtopic')
    from public.roadmap_tree(p_definition)
  on conflict (roadmap_id, external_id) do update set
    track_id = excluded.track_id, trackable = excluded.trackable,
    metadata = excluded.metadata, archived_at = null;
  return p_id;
end $$;

create function public.roadmap_save_progress(p_owner uuid, p_id uuid, p_version integer,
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

create function public.roadmap_restore(p_owner uuid, p_id uuid, p_version integer, p_entries jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare item jsonb;
begin
  perform public.roadmap_owner(p_owner);
  if jsonb_typeof(p_entries) is distinct from 'array' or jsonb_array_length(p_entries) > 5000 then
    raise exception 'Invalid progress restore.';
  end if;
  for item in select value from jsonb_array_elements(p_entries) loop
    if public.roadmap_save_progress(p_owner,p_id,p_version,item->>'node',
       (item->>'expected')::uuid,(item->>'operation')::uuid,item->'values') <> 'applied' then
      raise exception 'Roadmap progress changed. Refresh and review the backup again.' using errcode = '40001';
    end if;
  end loop;
end $$;

revoke all on function public.roadmap_owner(uuid), public.roadmap_tree(jsonb),
  public.roadmap_validate(jsonb), public.roadmap_snapshot(uuid),
  public.roadmap_manage(uuid,uuid,integer,jsonb),
  public.roadmap_save_progress(uuid,uuid,integer,text,uuid,uuid,jsonb),
  public.roadmap_restore(uuid,uuid,integer,jsonb) from public, anon, authenticated;
grant execute on function public.roadmap_snapshot(uuid),
  public.roadmap_manage(uuid,uuid,integer,jsonb),
  public.roadmap_save_progress(uuid,uuid,integer,text,uuid,uuid,jsonb),
  public.roadmap_restore(uuid,uuid,integer,jsonb) to authenticated;

commit;
