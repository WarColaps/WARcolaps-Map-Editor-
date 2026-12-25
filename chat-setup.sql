-- Замените ВАША_ПОЧТА@gmail.com в функции ниже на почту админа.
create or replace function public.is_chat_admin() returns boolean language sql stable as
$$ select coalesce(auth.jwt()->>'email','') = 'ВАША_ПОЧТА@gmail.com' $$;

create table public.messages (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  name text not null check (char_length(name) between 1 and 30),
  body text not null default '' check (char_length(body) <= 1000),
  reply_to bigint references public.messages(id) on delete set null,
  zone jsonb check (zone is null or length(zone::text) <= 400),
  media_url text check (char_length(media_url) <= 300),
  media_type text check (media_type in ('image','video')),
  pinned boolean not null default false
);
alter table public.messages enable row level security;
grant select, insert on public.messages to anon;
grant select, insert, update, delete on public.messages to authenticated;
create policy "read" on public.messages for select using (true);
create policy "write" on public.messages for insert with check (pinned = false);
create policy "admin update" on public.messages for update to authenticated using (public.is_chat_admin());
create policy "admin delete" on public.messages for delete to authenticated using (public.is_chat_admin());

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('chat','chat', true, 52428800, array['image/jpeg','image/png','image/webp','image/gif','video/mp4','video/webm','video/quicktime']);
create policy "chat upload" on storage.objects for insert with check (bucket_id = 'chat');
create policy "chat admin read" on storage.objects for select to authenticated using (bucket_id = 'chat' and public.is_chat_admin());
create policy "chat admin delete" on storage.objects for delete to authenticated using (bucket_id = 'chat' and public.is_chat_admin());
