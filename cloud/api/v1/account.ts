import { json } from "../../lib/common.js";
import { requireUser } from "../../lib/auth.js";
import { fbError, firebase, idt } from "../../lib/firebase.js";
import { cmd, key, pipe, redis, type Db } from "../../lib/redis.js";
import { dayKey, forgetCmds } from "../../lib/activity.js";
import { alertAdmins } from "../../lib/mail.js";
import { MESSAGES_PER_DAY, checkMessage, checkProfile, parseBlock } from "../../lib/profile.js";

const EMPTY = { firstName: "", lastName: "", birthday: "" };

const parse = (s: unknown) => { try { return JSON.parse(String(s)); } catch { return null; } };
/** HGETALL's flat list → the values, parsed. */
const values = (v: unknown) => ((v as string[]) || []).filter((_, i) => i % 2 === 1).map(parse).filter(Boolean);
const iso = (ms: unknown) => (Number(ms) ? new Date(Number(ms)).toISOString() : null);

/** Everything stored with an account, for "Download my data". */
async function exportData(db: Db, user: { id: string; email: string }) {
  const [profile, settings, dict, notes, messages, plan, trial, blocked, seen] = await pipe(db, [
    ["GET", key.profile(user.id)], ["GET", key.settings(user.id)], ["HGETALL", key.dict(user.id)], ["HGETALL", key.notes(user.id)],
    ["LRANGE", key.messages(user.id), 0, 49], ["GET", key.plan(user.id)], ["GET", key.trial(user.id)], ["GET", key.blocked(user.id)], ["HGETALL", key.user(user.id)],
  ]);
  const names = ((await Promise.all(KEYS_PER_ACCOUNT(user.id).map((p) => cmd(db, ["KEYS", p])))) as string[][]).flat().sort();
  const counts = names.length ? ((await cmd(db, ["MGET", ...names])) as (string | null)[]) : [];
  const u = Object.fromEntries(((seen as string[]) || []).flatMap((v, i, a) => (i % 2 ? [] : [[v, a[i + 1]]])));
  const prefix = `glos:u:${user.id}:`;
  return {
    exported: new Date().toISOString(),
    account: { id: user.id, email: user.email, firstSeen: iso(u.created), lastSeen: iso(u.seen), platform: u.platform || null, plan: plan || "free", blocked: parseBlock(blocked as string | null) },
    profile: { ...EMPTY, ...(profile ? parse(profile) : {}) },
    settings: settings ? parse(settings) : {},
    dictionary: values(dict),
    notes: values(notes).filter((n) => !n.deleted),
    messages: ((messages as string[]) || []).map(parse).filter(Boolean).map((m) => ({ ...m, at: iso(m.at) })),
    // Words per week and month, and AI requests per day.
    counters: { trialWords: Number(trial) || 0, ...Object.fromEntries(names.map((n, i) => [n.slice(prefix.length), Number(counts[i]) || 0])) },
  };
}

// GET /v1/account?export=1 → everything stored with the account.
// GET /v1/account → { profile }. The person's own details; the admin page never shows them.
export async function GET(req: Request): Promise<Response> {
  const user = await requireUser(req, { allowBlocked: true });
  if (user instanceof Response) return user;
  const db = redis();
  if (!db) return json({ error: "accounts not configured" }, 503);
  try {
    if (new URL(req.url).searchParams.get("export")) return json(await exportData(db, user));
    const raw = (await cmd(db, ["GET", key.profile(user.id)])) as string | null;
    return json({ profile: { ...EMPTY, ...(raw ? JSON.parse(raw) : {}) } });
  } catch {
    return json({ error: "storage error" }, 502);
  }
}

