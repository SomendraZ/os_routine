begin;

alter table public.user_settings
  add column time_format text not null default '12h' check (time_format in ('12h', '24h')),
  add column time_format_version bigint not null default 0,
  add column time_format_operation uuid;

create function public.save_routine_time_format(
  p_format text, p_expected_version bigint, p_operation uuid, p_owner uuid
) returns void
language plpgsql security definer set search_path = ''
as $$
declare
  owner_id uuid := public.lock_routine_owner(p_owner);
  current_settings public.user_settings;
begin
  if p_format is null or p_format not in ('12h', '24h')
      or p_expected_version is null or p_expected_version < 0 or p_operation is null then
    raise exception 'Invalid time format preference.';
  end if;

  select * into current_settings from public.user_settings where user_id = owner_id;
  if current_settings.time_format_operation = p_operation then return; end if;
  if coalesce(current_settings.time_format_version, 0) <> p_expected_version then
    raise exception using errcode = '40001', message = 'Time format changed on another device.';
  end if;

  insert into public.user_settings(user_id, time_format, time_format_version, time_format_operation)
    values (owner_id, p_format, p_expected_version + 1, p_operation)
  on conflict (user_id) do update set
    time_format = excluded.time_format,
    time_format_version = excluded.time_format_version,
    time_format_operation = excluded.time_format_operation,
    updated_at = now();
end $$;

revoke all on function public.save_routine_time_format(text,bigint,uuid,uuid) from public, anon, authenticated;
grant execute on function public.save_routine_time_format(text,bigint,uuid,uuid) to authenticated;

commit;
