-- Run against an isolated PostgreSQL database with all RoutineOS migrations applied.
begin;
insert into auth.users(id) values ('10000000-0000-4000-8000-000000000001'), ('10000000-0000-4000-8000-000000000002');
insert into public.daily_routines(user_id, routine_date, routine_type)
  values ('10000000-0000-4000-8000-000000000001','2026-12-10','cheat_day');
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-4000-8000-000000000001', true);

do $$
declare
  owner_id uuid := auth.uid();
  other_id constant uuid := '10000000-0000-4000-8000-000000000002';
  first_token constant uuid := '20000000-0000-4000-8000-000000000001';
  second_token constant uuid := '20000000-0000-4000-8000-000000000002';
  third_token constant uuid := '20000000-0000-4000-8000-000000000003';
  definition jsonb := '{
    "schema_version":2,"title":"Fixture","tracks":[
      {"id":"full_stack","name":"Full Stack","children":[]},
      {"id":"full_stack_project","name":"Full Stack Project","children":[]},
      {"id":"dsa","name":"DSA","children":[{"id":"search","type":"subject","name":"Searching",
        "children":[{"id":"binary","type":"topic","name":"Binary search","implementation_languages":["python","cpp"],"problems":true}]}]},
      {"id":"gate_cs","name":"GATE CS","children":[]}
    ]
  }';
  archive_definition jsonb;
  progress jsonb := '{"learning":2,"understanding":1,"revision":1,"python":true,"cpp":false,"practical":false,"problems":3,"pyqs":0}';
  item uuid; unrelated uuid; snapshot jsonb;
begin
  begin
    perform public.roadmap_manage(owner_id,null,null,
      jsonb_set(definition,'{tracks,2,children,0,children,0,id}','"search"'));
    raise exception 'Duplicate ID accepted.' using errcode = 'XX000';
  exception when raise_exception then null;
  end;
  assert (select count(*) from public.study_roadmaps) = 0;
  item := public.roadmap_manage(owner_id,null,null,definition);
  unrelated := public.roadmap_manage(owner_id,null,null,jsonb_set(definition,'{title}','"Other roadmap"'));
  assert item = public.roadmap_manage(owner_id,null,null,definition), 'Identical imports must be idempotent';
  assert public.roadmap_save_progress(owner_id,item,1,'binary',null,first_token,progress) = 'applied';
  assert public.roadmap_save_progress(owner_id,item,1,'binary',null,first_token,progress) = 'applied';
  assert public.roadmap_save_progress(owner_id,item,1,'binary',null,second_token,progress) = 'conflict';
  assert public.roadmap_save_progress(owner_id,item,1,'binary',first_token,second_token,
      jsonb_set(progress,'{revision}','3')) = 'applied';
  snapshot := public.roadmap_snapshot(owner_id);
  assert exists (select 1 from jsonb_array_elements(snapshot) r where (r->>'id')::uuid = item
     and r#>>'{progress,binary,python}' = 'true'
     and r#>>'{progress,binary,cpp}' = 'false'
     and jsonb_array_length(r#>'{progress,binary,history}') = 2
     and r#>>'{progress,binary,last_revised_at}' is not null);

  archive_definition := jsonb_set(definition,'{tracks,2,children}','[]');
  perform public.roadmap_manage(owner_id,item,1,archive_definition);
  assert public.roadmap_save_progress(owner_id,item,1,'binary',second_token,third_token,progress) = 'conflict';
  assert public.roadmap_save_progress(owner_id,item,2,'binary',second_token,third_token,progress) = 'removed';
  perform public.roadmap_manage(owner_id,item,2,definition);
  assert exists (select 1 from jsonb_array_elements(public.roadmap_snapshot(owner_id)) r
     where (r->>'id')::uuid = item and r#>>'{progress,binary,token}' = second_token::text),
     'Restoring a stable node must preserve progress';
  begin
    perform public.roadmap_restore(owner_id,item,3,jsonb_build_array(
      jsonb_build_object('node','binary','expected',second_token,'operation',third_token,'values',progress),
      jsonb_build_object('node','missing','operation',gen_random_uuid(),'values',progress)
    ));
    raise exception 'Restore was not atomic.';
  exception when serialization_failure then null;
  end;
  assert exists (select 1 from jsonb_array_elements(public.roadmap_snapshot(owner_id)) r
     where (r->>'id')::uuid = item and r#>>'{progress,binary,token}' = second_token::text);

  perform set_config('request.jwt.claim.sub', other_id::text, true);
  assert (select count(*) from public.study_roadmaps) = 0;
  assert (select count(*) from public.roadmap_progress) = 0;
  assert public.roadmap_snapshot(other_id) = '[]'::jsonb;
  begin
    update public.roadmap_progress set token = third_token;
    raise exception 'Direct progress writes are available to authenticated users.';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.roadmap_snapshot(owner_id);
    raise exception 'Owner argument was not enforced.';
  exception when insufficient_privilege then null;
  end;
  assert public.roadmap_save_progress(other_id,item,3,'binary',second_token,third_token,progress) = 'removed';

  perform set_config('request.jwt.claim.sub', owner_id::text, true);
  perform public.roadmap_manage(owner_id,item,3,null);
  assert public.roadmap_save_progress(owner_id,item,3,'binary',second_token,third_token,progress) = 'removed';
  assert (select count(*) from public.study_roadmaps where id = unrelated) = 1;
  assert (select count(*) from public.roadmap_progress) = 0;
  assert (select count(*) from public.daily_routines where routine_type = 'cheat_day') = 1;
end $$;
rollback;
