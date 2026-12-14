// Who is calling Głos Cloud: a signed-in Firebase user, or a beta access code.
import { json, mistralKey } from "./common.js";
import { firebase, idt } from "./firebase.js";
import { cmd, key, redis } from "./redis.js";

export type Caller =
  | { kind: "code"; id: string }
  | { kind: "user"; id: string; email: string; plan: string };

const FREE_WEEKLY_WORDS = 2000;
/** Beta access codes: a generous cap that is always on, so a leaked code can't run up costs. */
const CODE_WEEKLY_WORDS = Number(process.env.GLOS_CODE_WEEKLY_WORDS) || 20_000;
/** AI actions and command mode (chat requests) per caller per day, always on. */
const AI_DAILY_REQUESTS = Number(process.env.GLOS_AI_DAILY_REQUESTS) || 200;

/** Short, non-reversible label for an access code, used only as a usage-counter key. */
async function codeId(code: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(code));
  return "code-" + Array.from(new Uint8Array(digest)).slice(0, 6).map((b) => b.toString(16).padStart(2, "0")).join("");
}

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
  if (codes.some((c) => safeEqual(c, token))) return { kind: "code", id: await codeId(token) };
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
  if (caller.kind === "code") return CODE_WEEKLY_WORDS;
  if (caller.plan !== "free") return null;
  return FREE_WEEKLY_WORDS;
}

export async function usedThisWeek(caller: Caller): Promise<number> {
  const db = redis();
  if (!db) return 0;
  const v = await cmd(db, ["GET", key.usage(caller.id, weekStart())]).catch(() => null);
  return Number(v) || 0;
}

/**
 * Stop when the weekly allowance is used. Access codes are always capped. The free plan is capped
 * when GLOS_ENFORCE_LIMITS=1 (set it in Vercel when the beta ends).
 */
export async function overLimit(caller: Caller): Promise<boolean> {
  const limit = weeklyLimit(caller);
  if (limit === null) return false;
  if (caller.kind === "user" && process.env.GLOS_ENFORCE_LIMITS !== "1") return false;
  return (await usedThisWeek(caller)) >= limit;
}

/** Counts one AI request (chat) and says whether the daily allowance is used up. Fails open if Redis is down. */
export async function overAiLimit(caller: Caller): Promise<boolean> {
  const db = redis();
  if (!db) return false;
  const day = new Date().toISOString().slice(0, 10);
  const k = key.ai(caller.id, day);
  try {
    const n = Number(await cmd(db, ["INCR", k])) || 0;
    if (n === 1) await cmd(db, ["EXPIRE", k, 2 * 86400]);
    return n > AI_DAILY_REQUESTS;
  } catch {
    return false;
  }
}

/** Next Monday 00:00 UTC, when the weekly allowance resets. */
export function resetsAt(now = new Date()): string {
  const d = new Date(weekStart(now) + "T00:00:00Z");
  d.setUTCDate(d.getUTCDate() + 7);
  return d.toISOString();
}

export async function addUsage(caller: Caller, words: number): Promise<void> {
  const db = redis();
  if (!db || words <= 0) return;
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
