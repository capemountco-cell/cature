# Cature backend contract (client-facing)

Everything the iOS app may call. Anything not listed here is not reachable by a signed-in user.

- Base URL: `https://qxicmbqqyedtggaowvrr.supabase.co`
- Client key: the project's **publishable** key (`sb_publishable_…`), sent as `apikey`. It is safe to ship.
  The service-role key is never in the app; it exists only inside the Edge Functions.
- Every request also carries `Authorization: Bearer <user access token>`. Signed-out callers get nothing.
- All timestamps are `timestamptz` (ISO 8601, UTC). All ids are UUIDs; the client may generate them.

## Sign-in

Email one-time code: `POST /auth/v1/otp {email, create_user: true}` then
`POST /auth/v1/verify {email, token, type: "email"}`. Codes are 6 digits, valid for 1 hour.
After sign-in call `cature_ensure_profile` once.

## RPCs (`POST /rest/v1/rpc/<name>`, JSON body with the named arguments)

| Function | Arguments | Returns | Rules |
|---|---|---|---|
| `cature_ensure_profile` | `display_name text?` | `cature_profiles` row | Creates the caller's profile if missing; a non-empty name updates it. |
| `cature_create_album` | `title text`, `reveal_at timestamptz?` | `cature_albums` row | Caller becomes owner and first member. Title 1–80 chars. `reveal_at` at most 366 days ahead. |
| `cature_leave_album` | `album uuid` | — | Members only; the owner cannot leave (delete instead). |
| `cature_remove_member` | `album uuid`, `member uuid` | — | Owner only. A removed member cannot rejoin with any invitation. |
| `cature_archive_album` | `album uuid`, `archived bool = true` | `cature_albums` row | Owner only. Archived albums accept no uploads or sessions. |
| `cature_set_album_reveal` | `album uuid`, `reveal_at timestamptz?` | `cature_albums` row | Owner only. `null` reveals immediately. |
| `cature_start_session` | `album uuid`, `duration_kind text`, `ends_at timestamptz?` | `cature_sharing_sessions` row | Member of a non-archived album. Ends the caller's previous active session in that album. |
| `cature_end_session` | `session uuid` | `cature_sharing_sessions` row | The member who started it, or the album owner. |
| `cature_share_recipe` | `recipe uuid` | `text` (32 hex chars) | Recipe owner only; returns the same code on repeat calls. |
| `cature_get_shared_recipe` | `code text` | `jsonb` payload or `null` | Any signed-in user holding the code. |

`duration_kind`: `one_hour`, `three_hours`, `six_hours`, `twenty_four_hours` (server computes the end),
`until_sunrise`, `until_date` (client must send `ends_at`, 30 s to 31 days ahead), `manual` (no end).

Errors use Postgres codes in the PostgREST error body: `28000` not signed in, `42501` not allowed,
`22023` invalid argument, `53400` album limit reached.

## Edge Functions (`POST /functions/v1/<name>`, JSON body)

### `cature-invite`
| Body | Success (200) | Notes |
|---|---|---|
| `{action:"create", album_id, expires_in_hours?: 1–168 (24), max_uses?: 1–500 (25)}` | `{token, invite_id, expires_at, max_uses, url}` | Owner only. `token` is shown once and never stored; `url` is `cature://join?t=<token>`. At most 20 live invitations per album (`429`). |
| `{action:"redeem", token}` | `{album_id, title}` | Any failure (bad, expired, revoked, used up, removed member) returns `404 {error:"invalid_invitation"}`. |
| `{action:"revoke", invite_id}` | `{revoked:true}` | Owner only. |
| `{action:"list", album_id}` | `{invitations:[{id, expires_at, max_uses, use_count, revoked_at, created_at}]}` | Owner only. Tokens are never returned. |

### `cature-album`
`{action:"delete", album_id}` → `{deleted:true, objects_removed}`. Owner only. Removes the album's files, then its rows.

### `cature-account`
`{action:"delete", confirm:"DELETE"}` → `{deleted:true, objects_removed, auth_user_deleted}`.
Removes all of the caller's Cature files and rows and signs them out everywhere. Sign out locally afterwards.

