-- Выполнить один раз ПОСЛЕ chat-setup.sql (SQL Editor → Run)
-- Если файлов больше 800 МБ, удаляются самые старые, пока не станет около 700 МБ.
-- Файлы из закреплённых сообщений не удаляются.

create function public.chat_old_files() returns setof text
language sql stable security definer set search_path = public, storage as $$
  with f as (
    select o.name, coalesce((o.metadata->>'size')::bigint, 0) as size, o.created_at,
      exists(select 1 from public.messages m where m.pinned and m.media_url like '%/chat/' || o.name) as keep
    from storage.objects o where o.bucket_id = 'chat'
  ), t as (select coalesce(sum(size), 0) as total from f),
  q as (
    select name, coalesce(sum(size) over (order by created_at, name rows between unbounded preceding and 1 preceding), 0) as before
    from f where not keep
  )
  select q.name from q, t
  where t.total > 800 * 1048576::bigint and q.before < t.total - 700 * 1048576::bigint
$$;

create function public.chat_forget_files() returns void
language sql security definer set search_path = public, storage as $$
  update public.messages m set media_url = null, media_type = null,
    body = case when m.body = '' then '(файл удалён)' else m.body end
  where m.media_url is not null and not exists(
    select 1 from storage.objects o where o.bucket_id = 'chat' and m.media_url like '%/chat/' || o.name)
$$;

grant execute on function public.chat_old_files(), public.chat_forget_files() to anon, authenticated;

create policy chat_old_sel on storage.objects for select
  using (bucket_id = 'chat' and name in (select public.chat_old_files()));
create policy chat_old_del on storage.objects for delete
  using (bucket_id = 'chat' and name in (select public.chat_old_files()));