// PUT /v1/account { firstName, lastName, birthday }: saves the profile. Empty fields are cleared.
export async function PUT(req: Request): Promise<Response> {
  const user = await requireUser(req, { allowBlocked: true });
  if (user instanceof Response) return user;
  const db = redis();
  if (!db) return json({ error: "accounts not configured" }, 503);
  let body: unknown;
  try { body = await req.json(); } catch { return json({ error: "expected JSON" }, 400); }
  const p = checkProfile(body);
  if (typeof p === "string") return json({ error: p }, 400);
  try {
    if (p.firstName || p.lastName || p.birthday) await cmd(db, ["SET", key.profile(user.id), JSON.stringify(p)]);
    else await cmd(db, ["DEL", key.profile(user.id)]);
    return json({ ok: true, profile: p });
  } catch {
    return json({ error: "storage error" }, 502);
  }
}

// POST /v1/account { message }: a message to the admin, answered by email. Open to blocked accounts, so they can ask why.
export async function POST(req: Request): Promise<Response> {
  const user = await requireUser(req, { allowBlocked: true });
  if (user instanceof Response) return user;
  const db = redis();
  if (!db) return json({ error: "accounts not configured" }, 503);
  let body: { message?: unknown };
  try { body = await req.json(); } catch { return json({ error: "expected JSON" }, 400); }
  const text = checkMessage(body?.message);
  if (!text) return json({ error: "bad message" }, 400);
  const now = Date.now();
  try {
    const count = key.messageCount(user.id, dayKey(new Date(now)));
    const n = Number(await cmd(db, ["INCR", count])) || 0;
    if (n === 1) await cmd(db, ["EXPIRE", count, 2 * 86400]);
    if (n > MESSAGES_PER_DAY) return json({ error: "too many messages" }, 429);
    const list = key.messages(user.id);
    await cmd(db, ["LPUSH", list, JSON.stringify({ at: now, email: user.email, text })]);
    // 1 = nobody from this account was waiting yet, so one alert covers all messages until they are answered.
    const isNew = Number(await cmd(db, ["ZADD", key.inbox, now, user.id])) === 1;
    await pipe(db, [["LTRIM", list, 0, 49], ["EXPIRE", list, 365 * 86400]]);
    if (isNew) await alertAdmins(`https://${req.headers.get("x-forwarded-host") || new URL(req.url).host}`);
    return json({ ok: true });
  } catch {
    return json({ error: "storage error" }, 502);
  }
}

const KEYS_PER_ACCOUNT = (id: string) => [key.usage(id, "*"), key.month(id, "*"), key.ai(id, "*")];

// DELETE /v1/account: removes the signed-in person's Firebase account and synced data.
// 401 "sign in again" (nothing deleted) when Firebase wants a recent sign-in first.
export async function DELETE(req: Request): Promise<Response> {
  // A blocked account can still delete itself.
  const user = await requireUser(req, { allowBlocked: true });
  if (user instanceof Response) return user;
  const fb = firebase();
  const db = redis();
  if (!fb || !db) return json({ error: "accounts not configured" }, 503);
  let counters: string[];
  try {
    counters = ((await Promise.all(KEYS_PER_ACCOUNT(user.id).map((p) => cmd(db, ["KEYS", p])))) as string[][]).flat();
  } catch {
    return json({ error: "could not delete data" }, 502);
  }
  // The sign-in goes first: if Firebase refuses, the person still has everything and can try again.
  const r = await idt(fb, "delete", { idToken: user.token });
  if (r.status !== 200) {
    const again = ["CREDENTIAL_TOO_OLD_LOGIN_AGAIN", "TOKEN_EXPIRED", "INVALID_ID_TOKEN"].includes(fbError(r.data));
    return again ? json({ error: "sign in again" }, 401) : json({ error: "could not delete account" }, 502);
  }
  const del = [["DEL", key.dict(user.id), key.settings(user.id), key.plan(user.id), key.notes(user.id), key.since(user.id), key.trial(user.id), ...counters], ...forgetCmds(user.id)];
  // Nobody can sign in to retry now, so try a few times here.
  for (let i = 0; i < 3; i++) {
    try { await pipe(db, del); return json({ ok: true }); } catch { await new Promise((f) => setTimeout(f, 300 * (i + 1))); }
  }
  console.error(`account deleted but data left behind: ${user.id}`);
  return json({ error: "could not delete data" }, 502);
}
