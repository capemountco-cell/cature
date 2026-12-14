// cature-device: a sign-in for shared albums that needs no email address.
//
// The app makes a random identity for the iPhone (a UUID and a 32-byte secret, kept in the Keychain and
// never shown) and sends it here once. This function creates a confirmed user whose sign-in name is
// "<uuid>@device.cature.invalid" and whose password is the secret; the app then signs in with them as
// usual. Nothing is ever emailed: the ".invalid" domain cannot receive mail. The account carries
// `created_in: "cature"`, so deleting the account in Silver removes the identity too.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const SECRET = /^[A-Za-z0-9_-]{43}$/;
const DEVICE_DOMAIN = "device.cature.invalid";

function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return json(400, { error: "invalid_json" });
  }
  const deviceId = typeof body.device_id === "string" ? body.device_id.toLowerCase() : "";
  const secret = typeof body.secret === "string" ? body.secret : "";
  if (!UUID.test(deviceId) || !SECRET.test(secret)) return json(400, { error: "invalid_request" });

  const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const email = `${deviceId}@${DEVICE_DOMAIN}`;
  const { error } = await admin.auth.admin.createUser({
    email,
    password: secret,
    email_confirm: true,
    user_metadata: { created_in: "cature", device: true },
  });
  // Already registered: the app signs in with its secret, which proves it is the same iPhone.
  if (error && (error as { code?: string }).code !== "email_exists" && !/already/i.test(error.message)) {
    return json(500, { error: "could_not_register" });
  }
  return json(200, { email, created: !error });
});
