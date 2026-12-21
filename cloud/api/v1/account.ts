import { json } from "../../lib/common.js";
import { requireUser } from "../../lib/auth.js";
import { firebase, idt } from "../../lib/firebase.js";
import { cmd, key, pipe, redis } from "../../lib/redis.js";
import { forgetCmds } from "../../lib/activity.js";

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
