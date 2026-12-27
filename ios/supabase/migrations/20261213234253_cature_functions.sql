-- Cature: client RPCs and service-role-only internals.

-- Creates (or renames) the caller's profile. Called after sign-in; never triggered from auth.users.
create or replace function public.cature_ensure_profile(display_name text default null)
returns public.cature_profiles
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_name text := nullif(btrim(coalesce(display_name, '')), '');
  v_row public.cature_profiles;
begin
  if v_uid is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  if v_name is not null then v_name := left(v_name, 40); end if;
  insert into public.cature_profiles as p (id, display_name)
  values (v_uid, coalesce(v_name, 'Photographer'))
  on conflict (id) do update set display_name = coalesce(v_name, p.display_name)
  returning * into v_row;
  return v_row;
end $$;

create or replace function public.cature_create_album(title text, reveal_at timestamptz default null)
returns public.cature_albums
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_title text := left(btrim(coalesce(title, '')), 80);
  v_row public.cature_albums;
begin
  if v_uid is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  if v_title = '' then raise exception 'title required' using errcode = '22023'; end if;
  if reveal_at is not null and reveal_at > now() + interval '366 days' then
    raise exception 'reveal_at too far in the future' using errcode = '22023';
  end if;
  if (select count(*) from public.cature_albums a where a.owner_id = v_uid) >= 500 then
    raise exception 'album limit reached' using errcode = '53400';
  end if;
  insert into public.cature_profiles (id) values (v_uid) on conflict (id) do nothing;
  insert into public.cature_albums (owner_id, title, reveal_at) values (v_uid, v_title, reveal_at) returning * into v_row;
  insert into public.cature_album_members (album_id, user_id, role) values (v_row.id, v_uid, 'owner');
  return v_row;
end $$;

