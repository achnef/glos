// Who is calling Glosay Cloud: a signed-in Firebase user, or a beta access code.
import { json, mistralKey } from "./common.js";
import { firebase, idt } from "./firebase.js";
import { cmd, key, pipe, redis } from "./redis.js";
import { dayWords, platformOf, touch, type Platform } from "./activity.js";
import { parseBlock, type Block } from "./profile.js";
import { decide, monthKey, weekStart, type Standing } from "./plans.js";

export type { Standing } from "./plans.js";

export type Caller =
  | { kind: "code"; id: string; platform?: Platform }
  | { kind: "user"; id: string; email: string; verified?: boolean; plan: string; block?: Block | null; platform?: Platform };

/** AI actions and command mode (chat requests) per caller per day, always on. */
const AI_DAILY_REQUESTS = Number(process.env.GLOS_AI_DAILY_REQUESTS) || 200;

/** Short, non-reversible label for an access code, used only as a usage-counter key. */
export async function codeId(code: string): Promise<string> {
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
  const u = data?.users?.[0] as { localId?: string; email?: string; emailVerified?: boolean } | undefined;
  if (status !== 200 || !u?.localId) return null;
  let plan = "free";
  let block: Block | null = null;
  const db = redis();
  if (db) {
    const v = ((await cmd(db, ["MGET", key.plan(u.localId), key.blocked(u.localId)]).catch(() => null)) as (string | null)[] | null) || [];
    plan = v[0] || "free";
    block = parseBlock(v[1]);
  }
  const caller: Caller = { kind: "user", id: u.localId, email: u.email || "", verified: !!u.emailVerified, plan, block };
  if (cache.size > 500) cache.clear();
  // A suspension that ends sooner must not outlive its end in the cache.
  cache.set(token, { caller, until: Math.min(Date.now() + 5 * 60_000, block?.until ? Date.parse(block.until) : Infinity) });
  return caller;
}

/** Returns the caller, or an error Response (401 / 403 / 500). An account blocked on the admin page gets 403. */
export async function authorize(req: Request, opts: { allowBlocked?: boolean } = {}): Promise<Caller | Response> {
  const token = (req.headers.get("authorization") || "").replace(/^Bearer\s+/i, "").trim();
  if (!mistralKey()) return json({ error: "server not configured" }, 500);
  if (!token) return json({ error: "sign in required" }, 401);
  const codes = (process.env.GLOS_ACCESS_CODES || "").split(",").map((c) => c.trim()).filter(Boolean);
  const platform = platformOf(req.headers.get("user-agent"));
  if (codes.some((c) => safeEqual(c, token))) {
    const caller: Caller = { kind: "code", id: await codeId(token), platform };
    void touch(caller, platform);
    return caller;
  }
  try {
    const user = await userFromToken(token);
    if (user && user.kind === "user") {
      if (user.block && !opts.allowBlocked) return json({ error: "account blocked", ...user.block }, 403);
      void touch(user, platform);
      return { ...user, platform };
    }
  } catch {
    return json({ error: "auth service unavailable" }, 503);
  }
  return json({ error: "invalid access code" }, 401);
}

/**
 * Where this caller stands: plan, words used, and whether dictation runs at full speed, slow
 * (uploads only) or is paused. One Redis round trip. With GLOS_BILLING unset (the free beta) nobody
 * is limited except beta access codes.
 */
export async function standing(caller: Caller, now = new Date()): Promise<Standing> {
  const billing = process.env.GLOS_BILLING === "1";
  const db = redis();
  let plan = caller.kind === "user" ? caller.plan : "";
  let since = now.getTime();
  let trialWords = 0, weekWords = 0, monthWords = 0;
  if (db) {
    try {
      const v = (await cmd(db, ["MGET", key.plan(caller.id), key.since(caller.id), key.trial(caller.id), key.usage(caller.id, weekStart(now)), key.month(caller.id, monthKey(now))])) as (string | null)[];
      if (caller.kind === "user") plan = v[0] || "free";
      trialWords = Number(v[2]) || 0;
      weekWords = Number(v[3]) || 0;
      monthWords = Number(v[4]) || 0;
      if (v[1]) since = Number(v[1]) || since;
      else if (billing && caller.kind === "user") await cmd(db, ["SET", key.since(caller.id), String(since), "NX"]);
    } catch {
      // Redis down: let people dictate rather than block them.
    }
  }
  return decide({ kind: caller.kind, plan, billing, now, since, trialWords, weekWords, monthWords });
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

/** Counts dictated words in the week, the month and (during the trial) the trial. Never the words themselves. */
export async function addUsage(caller: Caller, words: number, s?: Standing, now = new Date()): Promise<void> {
  const db = redis();
  if (!db || words <= 0) return;
  const wk = key.usage(caller.id, weekStart(now));
  const mo = key.month(caller.id, monthKey(now));
  const cmds: (string | number)[][] = [["INCRBY", wk, words], ["EXPIRE", wk, 60 * 86400], ["INCRBY", mo, words], ["EXPIRE", mo, 70 * 86400]];
  if (s?.plan === "trial") cmds.push(["INCRBY", key.trial(caller.id), words]);
  cmds.push(...dayWords(words, caller.platform || "other", now));
  await pipe(db, cmds).catch(() => {});
}

/** For endpoints that need a signed-in person (not a beta code). */
export async function requireUser(req: Request, opts: { allowBlocked?: boolean } = {}): Promise<{ id: string; email: string; plan: string; token: string } | Response> {
  const caller = await authorize(req, opts);
  if (caller instanceof Response) return caller;
  if (caller.kind !== "user") return json({ error: "sign in required" }, 401);
  const token = (req.headers.get("authorization") || "").replace(/^Bearer\s+/i, "").trim();
  return { id: caller.id, email: caller.email, plan: caller.plan, token };
}
