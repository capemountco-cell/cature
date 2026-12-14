-- Cature: private storage buckets, storage policies and realtime.
-- Every policy is named cature_* and pinned to a cature-* bucket, so other apps' buckets are unaffected.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('cature-shared', 'cature-shared', false, 31457280, array['image/jpeg', 'image/heic', 'image/heif']),
  ('cature-covers', 'cature-covers', false, 5242880, array['image/jpeg', 'image/heic', 'image/heif', 'image/png']),
  ('cature-avatars', 'cature-avatars', false, 2097152, array['image/jpeg', 'image/heic', 'image/heif', 'image/png']),
  ('cature-backups', 'cature-backups', false, 157286400,
     array['image/x-adobe-dng', 'image/jpeg', 'image/heic', 'image/heif', 'image/tiff', 'application/json', 'application/octet-stream']),
  ('cature-recipe-assets', 'cature-recipe-assets', false, 5242880, array['image/jpeg', 'image/png', 'application/json'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

-- cature-shared: {album_id}/{uploader_id}/{photo_id}.jpg|heic and {photo_id}_t.jpg
drop policy if exists cature_shared_select on storage.objects;
create policy cature_shared_select on storage.objects for select to authenticated
  using (bucket_id = 'cature-shared' and cature_private.can_view_shared_object(name));
drop policy if exists cature_shared_insert on storage.objects;
create policy cature_shared_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'cature-shared' and cature_private.can_upload_shared_object(name));
drop policy if exists cature_shared_delete on storage.objects;
create policy cature_shared_delete on storage.objects for delete to authenticated
  using (bucket_id = 'cature-shared' and cature_private.can_delete_shared_object(name));

-- cature-covers: {album_id}/cover.jpg - members read, the owner writes
drop policy if exists cature_covers_select on storage.objects;
create policy cature_covers_select on storage.objects for select to authenticated
  using (bucket_id = 'cature-covers' and cature_private.is_member(cature_private.try_uuid(split_part(name, '/', 1))));
drop policy if exists cature_covers_insert on storage.objects;
create policy cature_covers_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'cature-covers' and cature_private.is_owner(cature_private.try_uuid(split_part(name, '/', 1))));
drop policy if exists cature_covers_update on storage.objects;
create policy cature_covers_update on storage.objects for update to authenticated
  using (bucket_id = 'cature-covers' and cature_private.is_owner(cature_private.try_uuid(split_part(name, '/', 1))))
  with check (bucket_id = 'cature-covers' and cature_private.is_owner(cature_private.try_uuid(split_part(name, '/', 1))));
drop policy if exists cature_covers_delete on storage.objects;
create policy cature_covers_delete on storage.objects for delete to authenticated
  using (bucket_id = 'cature-covers' and cature_private.is_owner(cature_private.try_uuid(split_part(name, '/', 1))));

-- cature-avatars: {user_id}/... - yourself and people you share an album with read; only you write
drop policy if exists cature_avatars_select on storage.objects;
create policy cature_avatars_select on storage.objects for select to authenticated
  using (bucket_id = 'cature-avatars'
         and (split_part(name, '/', 1) = (select auth.uid())::text
              or cature_private.shares_album_with(cature_private.try_uuid(split_part(name, '/', 1)))));
drop policy if exists cature_avatars_insert on storage.objects;
create policy cature_avatars_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'cature-avatars' and split_part(name, '/', 1) = (select auth.uid())::text);
drop policy if exists cature_avatars_update on storage.objects;
create policy cature_avatars_update on storage.objects for update to authenticated
  using (bucket_id = 'cature-avatars' and split_part(name, '/', 1) = (select auth.uid())::text)
  with check (bucket_id = 'cature-avatars' and split_part(name, '/', 1) = (select auth.uid())::text);
drop policy if exists cature_avatars_delete on storage.objects;
create policy cature_avatars_delete on storage.objects for delete to authenticated
  using (bucket_id = 'cature-avatars' and split_part(name, '/', 1) = (select auth.uid())::text);

-- cature-backups and cature-recipe-assets: {user_id}/... - strictly private to the owner
drop policy if exists cature_private_buckets_select on storage.objects;
create policy cature_private_buckets_select on storage.objects for select to authenticated
  using (bucket_id in ('cature-backups', 'cature-recipe-assets') and split_part(name, '/', 1) = (select auth.uid())::text);
drop policy if exists cature_private_buckets_insert on storage.objects;
create policy cature_private_buckets_insert on storage.objects for insert to authenticated
  with check (bucket_id in ('cature-backups', 'cature-recipe-assets') and split_part(name, '/', 1) = (select auth.uid())::text);
drop policy if exists cature_private_buckets_update on storage.objects;
create policy cature_private_buckets_update on storage.objects for update to authenticated
  using (bucket_id in ('cature-backups', 'cature-recipe-assets') and split_part(name, '/', 1) = (select auth.uid())::text)
  with check (bucket_id in ('cature-backups', 'cature-recipe-assets') and split_part(name, '/', 1) = (select auth.uid())::text);
drop policy if exists cature_private_buckets_delete on storage.objects;
create policy cature_private_buckets_delete on storage.objects for delete to authenticated
  using (bucket_id in ('cature-backups', 'cature-recipe-assets') and split_part(name, '/', 1) = (select auth.uid())::text);

-- Realtime (postgres_changes). Row level security still applies to what each subscriber receives.
do $$
declare t text;
begin
  foreach t in array array['cature_albums', 'cature_album_members', 'cature_sharing_sessions', 'cature_shared_photos'] loop
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;
