import { json } from "../../lib/common.js";
import { requireUser } from "../../lib/auth.js";
import { cmd, key, redis } from "../../lib/redis.js";

// Styles and language that follow the account. GET → {data} (null when never saved), POST {data}.
export async function GET(req: Request): Promise<Response> {
  const user = await requireUser(req);
  if (user instanceof Response) return user;
  const db = redis();
  if (!db) return json({ error: "accounts not configured" }, 503);
  const raw = (await cmd(db, ["GET", key.settings(user.id)])) as string | null;
  let data = null;
  try { data = raw ? JSON.parse(raw) : null; } catch { data = null; }
  return json({ data });
}

export async function POST(req: Request): Promise<Response> {
  const user = await requireUser(req);
  if (user instanceof Response) return user;
  const db = redis();
  if (!db) return json({ error: "accounts not configured" }, 503);
  let body: { data?: unknown };
  try { body = await req.json(); } catch { return json({ error: "expected JSON" }, 400); }
  const text = JSON.stringify(body?.data ?? {});
  if (typeof body?.data !== "object" || text.length > 20000) return json({ error: "bad settings" }, 400);
  await cmd(db, ["SET", key.settings(user.id), text]);
  return json({ ok: true });
}
