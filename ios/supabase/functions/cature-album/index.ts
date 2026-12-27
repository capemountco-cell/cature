// cature-album: privileged album operations. Currently: permanent deletion by the owner, which has to
// remove the album's files from storage before the rows (database cascades cannot reach storage).
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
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
  if (body.action !== "delete") return json(400, { error: "unknown_action" });
  if (typeof body.album_id !== "string" || !UUID.test(body.album_id)) return json(400, { error: "invalid_request" });

  const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: album } = await admin.from("cature_albums").select("id, owner_id").eq("id", body.album_id).maybeSingle();
  if (!album || album.owner_id !== user.id) return json(403, { error: "forbidden" });

  const { data: objects, error: listError } = await admin.rpc("cature_list_album_objects", { p_album: album.id });
  if (listError) return json(500, { error: "could_not_list_objects" });
  const byBucket = new Map<string, string[]>();
  for (const o of (objects ?? []) as { bucket_id: string; name: string }[]) {
    if (!byBucket.has(o.bucket_id)) byBucket.set(o.bucket_id, []);
    byBucket.get(o.bucket_id)!.push(o.name);
  }
  let removed = 0;
  for (const [bucket, names] of byBucket) {
    for (let i = 0; i < names.length; i += 100) {
      const chunk = names.slice(i, i + 100);
      const { error } = await admin.storage.from(bucket).remove(chunk);
      // Stop before deleting rows, so nothing is left orphaned and the owner can simply retry.
      if (error) return json(500, { error: "could_not_remove_objects", removed });
      removed += chunk.length;
    }
  }
  const { error: deleteError } = await admin.from("cature_albums").delete().eq("id", album.id);
  if (deleteError) return json(500, { error: "could_not_delete_album" });
  return json(200, { deleted: true, objects_removed: removed });
});
