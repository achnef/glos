// Who uses Glosay and how much, for the admin page. Only counts and account details (email, dates,
// platform) are recorded, never audio or text. Everything here fails silently: statistics must
// never slow down or block dictation.
import { key, pipe, redis } from "./redis.js";

import { dayKey, type Platform } from "./admin-rules.js";

export { dayKey, platformOf, type Platform } from "./admin-rules.js";

/** Days kept for daily counters. */
const KEEP = 400 * 86400;

// Each serverless instance writes "last seen" at most every few minutes per caller.
const recent = new Map<string, number>();
const EVERY_MS = 5 * 60_000;

type Who = { kind: "user"; id: string; email: string } | { kind: "code"; id: string };

/** Notes that this account (or beta code) was active now. */
export async function touch(who: Who, platform: Platform, now = Date.now()): Promise<void> {
  const last = recent.get(who.id) || 0;
  if (now - last < EVERY_MS) return;
  if (recent.size > 2000) recent.clear();
  recent.set(who.id, now);
  const db = redis();
  if (!db) return;
  const day = dayKey(new Date(now));
  const ms = String(now);
  const cmds: (string | number)[][] =
    who.kind === "user"
      ? [
          ["HSET", key.user(who.id), "email", who.email.toLowerCase(), "seen", ms, "platform", platform],
          ["HSETNX", key.user(who.id), "created", ms],
          ["ZADD", key.users, "NX", now, who.id],
          ["ZADD", key.seen, now, who.id],
          ["PFADD", key.dau(day), who.id],
          ["EXPIRE", key.dau(day), KEEP],
        ]
      : [["HSET", key.code(who.id), "seen", ms, "platform", platform]];
  await pipe(db, cmds).catch(() => {});
}

/** Commands that add dictated words to the day's totals (sent together with the usage counters). */
export function dayWords(words: number, platform: Platform, now = new Date()): (string | number)[][] {
  const k = key.day(dayKey(now));
  return [["HINCRBY", k, "words", words], ["HINCRBY", k, `w:${platform}`, words], ["EXPIRE", k, KEEP]];
}

/** Removes an account's profile, messages and place in the statistics index (account deleted). Daily totals stay, as anonymous counts. */
export function forgetCmds(uid: string, keepBlocked = false): (string | number)[][] {
  // A blocked account whose data the admin wipes stays blocked and stays on the admin page, so it can be unblocked.
  if (keepBlocked) return [["DEL", key.profile(uid), key.messages(uid)], ["ZREM", key.inbox, uid]];
  return [["DEL", key.user(uid), key.blocked(uid), key.adminNote(uid), key.profile(uid), key.messages(uid)], ["ZREM", key.users, uid], ["ZREM", key.seen, uid], ["ZREM", key.inbox, uid]];
}
