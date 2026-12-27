// cature-account: account deletion.
//
// Removes every file and row Cature holds for the caller and signs them out everywhere.
// This Supabase project's auth users can be shared with other apps, so the sign-in identity itself is
// deleted only when it belongs to Cature alone: either the account was created by signing up in Cature
// (the app stamps `created_in: "cature"` into the user's metadata at sign-up), or the deployment is a
// dedicated project and sets the CATURE_DELETE_AUTH_USER secret to "true". An identity that existed
// before Cature (another app's account) is kept, signed out everywhere, and the caller is told.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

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
  // An explicit confirmation string guards against an accidental or replayed call.
  if (body.action !== "delete" || body.confirm !== "DELETE") return json(400, { error: "confirmation_required" });

  const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data: objects, error: listError } = await admin.rpc("cature_list_user_objects", { p_user: user.id });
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
      if (error) return json(500, { error: "could_not_remove_objects", removed });
      removed += chunk.length;
    }
  }

  const { error: dataError } = await admin.rpc("cature_delete_user_data", { p_user: user.id });
  if (dataError) return json(500, { error: "could_not_delete_data" });

  let authUserDeleted = false;
  const createdInCature = (user.user_metadata as Record<string, unknown> | undefined)?.created_in === "cature";
  if (createdInCature || Deno.env.get("CATURE_DELETE_AUTH_USER") === "true") {
    const { error } = await admin.auth.admin.deleteUser(user.id);
    authUserDeleted = !error;
  }
  if (!authUserDeleted) {
    // Best effort: revoke every refresh token so all devices are signed out.
    await admin.auth.admin.signOut(jwt, "global").catch(() => undefined);
  }
  return json(200, { deleted: true, objects_removed: removed, auth_user_deleted: authUserDeleted });
});
