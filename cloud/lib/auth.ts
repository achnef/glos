// Who is calling Głos Cloud: a signed-in Supabase user, or a beta access code.
import { json, mistralKey } from "./common.js";

export type Caller =
  | { kind: "code" }
  | { kind: "user"; id: string; email: string; plan: string };

const FREE_WEEKLY_WORDS = 2000;

function safeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

export function supabase(): { url: string; anon: string; service: string | null } | null {
  const url = (process.env.SUPABASE_URL || "").replace(/\/$/, "");
  const anon = process.env.SUPABASE_ANON_KEY || "";
  return url && anon ? { url, anon, service: process.env.SUPABASE_SERVICE_ROLE_KEY || null } : null;
}

// Verified tokens are cached briefly so each dictation doesn't pay for a second round trip.
const cache = new Map<string, { caller: Caller; until: number }>();

async function userFromToken(token: string): Promise<Caller | null> {
  const sb = supabase();
  if (!sb || token.split(".").length !== 3) return null;
  const hit = cache.get(token);
  if (hit && hit.until > Date.now()) return hit.caller;
  const r = await fetch(`${sb.url}/auth/v1/user`, { headers: { apikey: sb.anon, authorization: `Bearer ${token}` } });
  if (!r.ok) return null;
  const u = (await r.json()) as { id?: string; email?: string };
  if (!u.id) return null;
  let plan = "free";
  if (sb.service) {
    const p = await fetch(`${sb.url}/rest/v1/profiles?id=eq.${u.id}&select=plan`, {
      headers: { apikey: sb.service, authorization: `Bearer ${sb.service}` },
    });
    if (p.ok) plan = ((await p.json()) as { plan?: string }[])[0]?.plan || "free";
  }
  const caller: Caller = { kind: "user", id: u.id, email: u.email || "", plan };
  if (cache.size > 500) cache.clear();
  cache.set(token, { caller, until: Date.now() + 5 * 60_000 });
  return caller;
}

/** Returns the caller, or an error Response (401 / 500). */
export async function authorize(req: Request): Promise<Caller | Response> {
  const token = (req.headers.get("authorization") || "").replace(/^Bearer\s+/i, "").trim();
  if (!mistralKey()) return json({ error: "server not configured" }, 500);
  if (!token) return json({ error: "sign in required" }, 401);
  const codes = (process.env.GLOS_ACCESS_CODES || "").split(",").map((c) => c.trim()).filter(Boolean);
  if (codes.some((c) => safeEqual(c, token))) return { kind: "code" };
  try {
    const user = await userFromToken(token);
    if (user) return user;
  } catch {
    return json({ error: "auth service unavailable" }, 503);
  }
  return json({ error: "invalid access code" }, 401);
}

/** Monday of the current week (UTC), as YYYY-MM-DD. */
export function weekStart(now = new Date()): string {
  const d = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
  const day = (d.getUTCDay() + 6) % 7;
  d.setUTCDate(d.getUTCDate() - day);
  return d.toISOString().slice(0, 10);
}

export function weeklyLimit(caller: Caller): number | null {
  if (caller.kind !== "user" || caller.plan !== "free") return null;
  return FREE_WEEKLY_WORDS;
}

export async function usedThisWeek(caller: Caller): Promise<number> {
  const sb = supabase();
  if (caller.kind !== "user" || !sb?.service) return 0;
  const r = await fetch(`${sb.url}/rest/v1/usage?user_id=eq.${caller.id}&week=eq.${weekStart()}&select=words`, {
    headers: { apikey: sb.service, authorization: `Bearer ${sb.service}` },
  });
  if (!r.ok) return 0;
  return ((await r.json()) as { words?: number }[])[0]?.words || 0;
}

/** Free plan: stop when the weekly allowance is used (only when GLOS_ENFORCE_LIMITS=1, so the beta stays unlimited). */
export async function overLimit(caller: Caller): Promise<boolean> {
  const limit = weeklyLimit(caller);
  if (limit === null || process.env.GLOS_ENFORCE_LIMITS !== "1") return false;
  return (await usedThisWeek(caller)) >= limit;
}

export async function addUsage(caller: Caller, words: number): Promise<void> {
  const sb = supabase();
  if (caller.kind !== "user" || !sb?.service || words <= 0) return;
  await fetch(`${sb.url}/rest/v1/rpc/add_usage`, {
    method: "POST",
    headers: { apikey: sb.service, authorization: `Bearer ${sb.service}`, "content-type": "application/json" },
    body: JSON.stringify({ uid: caller.id, wk: weekStart(), n: words }),
  }).catch(() => {});
}
