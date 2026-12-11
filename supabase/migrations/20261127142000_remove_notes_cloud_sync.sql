-- Remove the Notes cloud schema and its access policies.
-- Note content and attachments are now device-local only.
--
-- Storage object binaries must be removed through the Supabase Storage API or
-- Studio, not by deleting rows from storage.objects. If the notes-media bucket
-- was created in an earlier deployment, empty/delete it in Studio after this
-- migration. The app no longer reads from or writes to that bucket.

begin;

drop policy if exists "notes_media_owner_select" on storage.objects;
drop policy if exists "notes_media_owner_insert" on storage.objects;
drop policy if exists "notes_media_owner_update" on storage.objects;
drop policy if exists "notes_media_owner_delete" on storage.objects;

drop function if exists public.notes_replace_page_blocks(text, timestamptz, jsonb);
drop function if exists public.notes_server_time();

drop table if exists public.note_attachments cascade;
drop table if exists public.note_blocks cascade;
drop table if exists public.note_links cascade;
drop table if exists public.note_pages cascade;
drop table if exists public.note_categories cascade;
drop table if exists public.note_sync_tombstones cascade;

commit;
