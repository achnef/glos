// Who is calling Głos Cloud: a signed-in Firebase user, or a beta access code.
import { json, mistralKey } from "./common.js";
import { firebase, idt } from "./firebase.js";
import { cmd, key, redis } from "./redis.js";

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

// Verified tokens are cached briefly so each dictation doesn't pay for a second round trip.
const cache = new Map<string, { caller: Caller; until: number }>();

async function userFromToken(token: string): Promise<Caller | null> {
  const fb = firebase();
  if (!fb || token.split(".").length !== 3) return null;
  const hit = cache.get(token);
  if (hit && hit.until > Date.now()) return hit.caller;
  const { status, data } = await idt(fb, "lookup", { idToken: token });
  if (status >= 500) throw new Error("auth unavailable");
  const u = data?.users?.[0] as { localId?: string; email?: string } | undefined;
  if (status !== 200 || !u?.localId) return null;
  let plan = "free";
  const db = redis();
  if (db) plan = ((await cmd(db, ["GET", key.plan(u.localId)]).catch(() => null)) as string | null) || "free";
  const caller: Caller = { kind: "user", id: u.localId, email: u.email || "", plan };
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
  const db = redis();
  if (caller.kind !== "user" || !db) return 0;
  const v = await cmd(db, ["GET", key.usage(caller.id, weekStart())]).catch(() => null);
  return Number(v) || 0;
}

/** Free plan: stop when the weekly allowance is used (only when GLOS_ENFORCE_LIMITS=1, so the beta stays unlimited). */
export async function overLimit(caller: Caller): Promise<boolean> {
  const limit = weeklyLimit(caller);
  if (limit === null || process.env.GLOS_ENFORCE_LIMITS !== "1") return false;
  return (await usedThisWeek(caller)) >= limit;
}

export async function addUsage(caller: Caller, words: number): Promise<void> {
  const db = redis();
  if (caller.kind !== "user" || !db || words <= 0) return;
  const k = key.usage(caller.id, weekStart());
  await cmd(db, ["INCRBY", k, words]).then(() => cmd(db, ["EXPIRE", k, 60 * 86400])).catch(() => {});
}

/** For endpoints that need a signed-in person (not a beta code). */
export async function requireUser(req: Request): Promise<{ id: string; email: string; plan: string; token: string } | Response> {
  const caller = await authorize(req);
  if (caller instanceof Response) return caller;
  if (caller.kind !== "user") return json({ error: "sign in required" }, 401);
  const token = (req.headers.get("authorization") || "").replace(/^Bearer\s+/i, "").trim();
  return { id: caller.id, email: caller.email, plan: caller.plan, token };
}
