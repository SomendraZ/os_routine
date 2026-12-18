begin;

-- Keep the existing progress representation and optimistic sync tokens.
create or replace function public.roadmap_normalize_progress_values()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.values := new.values || jsonb_build_object(
    'understanding', case when new.values->>'learning' = '2' then
      case new.values->>'understanding'
        when '1' then 2 when '2' then 2 when '3' then 3
        when '4' then 4 when '5' then 4 else 0 end
      else 0 end,
    'revision', case when new.values->>'revision' in ('1', '2') then 1 else 0 end
  );
  -- A completion reversal clears the current rating and keeps its history.
  if tg_op = 'UPDATE' and new.values->>'learning' is distinct from '2'
      and old.values->>'completed_at' is not null then
    new.values := jsonb_set(new.values, '{completed_at}', old.values->'completed_at');
  end if;
  return new;
end;
$$;

update public.roadmap_progress
set values = jsonb_set(values, '{understanding}', '0'::jsonb)
where values->>'learning' is distinct from '2'
  and values->>'understanding' is distinct from '0';

commit;