create or replace function public.cature_leave_album(album uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := auth.uid();
begin
  if v_uid is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  if exists (select 1 from public.cature_albums a where a.id = album and a.owner_id = v_uid) then
    raise exception 'the owner cannot leave; delete the album instead' using errcode = '42501';
  end if;
  update public.cature_album_members m set left_at = now()
   where m.album_id = album and m.user_id = v_uid and m.left_at is null and m.removed_at is null;
  update public.cature_sharing_sessions s set ended_at = now()
   where s.album_id = album and s.started_by = v_uid and s.ended_at is null;
end $$;

create or replace function public.cature_remove_member(album uuid, member uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := auth.uid();
begin
  if v_uid is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  if not exists (select 1 from public.cature_albums a where a.id = album and a.owner_id = v_uid) then
    raise exception 'only the album owner can remove members' using errcode = '42501';
  end if;
  if member = v_uid then raise exception 'the owner cannot be removed' using errcode = '22023'; end if;
  update public.cature_album_members m set removed_at = now(), removed_by = v_uid
   where m.album_id = album and m.user_id = member and m.removed_at is null;
  update public.cature_sharing_sessions s set ended_at = now()
   where s.album_id = album and s.started_by = member and s.ended_at is null;
end $$;

create or replace function public.cature_archive_album(album uuid, archived boolean default true)
returns public.cature_albums
language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := auth.uid(); v_row public.cature_albums;
begin
  if v_uid is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  update public.cature_albums a set archived_at = case when archived then coalesce(a.archived_at, now()) else null end
   where a.id = album and a.owner_id = v_uid returning * into v_row;
  if v_row.id is null then raise exception 'only the album owner can archive it' using errcode = '42501'; end if;
  if archived then
    update public.cature_sharing_sessions s set ended_at = now() where s.album_id = album and s.ended_at is null;
  end if;
  return v_row;
end $$;

create or replace function public.cature_set_album_reveal(album uuid, reveal_at timestamptz)
returns public.cature_albums
language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := auth.uid(); v_row public.cature_albums;
begin
  if v_uid is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  if reveal_at is not null and reveal_at > now() + interval '366 days' then
    raise exception 'reveal_at too far in the future' using errcode = '22023';
  end if;
  update public.cature_albums a set reveal_at = cature_set_album_reveal.reveal_at
   where a.id = album and a.owner_id = v_uid returning * into v_row;
  if v_row.id is null then raise exception 'only the album owner can change the reveal time' using errcode = '42501'; end if;
  return v_row;
end $$;

-- Starts an auto-sharing session for the caller in an album (ending any earlier one of theirs).
-- started_at is always the server clock; ends_at null = until ended manually.
create or replace function public.cature_start_session(album uuid, duration_kind text, ends_at timestamptz default null)
returns public.cature_sharing_sessions
language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := auth.uid(); v_row public.cature_sharing_sessions; v_end timestamptz := ends_at;
begin
  if v_uid is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  if not cature_private.is_member(album) then raise exception 'not a member of this album' using errcode = '42501'; end if;
  if not cature_private.album_is_open(album) then raise exception 'album is archived' using errcode = '42501'; end if;
  v_end := case duration_kind
    when 'one_hour' then now() + interval '1 hour'
    when 'three_hours' then now() + interval '3 hours'
    when 'six_hours' then now() + interval '6 hours'
    when 'twenty_four_hours' then now() + interval '24 hours'
    when 'manual' then null
    else v_end end;
  if duration_kind in ('until_sunrise', 'until_date') then
    if v_end is null or v_end <= now() + interval '30 seconds' or v_end > now() + interval '31 days' then
      raise exception 'ends_at must be between now and 31 days from now' using errcode = '22023';
    end if;
  end if;
  update public.cature_sharing_sessions s set ended_at = now()
   where s.album_id = album and s.started_by = v_uid and s.ended_at is null;
  insert into public.cature_sharing_sessions (album_id, started_by, duration_kind, ends_at)
  values (album, v_uid, duration_kind, v_end) returning * into v_row;
  return v_row;
end $$;

create or replace function public.cature_end_session(session uuid)
returns public.cature_sharing_sessions
language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := auth.uid(); v_row public.cature_sharing_sessions;
begin
  if v_uid is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  update public.cature_sharing_sessions s set ended_at = coalesce(s.ended_at, now())
   where s.id = session and (s.started_by = v_uid or cature_private.is_owner(s.album_id))
   returning * into v_row;
  if v_row.id is null then raise exception 'session not found or not yours to end' using errcode = '42501'; end if;
  return v_row;
end $$;

-- Online recipe sharing: the owner gets an unguessable code; anyone signed in who has the code can read that recipe.
create or replace function public.cature_share_recipe(recipe uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := auth.uid(); v_code text;
begin
  if v_uid is null then raise exception 'not authenticated' using errcode = '28000'; end if;
  select r.share_code into v_code from public.cature_recipes r where r.id = recipe and r.owner_id = v_uid;
  if not found then raise exception 'recipe not found' using errcode = '42501'; end if;
  if v_code is null then
    v_code := left(replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''), 32);
    update public.cature_recipes r set share_code = v_code where r.id = recipe;
  end if;
  return v_code;
end $$;

create or replace function public.cature_get_shared_recipe(code text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select v.payload
  from public.cature_recipes r
  join public.cature_recipe_versions v on v.recipe_id = r.id and v.version = r.current_version
  where auth.uid() is not null and code is not null and r.share_code = code;
$$;

-- ---------------------------------------------------------------------------------------------
-- Service-role-only internals, called by the cature-* edge functions
-- ---------------------------------------------------------------------------------------------

-- Atomically redeems an invitation. Returns no row on any failure (unknown / expired / revoked / used up /
-- album archived / user was removed by the owner) so callers can answer with one constant-shape error.
create or replace function public.cature_redeem_invitation(p_token_hash text, p_user uuid)
returns table (album_id uuid, title text)
language plpgsql security definer set search_path = '' as $$
declare v_inv public.cature_album_invitations; v_album public.cature_albums; v_member public.cature_album_members;
begin
  select * into v_inv from public.cature_album_invitations i where i.token_hash = p_token_hash for update;
  if not found or v_inv.revoked_at is not null or v_inv.expires_at <= now() or v_inv.use_count >= v_inv.max_uses then return; end if;
  select * into v_album from public.cature_albums a where a.id = v_inv.album_id;
  if not found or v_album.archived_at is not null then return; end if;
  select * into v_member from public.cature_album_members m where m.album_id = v_inv.album_id and m.user_id = p_user;
  if found then
    if v_member.removed_at is not null then return; end if;           -- removed by the owner: an invite does not undo that
    if v_member.left_at is not null then
      update public.cature_album_members m set left_at = null, joined_at = now()
       where m.album_id = v_inv.album_id and m.user_id = p_user;
      update public.cature_album_invitations i set use_count = i.use_count + 1 where i.id = v_inv.id;
    end if;                                                            -- already an active member: succeed without spending a use
  else
    if (select count(*) from public.cature_album_members m where m.album_id = v_inv.album_id and m.left_at is null and m.removed_at is null) >= 200 then
      return;
    end if;
    insert into public.cature_profiles (id) values (p_user) on conflict (id) do nothing;
    insert into public.cature_album_members (album_id, user_id, role) values (v_inv.album_id, p_user, 'member');
    update public.cature_album_invitations i set use_count = i.use_count + 1 where i.id = v_inv.id;
  end if;
  album_id := v_album.id; title := v_album.title;
  return next;
end $$;

-- Every storage object that belongs to an album (photos, thumbnails, cover).
create or replace function public.cature_list_album_objects(p_album uuid)
returns table (bucket_id text, name text)
language sql stable security definer set search_path = '' as $$
  select o.bucket_id, o.name from storage.objects o
  where o.bucket_id in ('cature-shared', 'cature-covers') and o.name like p_album::text || '/%';
$$;

-- Every storage object that belongs to a user: their uploads, everything in albums they own, and their private folders.
create or replace function public.cature_list_user_objects(p_user uuid)
returns table (bucket_id text, name text)
language sql stable security definer set search_path = '' as $$
  select o.bucket_id, o.name from storage.objects o
  where (o.bucket_id = 'cature-shared' and split_part(o.name, '/', 2) = p_user::text)
     or (o.bucket_id in ('cature-shared', 'cature-covers')
         and exists (select 1 from public.cature_albums a where a.owner_id = p_user and o.name like a.id::text || '/%'))
     or (o.bucket_id in ('cature-avatars', 'cature-backups', 'cature-recipe-assets') and o.name like p_user::text || '/%');
$$;

-- Removes every Cature row that belongs to a user (albums they own cascade to members, sessions and photos).
create or replace function public.cature_delete_user_data(p_user uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.cature_album_invitations where created_by = p_user;
  delete from public.cature_albums where owner_id = p_user;
  delete from public.cature_shared_photos where uploader_id = p_user;
  delete from public.cature_album_members where user_id = p_user;
  delete from public.cature_sharing_sessions where started_by = p_user;
  delete from public.cature_user_preferences where user_id = p_user;
  delete from public.cature_film_profiles where owner_id = p_user;
  delete from public.cature_recipes where owner_id = p_user;
  delete from public.cature_sync_records where user_id = p_user;
  delete from public.cature_upload_jobs where user_id = p_user;
  delete from public.cature_user_entitlements where user_id = p_user;
  delete from public.cature_profiles where id = p_user;
end $$;

-- Execute privileges: nothing for anon/public; client RPCs for authenticated; internals for service_role only.
revoke all on function public.cature_ensure_profile(text), public.cature_create_album(text, timestamptz), public.cature_leave_album(uuid),
  public.cature_remove_member(uuid, uuid), public.cature_archive_album(uuid, boolean), public.cature_set_album_reveal(uuid, timestamptz),
  public.cature_start_session(uuid, text, timestamptz), public.cature_end_session(uuid), public.cature_share_recipe(uuid),
  public.cature_get_shared_recipe(text), public.cature_redeem_invitation(text, uuid), public.cature_list_album_objects(uuid),
  public.cature_list_user_objects(uuid), public.cature_delete_user_data(uuid) from public, anon, authenticated;

grant execute on function public.cature_ensure_profile(text), public.cature_create_album(text, timestamptz), public.cature_leave_album(uuid),
  public.cature_remove_member(uuid, uuid), public.cature_archive_album(uuid, boolean), public.cature_set_album_reveal(uuid, timestamptz),
  public.cature_start_session(uuid, text, timestamptz), public.cature_end_session(uuid), public.cature_share_recipe(uuid),
  public.cature_get_shared_recipe(text) to authenticated, service_role;

grant execute on function public.cature_redeem_invitation(text, uuid), public.cature_list_album_objects(uuid),
  public.cature_list_user_objects(uuid), public.cature_delete_user_data(uuid) to service_role;
