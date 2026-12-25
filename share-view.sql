alter table public.shared_maps add column if not exists view_id text unique;

create or replace function public.share_link(p_code text, p_key uuid) returns text
language plpgsql security definer set search_path = public as $$
declare v text;
begin
  update shared_maps set view_id = coalesce(view_id, replace(gen_random_uuid()::text, '-', ''))
  where code = p_code and owner_key = p_key returning view_id into v;
  if v is null then raise exception 'нет доступа'; end if;
  return v;
end $$;

create or replace function public.share_view(p_view text) returns json
language plpgsql security definer set search_path = public as $$
declare r json;
begin
  select json_build_object('name', name, 'data', data) into r from shared_maps where view_id = p_view;
  if r is null then raise exception 'ссылка не работает'; end if;
  return r;
end $$;

grant execute on function public.share_link(text, uuid), public.share_view(text) to anon, authenticated;
notify pgrst, 'reload schema';
