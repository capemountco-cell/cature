-- Cature row level security tests.
-- Runs entirely inside one transaction and rolls back: nothing it creates survives.
-- Usage: psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f rls_test.sql   (or paste into the SQL editor)
-- Any failed assertion raises an exception; success ends with the row "CATURE RLS TESTS PASSED".
begin;

do $test$
#variable_conflict use_variable
declare
  owner_id uuid := gen_random_uuid();
  member_id uuid := gen_random_uuid();
  outsider_id uuid := gen_random_uuid();
  removed_id uuid := gen_random_uuid();
  v_album uuid;
  v_album2 uuid;
  v_session uuid;
  v_expired uuid := gen_random_uuid();
  v_photo_owner uuid := gen_random_uuid();
  v_photo_member uuid := gen_random_uuid();
  n integer;
  ok boolean;
  tok text := encode(sha256('test-token'::bytea), 'hex');
  r record;
begin
  -- ---------- fixtures (as the privileged test runner) ----------
  insert into auth.users (id, instance_id, aud, role, email, created_at, updated_at)
  select u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'cature-test-' || u || '@example.invalid', now(), now()
  from unnest(array[owner_id, member_id, outsider_id, removed_id]) u;

  -- helper notation: become(user) = two set_config calls, local to this transaction
  -- ---------- owner creates an album ----------
  perform set_config('request.jwt.claims', json_build_object('sub', owner_id, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
  perform public.cature_ensure_profile('Owner');
  select id into v_album from public.cature_create_album('Tonight');
  if v_album is null then raise exception 'FAIL create_album returned nothing'; end if;
  select count(*) into n from public.cature_album_members where album_id = v_album and user_id = owner_id and role = 'owner';
  if n <> 1 then raise exception 'FAIL owner membership not created'; end if;

  -- a user cannot grant themselves (or anyone) membership directly
  perform set_config('request.jwt.claims', json_build_object('sub', outsider_id, 'role', 'authenticated')::text, true);
  perform public.cature_ensure_profile('Outsider');
  ok := false;
  begin
    insert into public.cature_album_members (album_id, user_id, role) values (v_album, outsider_id, 'owner');
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL outsider inserted a membership row'; end if;
  ok := false;
  begin
    update public.cature_album_members set role = 'owner' where user_id = outsider_id;
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL client could update membership rows'; end if;

  -- outsiders see nothing
  select count(*) into n from public.cature_albums where id = v_album;
  if n <> 0 then raise exception 'FAIL outsider can read album'; end if;
  select count(*) into n from public.cature_album_members where album_id = v_album;
  if n <> 0 then raise exception 'FAIL outsider can read members'; end if;
  select count(*) into n from public.cature_profiles where id = owner_id;
  if n <> 0 then raise exception 'FAIL outsider can read a stranger''s profile'; end if;

  -- invitations are not readable or writable by clients at all
  ok := false;
  begin
    select count(*) into n from public.cature_album_invitations;
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL client could select invitations'; end if;
  ok := false;
  begin
    perform * from public.cature_redeem_invitation(tok, outsider_id);
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL client could call the service-only redeem function'; end if;
  ok := false;
  begin
    perform public.cature_delete_user_data(owner_id);
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL client could call cature_delete_user_data'; end if;

  -- ---------- invitation redemption (service side) ----------
  perform set_config('role', 'postgres', true);
  insert into public.cature_album_invitations (album_id, created_by, token_hash, expires_at, max_uses)
  values (v_album, owner_id, tok, now() + interval '1 hour', 2);
  select count(*) into n from public.cature_redeem_invitation(tok, member_id);
  if n <> 1 then raise exception 'FAIL valid invitation was not redeemed'; end if;
  select count(*) into n from public.cature_redeem_invitation(tok, member_id);
  if n <> 1 then raise exception 'FAIL re-redeeming as an active member should succeed'; end if;
  select use_count into n from public.cature_album_invitations where token_hash = tok;
  if n <> 1 then raise exception 'FAIL re-redeeming spent a second use (use_count=%)', n; end if;
  select count(*) into n from public.cature_redeem_invitation(tok, removed_id);
  if n <> 1 then raise exception 'FAIL second user could not redeem'; end if;
  select count(*) into n from public.cature_redeem_invitation(tok, outsider_id);
  if n <> 0 then raise exception 'FAIL invitation exceeded max_uses'; end if;
  select count(*) into n from public.cature_redeem_invitation(encode(sha256('wrong'::bytea), 'hex'), outsider_id);
  if n <> 0 then raise exception 'FAIL unknown token redeemed'; end if;
  update public.cature_album_invitations set max_uses = 50, expires_at = now() - interval '1 minute' where token_hash = tok;
  select count(*) into n from public.cature_redeem_invitation(tok, outsider_id);
  if n <> 0 then raise exception 'FAIL expired invitation redeemed'; end if;
  update public.cature_album_invitations set expires_at = now() + interval '1 hour', revoked_at = now() where token_hash = tok;
  select count(*) into n from public.cature_redeem_invitation(tok, outsider_id);
  if n <> 0 then raise exception 'FAIL revoked invitation redeemed'; end if;
  update public.cature_album_invitations set revoked_at = null where token_hash = tok;

  -- ---------- members can read ----------
  perform set_config('request.jwt.claims', json_build_object('sub', member_id, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
  select count(*) into n from public.cature_albums where id = v_album;
  if n <> 1 then raise exception 'FAIL member cannot read album'; end if;
  select count(*) into n from public.cature_album_members where album_id = v_album;
  if n <> 3 then raise exception 'FAIL member should see 3 members, saw %', n; end if;
  select count(*) into n from public.cature_profiles where id = owner_id;
  if n <> 1 then raise exception 'FAIL member cannot read co-member profile'; end if;
  -- members cannot retitle, re-own, archive or change the reveal time
  update public.cature_albums set title = 'hacked' where id = v_album;
  get diagnostics n = row_count;
  if n <> 0 then raise exception 'FAIL non-owner renamed the album'; end if;
  ok := false;
  begin
    update public.cature_albums set owner_id = member_id where id = v_album;
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL client could change owner_id'; end if;
  ok := false;
  begin
    perform public.cature_archive_album(v_album);
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL non-owner archived the album'; end if;
  ok := false;
  begin
    perform public.cature_remove_member(v_album, owner_id);
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL non-owner removed a member'; end if;

  -- ---------- sessions and uploads ----------
  select id into v_session from public.cature_start_session(v_album, 'one_hour');
  if v_session is null then raise exception 'FAIL member could not start a session'; end if;
  ok := false;
  begin
    insert into public.cature_sharing_sessions (album_id, started_by, duration_kind) values (v_album, member_id, 'manual');
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL client inserted a session row directly'; end if;

  insert into public.cature_shared_photos (id, album_id, session_id, uploader_id, storage_path)
  values (v_photo_member, v_album, v_session, member_id, v_album || '/' || member_id || '/' || v_photo_member || '.jpg');
  -- cannot upload as someone else
  ok := false;
  begin
    insert into public.cature_shared_photos (album_id, uploader_id, storage_path)
    values (v_album, owner_id, v_album || '/' || owner_id || '/x.jpg');
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL member uploaded as another user'; end if;
  -- path must sit inside the uploader's own folder of that album
  ok := false;
  begin
    insert into public.cature_shared_photos (album_id, uploader_id, storage_path)
    values (v_album, member_id, v_album || '/' || owner_id || '/y.jpg');
  exception when check_violation then ok := true;
  end;
  if not ok then raise exception 'FAIL storage_path outside own folder accepted'; end if;

  -- an expired session rejects uploads
  perform set_config('role', 'postgres', true);
  insert into public.cature_sharing_sessions (id, album_id, started_by, duration_kind, started_at, ends_at)
  values (v_expired, v_album, member_id, 'one_hour', now() - interval '2 hours', now() - interval '1 hour');
  perform set_config('role', 'authenticated', true);
  ok := false;
  begin
    insert into public.cature_shared_photos (album_id, session_id, uploader_id, storage_path)
    values (v_album, v_expired, member_id, v_album || '/' || member_id || '/late.jpg');
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL upload into an expired session accepted'; end if;
  -- an ended session rejects uploads too
  perform public.cature_end_session(v_session);
  ok := false;
  begin
    insert into public.cature_shared_photos (album_id, session_id, uploader_id, storage_path)
    values (v_album, v_session, member_id, v_album || '/' || member_id || '/late2.jpg');
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL upload into an ended session accepted'; end if;

  -- outsider cannot upload, even manually
  perform set_config('request.jwt.claims', json_build_object('sub', outsider_id, 'role', 'authenticated')::text, true);
  ok := false;
  begin
    insert into public.cature_shared_photos (album_id, uploader_id, storage_path)
    values (v_album, outsider_id, v_album || '/' || outsider_id || '/z.jpg');
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL outsider uploaded a photo'; end if;
  select count(*) into n from public.cature_shared_photos where album_id = v_album;
  if n <> 0 then raise exception 'FAIL outsider can read photos'; end if;
  ok := false;
  begin
    perform public.cature_start_session(v_album, 'manual');
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL outsider started a session'; end if;

  -- ---------- delayed reveal ----------
  perform set_config('request.jwt.claims', json_build_object('sub', owner_id, 'role', 'authenticated')::text, true);
  insert into public.cature_shared_photos (id, album_id, uploader_id, storage_path)
  values (v_photo_owner, v_album, owner_id, v_album || '/' || owner_id || '/' || v_photo_owner || '.jpg');
  select count(*) into n from public.cature_shared_photos where album_id = v_album;
  if n <> 2 then raise exception 'FAIL owner should see 2 photos before reveal is set, saw %', n; end if;
  perform public.cature_set_album_reveal(v_album, now() + interval '6 hours');
  select count(*) into n from public.cature_shared_photos where album_id = v_album;
  if n <> 1 then raise exception 'FAIL reveal_at should hide the other member''s photo from the owner, saw %', n; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', member_id, 'role', 'authenticated')::text, true);
  select count(*) into n from public.cature_shared_photos where album_id = v_album;
  if n <> 1 then raise exception 'FAIL member should only see their own photo before reveal, saw %', n; end if;
  select count(*) into n from public.cature_shared_photos where id = v_photo_owner;
  if n <> 0 then raise exception 'FAIL member can read an unrevealed photo by id'; end if;
  ok := false;
  begin
    perform public.cature_set_album_reveal(v_album, null);
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL member changed the reveal time'; end if;

  -- ---------- storage policies ----------
  perform set_config('role', 'postgres', true);
  insert into storage.objects (bucket_id, name) values
    ('cature-shared', v_album || '/' || owner_id || '/' || v_photo_owner || '.jpg'),
    ('cature-shared', v_album || '/' || member_id || '/' || v_photo_member || '.jpg'),
    ('cature-backups', owner_id || '/raw.dng');
  perform set_config('role', 'authenticated', true);
  -- member, before reveal: only their own object
  select count(*) into n from storage.objects where bucket_id = 'cature-shared' and name like v_album || '/%';
  if n <> 1 then raise exception 'FAIL storage: member should see only own object before reveal, saw %', n; end if;
  select count(*) into n from storage.objects where bucket_id = 'cature-backups' and name like owner_id || '/%';
  if n <> 0 then raise exception 'FAIL storage: member can read another user''s backup'; end if;
  -- member may upload into own folder only
  insert into storage.objects (bucket_id, name) values ('cature-shared', v_album || '/' || member_id || '/new.jpg');
  ok := false;
  begin
    insert into storage.objects (bucket_id, name) values ('cature-shared', v_album || '/' || owner_id || '/spoof.jpg');
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL storage: member uploaded into another user''s folder'; end if;
  -- outsider: nothing readable, nothing writable
  perform set_config('request.jwt.claims', json_build_object('sub', outsider_id, 'role', 'authenticated')::text, true);
  select count(*) into n from storage.objects where bucket_id like 'cature-%';
  if n <> 0 then raise exception 'FAIL storage: outsider can list % cature objects', n; end if;
  ok := false;
  begin
    insert into storage.objects (bucket_id, name) values ('cature-shared', v_album || '/' || outsider_id || '/a.jpg');
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL storage: outsider uploaded into the album'; end if;
  ok := false;
  begin
    insert into storage.objects (bucket_id, name) values ('cature-covers', v_album || '/cover.jpg');
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL storage: outsider wrote an album cover'; end if;
  -- (Deletes cannot be exercised in SQL: Supabase blocks direct deletes on storage tables. The delete policy uses the
  --  same helper style and is checked through the Storage API.)

  -- after reveal the member sees everything
  perform set_config('request.jwt.claims', json_build_object('sub', owner_id, 'role', 'authenticated')::text, true);
  perform public.cature_set_album_reveal(v_album, null);
  perform set_config('request.jwt.claims', json_build_object('sub', member_id, 'role', 'authenticated')::text, true);
  select count(*) into n from public.cature_shared_photos where album_id = v_album;
  if n <> 2 then raise exception 'FAIL member should see both photos after reveal, saw %', n; end if;
  select count(*) into n from storage.objects where bucket_id = 'cature-shared' and name like v_album || '/%';
  if n <> 3 then raise exception 'FAIL storage: member should see 3 objects after reveal, saw %', n; end if;
  -- a member cannot delete someone else's photo; the uploader can delete their own
  delete from public.cature_shared_photos where id = v_photo_owner;
  get diagnostics n = row_count;
  if n <> 0 then raise exception 'FAIL member deleted another member''s photo'; end if;

  -- ---------- removed members lose access and cannot come back with an invite ----------
  perform set_config('request.jwt.claims', json_build_object('sub', removed_id, 'role', 'authenticated')::text, true);
  select count(*) into n from public.cature_shared_photos where album_id = v_album;
  if n <> 2 then raise exception 'FAIL second member should see photos before removal'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', owner_id, 'role', 'authenticated')::text, true);
  perform public.cature_remove_member(v_album, removed_id);
  perform set_config('request.jwt.claims', json_build_object('sub', removed_id, 'role', 'authenticated')::text, true);
  select count(*) into n from public.cature_albums where id = v_album;
  if n <> 0 then raise exception 'FAIL removed member can still read the album'; end if;
  select count(*) into n from public.cature_shared_photos where album_id = v_album;
  if n <> 0 then raise exception 'FAIL removed member can still read photos'; end if;
  select count(*) into n from public.cature_album_members where album_id = v_album and user_id <> removed_id;
  if n <> 0 then raise exception 'FAIL removed member can still read the roster'; end if;
  select count(*) into n from storage.objects where bucket_id = 'cature-shared' and name like v_album || '/%';
  if n <> 0 then raise exception 'FAIL storage: removed member can still read objects'; end if;
  ok := false;
  begin
    insert into public.cature_shared_photos (album_id, uploader_id, storage_path)
    values (v_album, removed_id, v_album || '/' || removed_id || '/r.jpg');
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL removed member uploaded a photo'; end if;
  perform set_config('role', 'postgres', true);
  select count(*) into n from public.cature_redeem_invitation(tok, removed_id);
  if n <> 0 then raise exception 'FAIL removed member rejoined with an invitation'; end if;

  -- ---------- leaving, and rejoining after leaving ----------
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', member_id, 'role', 'authenticated')::text, true);
  perform public.cature_leave_album(v_album);
  select count(*) into n from public.cature_albums where id = v_album;
  if n <> 0 then raise exception 'FAIL member who left can still read the album'; end if;
  perform set_config('role', 'postgres', true);
  select count(*) into n from public.cature_redeem_invitation(tok, member_id);
  if n <> 1 then raise exception 'FAIL member who left could not rejoin with a valid invitation'; end if;

  -- ---------- archived albums accept no uploads or sessions ----------
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', owner_id, 'role', 'authenticated')::text, true);
  perform public.cature_archive_album(v_album);
  ok := false;
  begin
    insert into public.cature_shared_photos (album_id, uploader_id, storage_path)
    values (v_album, owner_id, v_album || '/' || owner_id || '/archived.jpg');
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL upload into an archived album accepted'; end if;
  ok := false;
  begin
    insert into storage.objects (bucket_id, name) values ('cature-shared', v_album || '/' || owner_id || '/archived.jpg');
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL storage: upload into an archived album accepted'; end if;
  ok := false;
  begin
    perform public.cature_start_session(v_album, 'manual');
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL session started in an archived album'; end if;

  -- ---------- owner-only private tables ----------
  insert into public.cature_user_preferences (user_id, data) values (owner_id, '{"grid":true}');
  insert into public.cature_recipes (id, owner_id, name, base_profile_id) values (gen_random_uuid(), owner_id, 'Mine', 'cature.original');
  perform set_config('request.jwt.claims', json_build_object('sub', outsider_id, 'role', 'authenticated')::text, true);
  select count(*) into n from public.cature_user_preferences;
  if n <> 0 then raise exception 'FAIL outsider can read another user''s preferences'; end if;
  select count(*) into n from public.cature_recipes;
  if n <> 0 then raise exception 'FAIL outsider can read another user''s recipes'; end if;
  ok := false;
  begin
    insert into public.cature_user_preferences (user_id, data) values (owner_id, '{}');
  exception when insufficient_privilege or unique_violation then ok := true;
  end;
  if not ok then raise exception 'FAIL outsider wrote another user''s preferences'; end if;
  ok := false;
  begin
    insert into public.cature_user_entitlements (user_id, entitlement) values (outsider_id, 'pro');
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL client granted itself an entitlement'; end if;

  -- ---------- anon has no access at all ----------
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  perform set_config('role', 'anon', true);
  ok := false;
  begin
    select count(*) into n from public.cature_albums;
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL anon can select cature_albums'; end if;
  ok := false;
  begin
    perform public.cature_create_album('anon');
  exception when insufficient_privilege then ok := true;
  end;
  if not ok then raise exception 'FAIL anon can call cature_create_album'; end if;

  -- ---------- account data deletion (service side) ----------
  perform set_config('role', 'postgres', true);
  select count(*) into n from public.cature_list_user_objects(owner_id);
  if n < 3 then raise exception 'FAIL cature_list_user_objects should list the owner''s album objects and backup, saw %', n; end if;
  perform public.cature_delete_user_data(owner_id);
  select count(*) into n from public.cature_albums where id = v_album;
  if n <> 0 then raise exception 'FAIL album survived owner data deletion'; end if;
  select count(*) into n from public.cature_shared_photos where album_id = v_album;
  if n <> 0 then raise exception 'FAIL photos survived owner data deletion'; end if;
  select count(*) into n from public.cature_profiles where id = owner_id;
  if n <> 0 then raise exception 'FAIL profile survived data deletion'; end if;
end
$test$;

rollback;

select 'CATURE RLS TESTS PASSED' as result;
