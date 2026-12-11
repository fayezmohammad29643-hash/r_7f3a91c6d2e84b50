-- Observant Notes: private, owner-scoped cloud schema and media bucket.
-- Run once in the Supabase SQL Editor (or apply with Supabase CLI).

begin;

create table if not exists public.note_categories (
  owner_id uuid not null references auth.users(id) on delete cascade,
  id text not null,
  name text not null,
  description text,
  cover_storage_path text,
  icon_code_point integer,
  color_value bigint,
  sort_order integer not null default 0,
  created_at timestamptz not null,
  updated_at timestamptz not null,
  archived_at timestamptz,
  primary key (owner_id, id)
);

create table if not exists public.note_pages (
  owner_id uuid not null references auth.users(id) on delete cascade,
  id text not null,
  category_id text not null,
  title text not null default '',
  summary text,
  cover_storage_path text,
  entry_date date,
  is_pinned boolean not null default false,
  is_favorite boolean not null default false,
  sort_order integer not null default 0,
  created_at timestamptz not null,
  updated_at timestamptz not null,
  sync_updated_at timestamptz not null default now(),
  last_opened_at timestamptz,
  archived_at timestamptz,
  deleted_at timestamptz,
  primary key (owner_id, id),
  constraint note_pages_category_fk
    foreign key (owner_id, category_id)
    references public.note_categories(owner_id, id)
    on delete restrict
);

-- Keep the migration safe to re-run if a deployment stopped after creating
-- note_pages but before completing the full schema.
alter table public.note_pages
  add column if not exists sync_updated_at timestamptz not null default now();

create table if not exists public.note_blocks (
  owner_id uuid not null references auth.users(id) on delete cascade,
  id text not null,
  page_id text not null,
  block_type text not null,
  data_json jsonb not null default '{}'::jsonb,
  order_index integer not null default 0,
  created_at timestamptz not null,
  updated_at timestamptz not null,
  primary key (owner_id, id),
  constraint note_blocks_page_fk
    foreign key (owner_id, page_id)
    references public.note_pages(owner_id, id)
    on delete cascade
);

create table if not exists public.note_attachments (
  owner_id uuid not null references auth.users(id) on delete cascade,
  id text not null,
  page_id text not null,
  block_id text,
  file_name text not null,
  mime_type text,
  storage_path text,
  size_bytes bigint,
  checksum text,
  created_at timestamptz not null,
  updated_at timestamptz not null,
  deleted_at timestamptz,
  primary key (owner_id, id),
  constraint note_attachments_page_fk
    foreign key (owner_id, page_id)
    references public.note_pages(owner_id, id)
    on delete cascade
);

create table if not exists public.note_links (
  owner_id uuid not null references auth.users(id) on delete cascade,
  id text not null,
  page_id text not null,
  target_type text not null,
  target_id text not null,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null,
  updated_at timestamptz not null,
  primary key (owner_id, id),
  constraint note_links_page_fk
    foreign key (owner_id, page_id)
    references public.note_pages(owner_id, id)
    on delete cascade,
  constraint note_links_unique_target unique (owner_id, page_id, target_type, target_id)
);

-- Tombstones prevent a device that has been offline for a long time from
-- recreating records that another device permanently deleted.
create table if not exists public.note_sync_tombstones (
  owner_id uuid not null references auth.users(id) on delete cascade,
  entity_type text not null,
  entity_id text not null,
  deleted_at timestamptz not null,
  updated_at timestamptz not null,
  primary key (owner_id, entity_type, entity_id)
);

create index if not exists note_categories_owner_updated_idx
  on public.note_categories(owner_id, updated_at);
create index if not exists note_pages_owner_updated_idx
  on public.note_pages(owner_id, updated_at);
create index if not exists note_pages_owner_sync_updated_idx
  on public.note_pages(owner_id, sync_updated_at);
create index if not exists note_pages_owner_category_idx
  on public.note_pages(owner_id, category_id, updated_at desc);
create index if not exists note_blocks_owner_updated_idx
  on public.note_blocks(owner_id, updated_at);
create index if not exists note_blocks_owner_page_order_idx
  on public.note_blocks(owner_id, page_id, order_index);
create index if not exists note_attachments_owner_updated_idx
  on public.note_attachments(owner_id, updated_at);
create index if not exists note_attachments_owner_page_idx
  on public.note_attachments(owner_id, page_id, deleted_at);
create index if not exists note_links_owner_updated_idx
  on public.note_links(owner_id, updated_at);
create index if not exists note_sync_tombstones_owner_updated_idx
  on public.note_sync_tombstones(owner_id, updated_at);

alter table public.note_categories enable row level security;
alter table public.note_pages enable row level security;
alter table public.note_blocks enable row level security;
alter table public.note_attachments enable row level security;
alter table public.note_links enable row level security;
alter table public.note_sync_tombstones enable row level security;

grant usage on schema public to authenticated;
grant select, insert, update, delete on
  public.note_categories,
  public.note_pages,
  public.note_blocks,
  public.note_attachments,
  public.note_links,
  public.note_sync_tombstones
  to authenticated;

drop policy if exists "notes_categories_owner_all" on public.note_categories;
create policy "notes_categories_owner_all" on public.note_categories
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));

