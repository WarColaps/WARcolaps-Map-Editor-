-- Выполнить один раз: Supabase → SQL Editor → вставить всё → Run

create table public.messages (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  name text not null check (char_length(name) between 1 and 30),
  body text not null default '' check (char_length(body) <= 1000),
  reply_to bigint,
  zone jsonb,
  media_url text,
  media_type text check (media_type in ('image','video')),
  pinned boolean not null default false
);

create table public.chat_admins (user_id uuid primary key references auth.users on delete cascade);
create table public.chat_settings (id int primary key check (id = 1), cooldown int not null default 0 check (cooldown between 0 and 3600));
insert into public.chat_settings values (1, 0);
create table public.chat_last (who text primary key, at timestamptz not null);

create function public.is_chat_admin() returns boolean
language sql stable security definer set search_path = public as
$$ select exists(select 1 from chat_admins where user_id = auth.uid()) $$;

create function public.chat_who() returns text
language sql stable as $$
  select md5(coalesce(
    nullif(current_setting('request.headers', true), '')::json->>'cf-connecting-ip',
    split_part(nullif(current_setting('request.headers', true), '')::json->>'x-forwarded-for', ',', 1),
    'unknown'))
$$;

-- сколько секунд осталось ждать
create function public.chat_wait() returns int
language sql volatile security definer set search_path = public as $$
  select case when is_chat_admin() then 0 else coalesce((
    select greatest(0, ceil(s.cooldown - extract(epoch from clock_timestamp() - l.at)))::int
    from chat_settings s, chat_last l
    where s.id = 1 and l.who = chat_who()), 0) end
$$;

create function public.chat_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare w int;
begin
  new.created_at := now();
  if is_chat_admin() then return new; end if;
  new.pinned := false;
  perform pg_advisory_xact_lock(hashtext(chat_who()));
  w := chat_wait();
  if w > 0 then raise exception 'cooldown:%', w; end if;
  insert into chat_last values (chat_who(), clock_timestamp())
    on conflict (who) do update set at = excluded.at;
  return new;
end $$;
create trigger chat_guard before insert on public.messages
  for each row execute function public.chat_guard();

alter table public.messages enable row level security;
alter table public.chat_admins enable row level security;
alter table public.chat_settings enable row level security;
alter table public.chat_last enable row level security;

create policy m_read on public.messages for select using (true);
create policy m_add on public.messages for insert with check (true);
create policy m_pin on public.messages for update using (public.is_chat_admin());
create policy m_del on public.messages for delete using (public.is_chat_admin());
create policy s_read on public.chat_settings for select using (true);
create policy s_edit on public.chat_settings for update using (public.is_chat_admin());

grant select, insert, update, delete on public.messages to anon, authenticated;
grant select, update on public.chat_settings to anon, authenticated;
grant execute on function public.chat_wait(), public.is_chat_admin() to anon, authenticated;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('chat', 'chat', true, 52428800,
  array['image/jpeg','image/png','image/webp','image/gif','video/mp4','video/webm','video/quicktime']);
create policy chat_up on storage.objects for insert with check (bucket_id = 'chat');
create policy chat_adm_sel on storage.objects for select using (bucket_id = 'chat' and public.is_chat_admin());
create policy chat_adm_del on storage.objects for delete using (bucket_id = 'chat' and public.is_chat_admin());

-- ПОСЛЕ создания своего пользователя (Authentication → Users → Add user)
-- выполни отдельно, подставив свою почту:
-- insert into public.chat_admins select id from auth.users where email = 'твоя@почта';
