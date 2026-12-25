create table if not exists public.shared_maps (
  code text primary key, owner_key uuid not null default gen_random_uuid(),
  name text not null, data jsonb not null, rev int not null default 1,
  updated_at timestamptz not null default now());
alter table public.shared_maps add column if not exists invite text unique;
alter table public.shared_maps enable row level security;

create or replace function public.share_create(p_name text, p_data jsonb) returns json
language plpgsql security definer set search_path = public as $$
declare r shared_maps;
begin
  if pg_column_size(p_data) > 5000000 or (select count(*) from shared_maps) >= 100 then
    raise exception 'слишком много или слишком большая карта'; end if;
  insert into shared_maps(code, name, data, invite)
  values (replace(gen_random_uuid()::text, '-', ''), left(p_name, 60), p_data,
    upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10))) returning * into r;
  return json_build_object('id', r.code, 'invite', r.invite, 'key', r.owner_key);
end $$;

-- вход по коду: код сгорает после первого использования
create or replace function public.share_join(p_invite text) returns json
language plpgsql security definer set search_path = public as $$
declare r shared_maps;
begin
  update shared_maps set invite = null where invite = p_invite returning * into r;
  if r.code is null then raise exception 'код не найден или уже использован'; end if;
  return json_build_object('id', r.code, 'name', r.name, 'data', r.data, 'rev', r.rev);
end $$;

-- новый одноразовый код (только владелец); старый неиспользованный перестаёт работать
create or replace function public.share_invite(p_code text, p_key uuid) returns text
language plpgsql security definer set search_path = public as $$
declare c text := upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10));
begin
  update shared_maps set invite = c where code = p_code and owner_key = p_key;
  if not found then raise exception 'нет доступа'; end if;
  return c;
end $$;

create or replace function public.share_get(p_code text) returns json
language plpgsql security definer set search_path = public as $$
declare r json;
begin
  select json_build_object('name', name, 'data', data, 'rev', rev) into r from shared_maps where code = p_code;
  if r is null then raise exception 'код не найден'; end if;
  return r;
end $$;

create or replace function public.share_save(p_code text, p_data jsonb, p_rev int) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if pg_column_size(p_data) > 5000000 then raise exception 'карта слишком большая'; end if;
  update shared_maps set data = p_data, rev = rev + 1, updated_at = now()
  where code = p_code and rev = p_rev returning rev into n;
  if n is null then raise exception 'stale'; end if;
  return n;
end $$;

create or replace function public.share_off(p_code text, p_key uuid) returns void
language sql security definer set search_path = public as
$$ delete from shared_maps where code = p_code and owner_key = p_key $$;

grant execute on function public.share_create(text, jsonb), public.share_get(text),
  public.share_save(text, jsonb, int), public.share_off(text, uuid),
  public.share_join(text), public.share_invite(text, uuid) to anon, authenticated;

-- чат удалён: закрываем запись в него
drop policy if exists m_add on public.messages;
drop policy if exists chat_up on storage.objects;

notify pgrst, 'reload schema';