drop policy if exists "notes_pages_owner_all" on public.note_pages;
create policy "notes_pages_owner_all" on public.note_pages
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));

drop policy if exists "notes_blocks_owner_all" on public.note_blocks;
create policy "notes_blocks_owner_all" on public.note_blocks
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));

drop policy if exists "notes_attachments_owner_all" on public.note_attachments;
create policy "notes_attachments_owner_all" on public.note_attachments
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));

drop policy if exists "notes_links_owner_all" on public.note_links;
create policy "notes_links_owner_all" on public.note_links
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));

drop policy if exists "notes_tombstones_owner_all" on public.note_sync_tombstones;
create policy "notes_tombstones_owner_all" on public.note_sync_tombstones
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));

-- Atomic page-block replacement avoids a partially uploaded rich-text page.
create or replace function public.notes_replace_page_blocks(
  p_page_id text,
  p_page_updated_at timestamptz,
  p_blocks jsonb
)
returns boolean
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_owner uuid := auth.uid();
begin
  if v_owner is null then
    raise exception 'Authentication is required for notes synchronization';
  end if;
  if jsonb_typeof(p_blocks) <> 'array' then
    raise exception 'p_blocks must be a JSON array';
  end if;
  if not exists (
    select 1
    from public.note_pages p
    where p.owner_id = v_owner
      and p.id = p_page_id
      and p.updated_at <= p_page_updated_at
  ) then
    return false;
  end if;

  insert into public.note_sync_tombstones (
    owner_id, entity_type, entity_id, deleted_at, updated_at
  )
  select v_owner, 'note_block', b.id, now(), now()
  from public.note_blocks b
  where b.owner_id = v_owner
    and b.page_id = p_page_id
    and not exists (
      select 1
      from jsonb_array_elements(p_blocks) incoming
      where incoming ->> 'id' = b.id
    )
  on conflict (owner_id, entity_type, entity_id)
  do update set deleted_at = excluded.deleted_at, updated_at = excluded.updated_at;

  update public.note_attachments a
  set block_id = null, updated_at = now()
  where a.owner_id = v_owner
    and a.page_id = p_page_id
    and a.block_id in (
      select b.id
      from public.note_blocks b
      where b.owner_id = v_owner
        and b.page_id = p_page_id
        and not exists (
          select 1
          from jsonb_array_elements(p_blocks) incoming
          where incoming ->> 'id' = b.id
        )
    );

  delete from public.note_blocks b
  where b.owner_id = v_owner
    and b.page_id = p_page_id
    and not exists (
      select 1
      from jsonb_array_elements(p_blocks) incoming
      where incoming ->> 'id' = b.id
    );

  insert into public.note_blocks (
    owner_id, id, page_id, block_type, data_json,
    order_index, created_at, updated_at
  )
  select
    v_owner,
    incoming ->> 'id',
    p_page_id,
    coalesce(incoming ->> 'block_type', 'paragraph'),
    coalesce(incoming -> 'data_json', '{}'::jsonb),
    coalesce((incoming ->> 'order_index')::integer, 0),
    (incoming ->> 'created_at')::timestamptz,
    (incoming ->> 'updated_at')::timestamptz
  from jsonb_array_elements(p_blocks) incoming
  on conflict (owner_id, id)
  do update set
    page_id = excluded.page_id,
    block_type = excluded.block_type,
    data_json = excluded.data_json,
    order_index = excluded.order_index,
    updated_at = excluded.updated_at
  where public.note_blocks.page_id = excluded.page_id
    and public.note_blocks.updated_at <= excluded.updated_at;

  delete from public.note_sync_tombstones t
  using jsonb_array_elements(p_blocks) incoming
  where t.owner_id = v_owner
    and t.entity_type = 'note_block'
    and t.entity_id = incoming ->> 'id';

  return true;
end;
$$;

create or replace function public.notes_server_time()
returns timestamptz
language sql
stable
security invoker
set search_path = public
as $$
  select now();
$$;

revoke all on function public.notes_replace_page_blocks(text, timestamptz, jsonb) from public, anon;
revoke all on function public.notes_server_time() from public, anon;
grant execute on function public.notes_replace_page_blocks(text, timestamptz, jsonb) to authenticated;
grant execute on function public.notes_server_time() to authenticated;

-- Private media. The first path segment is always the authenticated user id.
insert into storage.buckets (id, name, public, file_size_limit)
values ('notes-media', 'notes-media', false, 104857600)
on conflict (id) do update
set public = false, file_size_limit = excluded.file_size_limit;

drop policy if exists "notes_media_owner_select" on storage.objects;
create policy "notes_media_owner_select" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'notes-media'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

drop policy if exists "notes_media_owner_insert" on storage.objects;
create policy "notes_media_owner_insert" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'notes-media'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

drop policy if exists "notes_media_owner_update" on storage.objects;
create policy "notes_media_owner_update" on storage.objects
  for update to authenticated
  using (
    bucket_id = 'notes-media'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  )
  with check (
    bucket_id = 'notes-media'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

drop policy if exists "notes_media_owner_delete" on storage.objects;
create policy "notes_media_owner_delete" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'notes-media'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

commit;
