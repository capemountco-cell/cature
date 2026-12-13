-- Cature: schema, helper functions and row level security.
-- Everything is namespaced (cature_* in public, helpers in cature_private) so it can live in a
-- project shared with other apps without touching them.

create schema if not exists cature_private;
revoke all on schema cature_private from public;
grant usage on schema cature_private to authenticated, service_role;

-- ---------------------------------------------------------------------------------------------
-- Utilities
-- ---------------------------------------------------------------------------------------------
create or replace function cature_private.touch_updated_at() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.updated_at := now();
  return new;
end $$;

create or replace function cature_private.try_uuid(t text) returns uuid
language plpgsql immutable set search_path = '' as $$
begin
  return t::uuid;
exception when others then
  return null;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------------------------
create table if not exists public.cature_profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  display_name text not null default 'Photographer' check (char_length(display_name) between 1 and 40),
  avatar_path text check (avatar_path is null or char_length(avatar_path) <= 300),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
comment on table public.cature_profiles is 'cature: one row per Cature user (display name shown to people they share albums with). Created by cature_ensure_profile, never by an auth trigger.';

create table if not exists public.cature_user_preferences (
  user_id uuid primary key references auth.users (id) on delete cascade,
  data jsonb not null default '{}'::jsonb check (pg_column_size(data) <= 32768),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
comment on table public.cature_user_preferences is 'cature: optional synced app preferences. Owner-only RLS.';

create table if not exists public.cature_film_profiles (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users (id) on delete cascade,
  slug text not null check (slug ~ '^[a-z0-9._-]{1,64}$'),
  name text not null check (char_length(name) between 1 and 60),
  family text not null default 'custom' check (family in ('colorNegative', 'cinema', 'monochrome', 'cature', 'custom')),
  current_version integer not null default 1 check (current_version >= 1),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (owner_id, slug)
);
comment on table public.cature_film_profiles is 'cature: user-created film profiles (opt-in sync). Owner-only RLS.';

create table if not exists public.cature_film_profile_versions (
  id uuid primary key default gen_random_uuid(),
  film_profile_id uuid not null references public.cature_film_profiles (id) on delete cascade,
  version integer not null check (version >= 1),
  engine_version integer not null check (engine_version >= 1),
  definition jsonb not null check (pg_column_size(definition) <= 65536),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (film_profile_id, version)
);

create table if not exists public.cature_recipes (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users (id) on delete cascade,
  name text not null check (char_length(name) between 1 and 60),
  base_profile_id text not null check (char_length(base_profile_id) between 1 and 80),
  current_version integer not null default 1 check (current_version >= 1),
  share_code text unique check (share_code is null or share_code ~ '^[A-Za-z0-9_-]{16,43}$'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
comment on table public.cature_recipes is 'cature: photographic recipes (opt-in sync / online sharing). Owner-only RLS; shared ones are read through cature_get_shared_recipe.';

create table if not exists public.cature_recipe_versions (
  id uuid primary key default gen_random_uuid(),
  recipe_id uuid not null references public.cature_recipes (id) on delete cascade,
  version integer not null check (version >= 1),
  schema_version integer not null check (schema_version >= 1),
  engine_version integer not null check (engine_version >= 1),
  payload jsonb not null check (pg_column_size(payload) <= 65536),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (recipe_id, version)
);

create table if not exists public.cature_albums (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.cature_profiles (id) on delete cascade,
  title text not null check (char_length(title) between 1 and 80),
  cover_path text check (cover_path is null or char_length(cover_path) <= 300),
  reveal_at timestamptz,
  archived_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
comment on table public.cature_albums is 'cature: private shared film rolls. Visible to active members only. reveal_at delays when members can see each other''s photos (enforced in RLS).';

create table if not exists public.cature_album_members (
  album_id uuid not null references public.cature_albums (id) on delete cascade,
  user_id uuid not null references public.cature_profiles (id) on delete cascade,
  role text not null default 'member' check (role in ('owner', 'member')),
  joined_at timestamptz not null default now(),
  left_at timestamptz,
  removed_at timestamptz,
  removed_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (album_id, user_id)
);
comment on table public.cature_album_members is 'cature: album membership. Rows are written only by security-definer functions; a member is active while left_at and removed_at are both null.';

create table if not exists public.cature_album_invitations (
  id uuid primary key default gen_random_uuid(),
  album_id uuid not null references public.cature_albums (id) on delete cascade,
  created_by uuid not null references auth.users (id) on delete cascade,
  token_hash text not null unique check (token_hash ~ '^[0-9a-f]{64}$'),
  expires_at timestamptz not null,
  max_uses integer not null default 25 check (max_uses between 1 and 500),
  use_count integer not null default 0 check (use_count >= 0),
  revoked_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
comment on table public.cature_album_invitations is 'cature: invitation tokens, stored only as SHA-256 hashes. Service role only, via the cature-invite edge function; no client policies.';

create table if not exists public.cature_sharing_sessions (
  id uuid primary key default gen_random_uuid(),
  album_id uuid not null references public.cature_albums (id) on delete cascade,
  started_by uuid not null references public.cature_profiles (id) on delete cascade,
  duration_kind text not null check (duration_kind in ('one_hour', 'three_hours', 'six_hours', 'until_sunrise', 'twenty_four_hours', 'until_date', 'manual')),
  started_at timestamptz not null default now(),
  ends_at timestamptz,
  ended_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (ends_at is null or ends_at > started_at)
);
comment on table public.cature_sharing_sessions is 'cature: timed auto-sharing sessions. Rows are written by cature_start_session / cature_end_session.';

create table if not exists public.cature_shared_photos (
  id uuid primary key default gen_random_uuid(),
  album_id uuid not null references public.cature_albums (id) on delete cascade,
  session_id uuid references public.cature_sharing_sessions (id) on delete set null,
  uploader_id uuid not null references public.cature_profiles (id) on delete cascade,
  storage_path text not null unique check (char_length(storage_path) <= 300),
  thumb_path text check (thumb_path is null or char_length(thumb_path) <= 300),
  width integer check (width is null or width between 1 and 20000),
  height integer check (height is null or height between 1 and 20000),
  byte_size bigint check (byte_size is null or byte_size between 1 and 104857600),
  captured_at timestamptz,
  profile_name text check (profile_name is null or char_length(profile_name) <= 60),
  capture_format text check (capture_format is null or char_length(capture_format) <= 30),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (storage_path like album_id::text || '/' || uploader_id::text || '/%'),
  check (thumb_path is null or thumb_path like album_id::text || '/' || uploader_id::text || '/%')
);
comment on table public.cature_shared_photos is 'cature: rendered photos shared into an album (file in private bucket cature-shared). RAW originals are never uploaded here.';

create table if not exists public.cature_photo_metadata (
  photo_id uuid primary key references public.cature_shared_photos (id) on delete cascade,
  iso real,
  shutter_seconds double precision,
  aperture real,
  focal_length real,
  lens text check (lens is null or char_length(lens) <= 80),
  processing_mode text check (processing_mode is null or char_length(processing_mode) <= 40),
  white_balance_kelvin real,
  extra jsonb not null default '{}'::jsonb check (pg_column_size(extra) <= 8192),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
comment on table public.cature_photo_metadata is 'cature: optional capture metadata for a shared photo. Location is never stored unless the uploader put it in extra.';

create table if not exists public.cature_sync_records (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  entity_type text not null check (char_length(entity_type) between 1 and 40),
  entity_id uuid not null,
  version bigint not null default 1,
  payload jsonb not null default '{}'::jsonb check (pg_column_size(payload) <= 262144),
  deleted boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (user_id, entity_type, entity_id)
);
comment on table public.cature_sync_records is 'cature: opt-in cross-device sync of edits/rolls metadata. Owner-only RLS.';

create table if not exists public.cature_upload_jobs (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  album_id uuid references public.cature_albums (id) on delete cascade,
  photo_id uuid not null,
  status text not null default 'queued' check (status in ('queued', 'uploading', 'done', 'failed')),
  attempts integer not null default 0 check (attempts >= 0),
  last_error text check (last_error is null or char_length(last_error) <= 500),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
comment on table public.cature_upload_jobs is 'cature: optional server-side mirror of the device upload queue. Owner-only RLS.';

create table if not exists public.cature_user_entitlements (
  user_id uuid not null references auth.users (id) on delete cascade,
  entitlement text not null check (char_length(entitlement) between 1 and 40),
  source text not null default 'manual' check (char_length(source) <= 40),
  expires_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id, entitlement)
);
comment on table public.cature_user_entitlements is 'cature: reserved for future paid features. Clients can read their own rows; only the service role writes.';

-- Indexes on foreign keys / common filters
create index if not exists cature_film_profile_versions_profile_idx on public.cature_film_profile_versions (film_profile_id);
create index if not exists cature_recipes_owner_idx on public.cature_recipes (owner_id);
create index if not exists cature_recipe_versions_recipe_idx on public.cature_recipe_versions (recipe_id);
create index if not exists cature_albums_owner_idx on public.cature_albums (owner_id);
create index if not exists cature_album_members_user_idx on public.cature_album_members (user_id);
create index if not exists cature_album_members_removed_by_idx on public.cature_album_members (removed_by);
create index if not exists cature_album_invitations_album_idx on public.cature_album_invitations (album_id);
create index if not exists cature_album_invitations_created_by_idx on public.cature_album_invitations (created_by);
create index if not exists cature_sharing_sessions_album_idx on public.cature_sharing_sessions (album_id);
create index if not exists cature_sharing_sessions_started_by_idx on public.cature_sharing_sessions (started_by);
create index if not exists cature_shared_photos_album_idx on public.cature_shared_photos (album_id, created_at desc);
create index if not exists cature_shared_photos_session_idx on public.cature_shared_photos (session_id);
create index if not exists cature_shared_photos_uploader_idx on public.cature_shared_photos (uploader_id);
create index if not exists cature_upload_jobs_user_idx on public.cature_upload_jobs (user_id);
create index if not exists cature_upload_jobs_album_idx on public.cature_upload_jobs (album_id);

-- updated_at triggers
do $$
declare t text;
begin
  foreach t in array array['cature_profiles', 'cature_user_preferences', 'cature_film_profiles', 'cature_film_profile_versions',
    'cature_recipes', 'cature_recipe_versions', 'cature_albums', 'cature_album_members', 'cature_album_invitations',
    'cature_sharing_sessions', 'cature_shared_photos', 'cature_photo_metadata', 'cature_sync_records', 'cature_upload_jobs',
    'cature_user_entitlements']
  loop
    execute format('drop trigger if exists cature_touch_updated_at on public.%I', t);
    execute format('create trigger cature_touch_updated_at before update on public.%I for each row execute function cature_private.touch_updated_at()', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Authorization helpers (SECURITY DEFINER so policies can consult membership without recursion)
-- ---------------------------------------------------------------------------------------------
create or replace function cature_private.is_member(p_album uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.cature_album_members m
    where m.album_id = p_album and m.user_id = (select auth.uid()) and m.left_at is null and m.removed_at is null
  );
$$;

create or replace function cature_private.is_owner(p_album uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.cature_albums a where a.id = p_album and a.owner_id = (select auth.uid()));
$$;

create or replace function cature_private.shares_album_with(p_other uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.cature_album_members me
    join public.cature_album_members them on them.album_id = me.album_id
    where me.user_id = (select auth.uid()) and me.left_at is null and me.removed_at is null
      and them.user_id = p_other and them.left_at is null and them.removed_at is null
  );
$$;

create or replace function cature_private.album_is_open(p_album uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.cature_albums a where a.id = p_album and a.archived_at is null);
$$;

create or replace function cature_private.album_revealed(p_album uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.cature_albums a where a.id = p_album and (a.reveal_at is null or a.reveal_at <= now()));
$$;

create or replace function cature_private.session_is_active(p_session uuid, p_album uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.cature_sharing_sessions s
    where s.id = p_session and s.album_id = p_album and s.started_at <= now()
      and s.ended_at is null and (s.ends_at is null or s.ends_at > now())
  );
$$;

-- Storage object helpers. Object names in cature-shared are {album_id}/{uploader_id}/{file}.
create or replace function cature_private.can_view_shared_object(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select cature_private.is_member(cature_private.try_uuid(split_part(p_name, '/', 1)))
     and (split_part(p_name, '/', 2) = (select auth.uid())::text
          or cature_private.album_revealed(cature_private.try_uuid(split_part(p_name, '/', 1))));
$$;

create or replace function cature_private.can_upload_shared_object(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select split_part(p_name, '/', 2) = (select auth.uid())::text
     and split_part(p_name, '/', 3) <> '' and split_part(p_name, '/', 4) = ''
     and cature_private.is_member(cature_private.try_uuid(split_part(p_name, '/', 1)))
     and cature_private.album_is_open(cature_private.try_uuid(split_part(p_name, '/', 1)));
$$;

create or replace function cature_private.can_delete_shared_object(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select (split_part(p_name, '/', 2) = (select auth.uid())::text
          and cature_private.is_member(cature_private.try_uuid(split_part(p_name, '/', 1))))
      or cature_private.is_owner(cature_private.try_uuid(split_part(p_name, '/', 1)));
$$;

revoke all on all functions in schema cature_private from public;
grant execute on all functions in schema cature_private to authenticated, service_role;

-- ---------------------------------------------------------------------------------------------
-- Privileges: nothing for anon; authenticated gets only what the policies below are written for.
-- ---------------------------------------------------------------------------------------------
revoke all on public.cature_profiles, public.cature_user_preferences, public.cature_film_profiles, public.cature_film_profile_versions,
  public.cature_recipes, public.cature_recipe_versions, public.cature_albums, public.cature_album_members, public.cature_album_invitations,
  public.cature_sharing_sessions, public.cature_shared_photos, public.cature_photo_metadata, public.cature_sync_records,
  public.cature_upload_jobs, public.cature_user_entitlements from anon, authenticated;

grant select on public.cature_profiles to authenticated;
grant insert (id, display_name, avatar_path), update (display_name, avatar_path) on public.cature_profiles to authenticated;
grant select, insert, update, delete on public.cature_user_preferences, public.cature_film_profiles, public.cature_film_profile_versions,
  public.cature_recipe_versions, public.cature_sync_records, public.cature_upload_jobs to authenticated;
grant select, delete on public.cature_recipes to authenticated;
grant insert (id, owner_id, name, base_profile_id, current_version), update (name, base_profile_id, current_version) on public.cature_recipes to authenticated;
grant select on public.cature_albums, public.cature_album_members, public.cature_sharing_sessions, public.cature_user_entitlements to authenticated;
grant update (title, cover_path) on public.cature_albums to authenticated;
grant select, delete on public.cature_shared_photos to authenticated;
grant insert (id, album_id, session_id, uploader_id, storage_path, thumb_path, width, height, byte_size, captured_at, profile_name, capture_format)
  on public.cature_shared_photos to authenticated;
grant select, insert, update on public.cature_photo_metadata to authenticated;

-- ---------------------------------------------------------------------------------------------
-- Row level security
-- ---------------------------------------------------------------------------------------------
alter table public.cature_profiles enable row level security;
alter table public.cature_user_preferences enable row level security;
alter table public.cature_film_profiles enable row level security;
alter table public.cature_film_profile_versions enable row level security;
alter table public.cature_recipes enable row level security;
alter table public.cature_recipe_versions enable row level security;
alter table public.cature_albums enable row level security;
alter table public.cature_album_members enable row level security;
alter table public.cature_album_invitations enable row level security;
alter table public.cature_sharing_sessions enable row level security;
alter table public.cature_shared_photos enable row level security;
alter table public.cature_photo_metadata enable row level security;
alter table public.cature_sync_records enable row level security;
alter table public.cature_upload_jobs enable row level security;
alter table public.cature_user_entitlements enable row level security;

-- profiles: yourself, plus people you currently share an album with
drop policy if exists cature_profiles_select on public.cature_profiles;
create policy cature_profiles_select on public.cature_profiles for select to authenticated
  using (id = (select auth.uid()) or cature_private.shares_album_with(id));
drop policy if exists cature_profiles_insert on public.cature_profiles;
create policy cature_profiles_insert on public.cature_profiles for insert to authenticated with check (id = (select auth.uid()));
drop policy if exists cature_profiles_update on public.cature_profiles;
create policy cature_profiles_update on public.cature_profiles for update to authenticated
  using (id = (select auth.uid())) with check (id = (select auth.uid()));

-- owner-only tables
drop policy if exists cature_user_preferences_own on public.cature_user_preferences;
create policy cature_user_preferences_own on public.cature_user_preferences for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
drop policy if exists cature_film_profiles_own on public.cature_film_profiles;
create policy cature_film_profiles_own on public.cature_film_profiles for all to authenticated
  using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
drop policy if exists cature_film_profile_versions_own on public.cature_film_profile_versions;
create policy cature_film_profile_versions_own on public.cature_film_profile_versions for all to authenticated
  using (exists (select 1 from public.cature_film_profiles p where p.id = film_profile_id and p.owner_id = (select auth.uid())))
  with check (exists (select 1 from public.cature_film_profiles p where p.id = film_profile_id and p.owner_id = (select auth.uid())));
drop policy if exists cature_recipes_own on public.cature_recipes;
create policy cature_recipes_own on public.cature_recipes for all to authenticated
  using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
drop policy if exists cature_recipe_versions_own on public.cature_recipe_versions;
create policy cature_recipe_versions_own on public.cature_recipe_versions for all to authenticated
  using (exists (select 1 from public.cature_recipes r where r.id = recipe_id and r.owner_id = (select auth.uid())))
  with check (exists (select 1 from public.cature_recipes r where r.id = recipe_id and r.owner_id = (select auth.uid())));
drop policy if exists cature_sync_records_own on public.cature_sync_records;
create policy cature_sync_records_own on public.cature_sync_records for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
drop policy if exists cature_upload_jobs_own on public.cature_upload_jobs;
create policy cature_upload_jobs_own on public.cature_upload_jobs for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
drop policy if exists cature_user_entitlements_select on public.cature_user_entitlements;
create policy cature_user_entitlements_select on public.cature_user_entitlements for select to authenticated
  using (user_id = (select auth.uid()));

-- albums: active members read; the owner may rename / set the cover. Create, archive, reveal and delete go through functions.
drop policy if exists cature_albums_select on public.cature_albums;
create policy cature_albums_select on public.cature_albums for select to authenticated using (cature_private.is_member(id));
drop policy if exists cature_albums_update on public.cature_albums;
create policy cature_albums_update on public.cature_albums for update to authenticated
  using (owner_id = (select auth.uid()) and cature_private.is_member(id)) with check (owner_id = (select auth.uid()));

-- members: active members see the roster; everyone sees their own row (so a removed member learns they were removed). No client writes.
drop policy if exists cature_album_members_select on public.cature_album_members;
create policy cature_album_members_select on public.cature_album_members for select to authenticated
  using (user_id = (select auth.uid()) or cature_private.is_member(album_id));

-- invitations: RLS enabled with no policies = no client access at all.

-- sessions: members read. Writes go through cature_start_session / cature_end_session.
drop policy if exists cature_sharing_sessions_select on public.cature_sharing_sessions;
create policy cature_sharing_sessions_select on public.cature_sharing_sessions for select to authenticated using (cature_private.is_member(album_id));

-- shared photos
drop policy if exists cature_shared_photos_select on public.cature_shared_photos;
create policy cature_shared_photos_select on public.cature_shared_photos for select to authenticated
  using (cature_private.is_member(album_id) and (uploader_id = (select auth.uid()) or cature_private.album_revealed(album_id)));
drop policy if exists cature_shared_photos_insert on public.cature_shared_photos;
create policy cature_shared_photos_insert on public.cature_shared_photos for insert to authenticated
  with check (uploader_id = (select auth.uid())
              and cature_private.is_member(album_id)
              and cature_private.album_is_open(album_id)
              and (session_id is null or cature_private.session_is_active(session_id, album_id)));
drop policy if exists cature_shared_photos_delete on public.cature_shared_photos;
create policy cature_shared_photos_delete on public.cature_shared_photos for delete to authenticated
  using ((uploader_id = (select auth.uid()) and cature_private.is_member(album_id)) or cature_private.is_owner(album_id));

-- photo metadata follows the photo (the sub-select is itself filtered by the photo's RLS)
drop policy if exists cature_photo_metadata_select on public.cature_photo_metadata;
create policy cature_photo_metadata_select on public.cature_photo_metadata for select to authenticated
  using (exists (select 1 from public.cature_shared_photos p where p.id = photo_id));
drop policy if exists cature_photo_metadata_insert on public.cature_photo_metadata;
create policy cature_photo_metadata_insert on public.cature_photo_metadata for insert to authenticated
  with check (exists (select 1 from public.cature_shared_photos p where p.id = photo_id and p.uploader_id = (select auth.uid())));
drop policy if exists cature_photo_metadata_update on public.cature_photo_metadata;
create policy cature_photo_metadata_update on public.cature_photo_metadata for update to authenticated
  using (exists (select 1 from public.cature_shared_photos p where p.id = photo_id and p.uploader_id = (select auth.uid())))
  with check (exists (select 1 from public.cature_shared_photos p where p.id = photo_id and p.uploader_id = (select auth.uid())));
