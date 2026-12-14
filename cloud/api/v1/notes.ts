import { json } from "../../lib/common.js";
import { requireUser } from "../../lib/auth.js";
import { cmd, key, redis } from "../../lib/redis.js";

// The signed-in person's Scratchpad notes, synced across devices. The latest edit of each note wins;
// a deleted note stays as a small marker (deleted: true) so the deletion reaches every device.
// GET → [{id, text, updated, deleted}]   POST [{id, text, updated, deleted}] → keeps the newer ones

type Note = { id: string; text: string; updated: number; deleted: boolean };
const MAX_NOTES = 1000;
const MAX_TEXT = 50_000;
const ID = /^[A-Za-z0-9-]{1,64}$/;

async function ctx(req: Request) {
  const user = await requireUser(req);
  if (user instanceof Response) return user;
  const db = redis();
  if (!db) return json({ error: "accounts not configured" }, 503);
  return { user, db };
}

export async function GET(req: Request): Promise<Response> {
  const c = await ctx(req);
  if (c instanceof Response) return c;
  const h = ((await cmd(c.db, ["HGETALL", key.notes(c.user.id)])) as string[]) || [];
  const out: Note[] = [];
  for (let i = 1; i < h.length; i += 2) {
    try { out.push(JSON.parse(h[i])); } catch { /* skip */ }
  }
  return json(out);
}

export async function POST(req: Request): Promise<Response> {
  const c = await ctx(req);
  if (c instanceof Response) return c;
  let body: unknown;
  try { body = await req.json(); } catch { return json({ error: "expected JSON" }, 400); }
  const list: Note[] = [];
  for (const n of ((Array.isArray(body) ? body : [body]) as Partial<Note>[]).slice(0, MAX_NOTES)) {
    const id = String(n?.id || "");
    const updated = Number(n?.updated);
    if (!ID.test(id) || !Number.isFinite(updated)) continue;
    const deleted = n?.deleted === true;
    list.push({ id, updated, deleted, text: deleted ? "" : String(n?.text ?? "").slice(0, MAX_TEXT) });
  }
  if (!list.length) return json({ ok: true, saved: 0 });
  const existing = ((await cmd(c.db, ["HMGET", key.notes(c.user.id), ...list.map((n) => n.id)])) as (string | null)[]) || [];
  const args: string[] = [];
  list.forEach((n, i) => {
    let old: Note | null = null;
    try { old = existing[i] ? (JSON.parse(existing[i] as string) as Note) : null; } catch { old = null; }
    if (!old || !(old.updated >= n.updated)) args.push(n.id, JSON.stringify(n));
  });
  if (args.length) await cmd(c.db, ["HSET", key.notes(c.user.id), ...args]);
  return json({ ok: true, saved: args.length / 2 });
}
