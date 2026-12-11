import { json } from "../../lib/common.js";
import { authorize, supabase } from "../../lib/auth.js";

// DELETE /v1/account: removes the signed-in person's account and all their synced data (cascade).
export async function DELETE(req: Request): Promise<Response> {
  const caller = await authorize(req);
  if (caller instanceof Response) return caller;
  if (caller.kind !== "user") return json({ error: "sign in required" }, 401);
  const sb = supabase();
  if (!sb?.service) return json({ error: "accounts not configured" }, 503);
  const r = await fetch(`${sb.url}/auth/v1/admin/users/${caller.id}`, {
    method: "DELETE",
    headers: { apikey: sb.service, authorization: `Bearer ${sb.service}` },
  });
  return r.ok ? json({ ok: true }) : json({ error: "could not delete account" }, 502);
}
