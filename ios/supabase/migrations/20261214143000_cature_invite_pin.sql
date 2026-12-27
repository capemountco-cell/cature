-- Invitations carry a 6-digit PIN as well as the QR code's token. Only a hash of the PIN is stored,
-- bound to the token's hash, and five wrong PINs revoke the invitation.
alter table public.cature_album_invitations
  add column if not exists pin_hash text check (pin_hash is null or pin_hash ~ '^[0-9a-f]{64}$'),
  add column if not exists pin_failures integer not null default 0 check (pin_failures >= 0);
comment on column public.cature_album_invitations.pin_hash is 'cature: SHA-256 of "<token_hash>:<pin>". Null on invitations made before PINs.';