Function errors: `401 {error:"unauthorized"}`, `403 {error:"forbidden"}`, `400 {error:"invalid_request" | "unknown_action" | "invalid_json" | "confirmation_required"}`, `409 {error:"album_archived"}`, `5xx {error:"could_not_…"}` (safe to retry).

## Tables (PostgREST, `/rest/v1/<table>`)

| Table | Client may | Visible rows |
|---|---|---|
| `cature_profiles` (`id, display_name, avatar_path`) | select; insert/update own `display_name`, `avatar_path` | Own, plus people sharing an album with you |
| `cature_user_preferences` (`user_id, data`) | all | Own |
| `cature_film_profiles`, `cature_film_profile_versions` | all | Own |
| `cature_recipes` (`id, owner_id, name, base_profile_id, current_version`; `share_code` read-only) | select, insert, update, delete | Own |
| `cature_recipe_versions` (`id, recipe_id, version, schema_version, engine_version, payload`) | all | Own recipes |
| `cature_albums` (`id, owner_id, title, cover_path, reveal_at, archived_at`) | select; owner may update `title`, `cover_path` | Albums you are an active member of |
| `cature_album_members` (`album_id, user_id, role, joined_at, left_at, removed_at`) | select only | Your own rows and co-members |
| `cature_sharing_sessions` (`id, album_id, started_by, duration_kind, started_at, ends_at, ended_at`) | select only (write through RPCs) | Albums you are a member of |
| `cature_shared_photos` | select, insert, delete | Your own always; others' once `reveal_at` is null or past |
| `cature_photo_metadata` (`photo_id, iso, shutter_seconds, aperture, focal_length, lens, processing_mode, white_balance_kelvin, extra`) | select, insert, update | Follows the photo |
| `cature_sync_records` (`id, user_id, entity_type, entity_id, version, payload, deleted`) | all | Own |
| `cature_upload_jobs` (`id, user_id, album_id, photo_id, status, attempts, last_error`) | all | Own |
| `cature_user_entitlements` | select only | Own |
| `cature_album_invitations` | nothing | — |

An active member has `left_at` and `removed_at` both null.

### Sharing a photo
1. Upload the JPEG/HEIC to bucket `cature-shared` at `{album_id}/{your user id}/{photo_id}.jpg`
   (optional thumbnail `{album_id}/{your user id}/{photo_id}_thumb.jpg`). No upsert; names are write-once.
2. Insert into `cature_shared_photos`: `id, album_id, session_id, uploader_id, storage_path, thumb_path,
   width, height, byte_size, captured_at, profile_name, capture_format`.
   Rejected unless you are a member, the album is not archived, the path starts with
   `{album_id}/{uploader_id}/`, and `session_id` (if given) is a session that is still active.
3. Optionally insert `cature_photo_metadata`.

The server enforces membership and session validity; "only while a session is on" is additionally the app's job
(send `session_id` on every insert so an expired session rejects the upload).
Delete: the uploader or the album owner deletes the row and the storage object.

## Storage buckets (all private; read through signed URLs or authenticated download)

| Bucket | Path | Limit | Who |
|---|---|---|---|
| `cature-shared` | `{album_id}/{uploader_id}/{file}` | 30 MB, JPEG/HEIC/HEIF | Members read (subject to reveal); uploader writes; uploader or owner deletes |
| `cature-covers` | `{album_id}/cover.jpg` | 5 MB | Members read; owner writes |
| `cature-avatars` | `{user_id}/{file}` | 2 MB | Self, and people sharing an album with you, read; self writes |
| `cature-backups` | `{user_id}/…` | 150 MB, DNG/JPEG/HEIC/TIFF/JSON | Self only |
| `cature-recipe-assets` | `{user_id}/…` | 5 MB | Self only |

RAW originals never go to `cature-shared` (its MIME allow-list refuses them).

## Realtime

`postgres_changes` on `cature_albums`, `cature_album_members`, `cature_sharing_sessions`, `cature_shared_photos`,
filtered by `album_id=eq.<id>` (or `id=eq.<id>` for albums). Row Level Security applies to the stream.
Before the reveal time, other members' photo inserts are not delivered; refetch the album at `reveal_at`.
