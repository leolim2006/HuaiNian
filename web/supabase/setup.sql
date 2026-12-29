-- HuaiNian album: anyone can view, only the owner can change.
create table if not exists public.memories (
  id uuid primary key default gen_random_uuid(),
  title text not null default '',
  notes text not null default '',
  capture_date date,
  created_at timestamptz not null default now(),
  photo_path text not null,
  thumb_path text not null,
  anim_path text not null,
  anim_kind text not null check (anim_kind in ('gif', 'video')),
  anim_aspect double precision not null default 1.5,
  photo_aspect double precision not null default 1.5,
  fit text not null default 'fit' check (fit in ('fit', 'fill', 'stretch')),
  target_path text
);

alter table public.memories enable row level security;

grant select on public.memories to anon, authenticated;
grant insert, update, delete on public.memories to authenticated;

drop policy if exists "anyone can view memories" on public.memories;
create policy "anyone can view memories" on public.memories
  for select using (true);

drop policy if exists "owner adds memories" on public.memories;
create policy "owner adds memories" on public.memories
  for insert to authenticated
  with check ((auth.jwt() ->> 'email') = 'leolim2006@gmail.com');

drop policy if exists "owner edits memories" on public.memories;
create policy "owner edits memories" on public.memories
  for update to authenticated
  using ((auth.jwt() ->> 'email') = 'leolim2006@gmail.com')
  with check ((auth.jwt() ->> 'email') = 'leolim2006@gmail.com');

drop policy if exists "owner deletes memories" on public.memories;
create policy "owner deletes memories" on public.memories
  for delete to authenticated
  using ((auth.jwt() ->> 'email') = 'leolim2006@gmail.com');

-- Public bucket for photos, animations and scanner data (50 MB per file).
insert into storage.buckets (id, name, public, file_size_limit)
values ('memories', 'memories', true, 52428800)
on conflict (id) do update set public = true, file_size_limit = 52428800;

drop policy if exists "owner uploads files" on storage.objects;
create policy "owner uploads files" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'memories' and (auth.jwt() ->> 'email') = 'leolim2006@gmail.com');

drop policy if exists "owner updates files" on storage.objects;
create policy "owner updates files" on storage.objects
  for update to authenticated
  using (bucket_id = 'memories' and (auth.jwt() ->> 'email') = 'leolim2006@gmail.com');

drop policy if exists "owner deletes files" on storage.objects;
create policy "owner deletes files" on storage.objects
  for delete to authenticated
  using (bucket_id = 'memories' and (auth.jwt() ->> 'email') = 'leolim2006@gmail.com');

drop policy if exists "owner reads files" on storage.objects;
create policy "owner reads files" on storage.objects
  for select to authenticated
  using (bucket_id = 'memories' and (auth.jwt() ->> 'email') = 'leolim2006@gmail.com');

-- Tiny table the keep-alive job reads so the free project never pauses.
create table if not exists public.heartbeat (id int primary key, at timestamptz not null default now());
insert into public.heartbeat (id) values (1) on conflict do nothing;
alter table public.heartbeat enable row level security;
grant select on public.heartbeat to anon;
drop policy if exists "anyone reads heartbeat" on public.heartbeat;
create policy "anyone reads heartbeat" on public.heartbeat for select using (true);

-- Keep-alive write: a daily GitHub job calls this so the free project shows real activity.
create or replace function public.ping() returns timestamptz
language sql security definer set search_path = public as $$
  update public.heartbeat set at = now() where id = 1 returning at;
$$;
revoke all on function public.ping() from public;
grant execute on function public.ping() to anon;
