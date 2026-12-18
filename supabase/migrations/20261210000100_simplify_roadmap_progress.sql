begin;

-- Normalize current progress while keeping tokens, timestamps and revision history.
create function public.roadmap_normalize_progress_values()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.values := new.values || jsonb_build_object(
    'understanding', case new.values->>'understanding'
      when '1' then 2 when '2' then 2 when '3' then 3
      when '4' then 4 when '5' then 4 else 0 end,
    'revision', case when new.values->>'revision' in ('1', '2') then 1 else 0 end
  );
  return new;
end;
$$;

create trigger roadmap_normalize_progress_values
before insert or update of values on public.roadmap_progress
for each row execute function public.roadmap_normalize_progress_values();

update public.roadmap_progress
set values = values
where values->>'understanding' in ('1', '5')
   or values->>'revision' in ('2', '3');

commit;
