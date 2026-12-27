// cature-invite: create, redeem, revoke and list invitations to a shared film roll.
//
// Tokens are 32 random bytes (base64url, 43 characters). Only their SHA-256 hash is stored, so a
// database leak cannot be turned into working invitations. Each new invitation also has a 6-digit PIN
// that is shown beside the QR code and never put in the link: a forwarded link or a photo of the code
// is useless without it. Five wrong PINs revoke the invitation. All privileged work happens here with the
// service role; the caller is always identified from their own JWT first.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const TOKEN = /^[A-Za-z0-9_-]{43}$/;
const PIN = /^[0-9]{6}$/;
const MAX_PIN_FAILURES = 5;

/// Six digits, uniformly distributed (rejection sampling avoids modulo bias).
function newPin(): string {
  const limit = Math.floor(0x1_0000_0000 / 1_000_000) * 1_000_000;
  while (true) {
    const n = crypto.getRandomValues(new Uint32Array(1))[0];
    if (n < limit) return String(n % 1_000_000).padStart(6, "0");
  }
}

function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
}

function base64url(bytes: Uint8Array): string {
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

async function sha256Hex(text: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return Array.from(new Uint8Array(digest)).map((b) => b.toString(16).padStart(2, "0")).join("");
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });

  const url = Deno.env.get("SUPABASE_URL")!;
  const authHeader = req.headers.get("Authorization") ?? "";
  const jwt = authHeader.replace(/^Bearer\s+/i, "");
  if (!jwt) return json(401, { error: "unauthorized" });

  const userClient = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: userData, error: userError } = await userClient.auth.getUser(jwt);
  const user = userData?.user;
  if (userError || !user) return json(401, { error: "unauthorized" });

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return json(400, { error: "invalid_json" });
  }

  const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  // Returns the album only when the caller owns it; "not found" and "not yours" look identical.
  async function ownedAlbum(albumId: unknown) {
    if (typeof albumId !== "string" || !UUID.test(albumId)) return null;
    const { data } = await admin.from("cature_albums").select("id, owner_id, title, archived_at").eq("id", albumId).maybeSingle();
    return data && data.owner_id === user!.id ? data : null;
  }

  switch (body.action) {
    case "create": {
      const album = await ownedAlbum(body.album_id);
      if (!album) return json(403, { error: "forbidden" });
      if (album.archived_at) return json(409, { error: "album_archived" });
      const hours = Math.min(168, Math.max(1, Number.isFinite(Number(body.expires_in_hours)) ? Number(body.expires_in_hours) : 24));
      const maxUses = Math.min(500, Math.max(1, Math.floor(Number.isFinite(Number(body.max_uses)) ? Number(body.max_uses) : 25)));
      const { count } = await admin.from("cature_album_invitations").select("id", { count: "exact", head: true })
        .eq("album_id", album.id).is("revoked_at", null).gt("expires_at", new Date().toISOString());
      if ((count ?? 0) >= 20) return json(429, { error: "too_many_active_invitations" });

      const token = base64url(crypto.getRandomValues(new Uint8Array(32)));
      const tokenHash = await sha256Hex(token);
      const pin = newPin();
      const expiresAt = new Date(Date.now() + hours * 3600_000).toISOString();
      const { data, error } = await admin.from("cature_album_invitations")
        .insert({ album_id: album.id, created_by: user.id, token_hash: tokenHash, pin_hash: await sha256Hex(`${tokenHash}:${pin}`),
                  expires_at: expiresAt, max_uses: maxUses })
        .select("id").single();
      if (error || !data) return json(500, { error: "could_not_create_invitation" });
      return json(200, { token, pin, invite_id: data.id, expires_at: expiresAt, max_uses: maxUses, url: `cature://join?t=${token}` });
    }

    case "redeem": {
      // Every failure - malformed, unknown, expired, revoked, used up, removed member - gets the same answer.
      const invalid = () => json(404, { error: "invalid_invitation" });
      if (typeof body.token !== "string" || !TOKEN.test(body.token)) return invalid();
      const tokenHash = await sha256Hex(body.token);
      const { data: invite } = await admin.from("cature_album_invitations")
        .select("id, pin_hash, pin_failures, revoked_at, expires_at").eq("token_hash", tokenHash).maybeSingle();
      if (!invite || invite.revoked_at || new Date(invite.expires_at) <= new Date()) return invalid();
      if (invite.pin_hash) {
        const pin = typeof body.pin === "string" ? body.pin : "";
        if (!PIN.test(pin)) return json(400, { error: "pin_required" });
        if ((await sha256Hex(`${tokenHash}:${pin}`)) !== invite.pin_hash) {
          const failures = (invite.pin_failures ?? 0) + 1;
          const patch: Record<string, unknown> = { pin_failures: failures };
          if (failures >= MAX_PIN_FAILURES) patch.revoked_at = new Date().toISOString();
          await admin.from("cature_album_invitations").update(patch).eq("id", invite.id);
          if (failures >= MAX_PIN_FAILURES) return invalid();
          return json(403, { error: "wrong_pin", attempts_left: MAX_PIN_FAILURES - failures });
        }
      }
      const { data, error } = await admin.rpc("cature_redeem_invitation", { p_token_hash: tokenHash, p_user: user.id });
      if (error) return json(500, { error: "could_not_redeem" });
      const row = Array.isArray(data) ? data[0] : data;
      if (!row?.album_id) return invalid();
      return json(200, { album_id: row.album_id, title: row.title });
    }

    case "revoke": {
      if (typeof body.invite_id !== "string" || !UUID.test(body.invite_id)) return json(400, { error: "invalid_request" });
      const { data: invite } = await admin.from("cature_album_invitations").select("id, album_id").eq("id", body.invite_id).maybeSingle();
      if (!invite || !(await ownedAlbum(invite.album_id))) return json(403, { error: "forbidden" });
      const { error } = await admin.from("cature_album_invitations").update({ revoked_at: new Date().toISOString() })
        .eq("id", invite.id).is("revoked_at", null);
      if (error) return json(500, { error: "could_not_revoke" });
      return json(200, { revoked: true });
    }

    case "list": {
      const album = await ownedAlbum(body.album_id);
      if (!album) return json(403, { error: "forbidden" });
      const { data, error } = await admin.from("cature_album_invitations")
        .select("id, expires_at, max_uses, use_count, revoked_at, created_at")
        .eq("album_id", album.id).order("created_at", { ascending: false }).limit(50);
      if (error) return json(500, { error: "could_not_list" });
      return json(200, { invitations: data ?? [] });
    }

    default:
      return json(400, { error: "unknown_action" });
  }
});
