# Cature backend

Cature uses one Supabase project for accounts, shared film rolls, recipe sharing and optional sync.
The client-facing API is in [BackendContract.md](BackendContract.md); this file is for whoever operates it.

## Hosting

The backend currently lives in a Supabase project that also hosts other apps. To stay out of their way,
everything Cature owns is namespaced, and nothing else in the project is touched:

| Kind | Names |
|---|---|
| Tables and client RPCs | `public.cature_*` |
| Internal helper functions | schema `cature_private` (not exposed through the API) |
| Storage buckets and their policies | `cature-*` buckets, `cature_*` policies on `storage.objects` |
| Edge Functions | `cature-invite`, `cature-album`, `cature-account` |
| Realtime | four `cature_*` tables added to the `supabase_realtime` publication |

Auth users are the project's shared `auth.users`. For that reason account deletion removes Cature data only,
unless the function secret `CATURE_DELETE_AUTH_USER` is set to `true` (use that on a dedicated project).

## Source layout (`ios/supabase/`)

- `migrations/` – three SQL files, applied in order: schema and row-level security, functions, storage and realtime.
- `functions/cature-*/index.ts` – Edge Function sources. `config.toml` holds only their `verify_jwt` setting.
- `tests/rls_test.sql` – access-control test. It runs in one transaction and rolls back, so it is safe on a live project.

To deploy elsewhere: `supabase link`, `supabase db push`, `supabase functions deploy cature-invite cature-album cature-account`.
The root-level `supabase/` directory belongs to the web project and is not used by Cature.

## Security model

- Row Level Security is on for all 15 tables. Clients also get only the column grants they need, so fields such
  as an album's owner, a membership row or a session's end time can only change through an RPC that checks the caller.
- Invitation tokens are 32 random bytes. Only the SHA-256 hash is stored, in a table no client can read.
  Redeeming gives the same answer for every kind of failure.
- Membership changes only happen through the invite function and the leave/remove RPCs. Removed members cannot rejoin.
- A shared photo row must point inside `{album}/{uploader}/` and, when it names a session, that session must still be running.
- Delayed reveal is enforced on both the rows and the stored files.
- The service-role key is read from the function environment and never leaves the server.

## Tests

`tests/rls_test.sql` covers: outsiders see nothing; membership and invitations cannot be forged from the client;
redeeming valid, repeated, exhausted, unknown, expired and revoked invitations; owner-only actions;
uploads as another user, to a wrong path, or against an ended or expired session; delayed reveal for rows and files;
removed and departed members; archived albums; per-user tables; anonymous access; data deletion.
It prints `CATURE RLS TESTS PASSED` on success.

Supabase forbids deleting storage rows from SQL, so the storage delete policy is not covered by that script.
The Edge Functions have been checked for rejecting unauthenticated callers; their signed-in paths need a real
account and should be exercised from the app.

## Known limits of the current project

- Sign-in email goes through Supabase's built-in mailer, which this project limits to **2 emails per hour**.
  Configure custom SMTP in the dashboard before more than a couple of people sign in.
- Sign in with Apple is not enabled in the project.
- The security advisor reports two expected items for Cature: `cature_album_invitations` has no policies
  (deliberate, server-only) and the ten client RPCs are `SECURITY DEFINER` (deliberate; each checks the caller).
