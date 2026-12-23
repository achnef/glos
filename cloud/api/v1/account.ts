import { json } from "../../lib/common.js";
import { requireUser } from "../../lib/auth.js";
import { firebase, idt } from "../../lib/firebase.js";
import { cmd, key, pipe, redis } from "../../lib/redis.js";
import { dayKey, forgetCmds } from "../../lib/activity.js";
import { MESSAGES_PER_DAY, checkMessage, checkProfile } from "../../lib/profile.js";

const EMPTY = { firstName: "", lastName: "", birthday: "" };

// GET /v1/account → { profile }. The person's own details; the admin page never shows them.
export async function GET(req: Request): Promise<Response> {
  const user = await requireUser(req, { allowBlocked: true });
  if (user instanceof Response) return user;
  const db = redis();
  if (!db) return json({ error: "accounts not configured" }, 503);
  try {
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
    await cmd(db, ["ZADD", key.inbox, now, user.id]);
    await pipe(db, [["LTRIM", list, 0, 49], ["EXPIRE", list, 365 * 86400]]);
    return json({ ok: true });
  } catch {
    return json({ error: "storage error" }, 502);
  }
}

// DELETE /v1/account: removes the signed-in person's synced data and their Firebase account.
export async function DELETE(req: Request): Promise<Response> {
  // A blocked account can still delete itself.
  const user = await requireUser(req, { allowBlocked: true });
  if (user instanceof Response) return user;
  const fb = firebase();
  const db = redis();
  if (!fb || !db) return json({ error: "accounts not configured" }, 503);
  try {
    const usage = ((await cmd(db, ["KEYS", key.usage(user.id, "*")])) as string[]) || [];
    const months = ((await cmd(db, ["KEYS", key.month(user.id, "*")])) as string[]) || [];
    const ai = ((await cmd(db, ["KEYS", key.ai(user.id, "*")])) as string[]) || [];
    await cmd(db, ["DEL", key.dict(user.id), key.settings(user.id), key.plan(user.id), key.notes(user.id), key.since(user.id), key.trial(user.id), ...usage, ...months, ...ai]);
    await pipe(db, forgetCmds(user.id));
  } catch {
    return json({ error: "could not delete data" }, 502);
  }
  const r = await idt(fb, "delete", { idToken: user.token });
  return r.status === 200 ? json({ ok: true }) : json({ error: "could not delete account" }, 502);
}
