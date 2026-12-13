import { json } from "../../lib/common.js";
import { requireUser } from "../../lib/auth.js";
import { cmd, key, redis } from "../../lib/redis.js";

// The signed-in person's dictionary: words, replacements and snippets, synced across devices.
// GET → [{kind, source, target}]   POST [{kind, source, target}] → upsert   DELETE ?kind=&source=

type Entry = { kind: string; source: string; target: string };
const KINDS = new Set(["word", "replace", "snippet"]);
const field = (kind: string, source: string) => `${kind}:${source.trim().toLowerCase()}`;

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
  const h = ((await cmd(c.db, ["HGETALL", key.dict(c.user.id)])) as string[]) || [];
  const out: Entry[] = [];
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
  const list = (Array.isArray(body) ? body : [body]) as Partial<Entry>[];
  const args: string[] = [];
  for (const e of list.slice(0, 2000)) {
    const kind = String(e?.kind || "");
    const source = String(e?.source || "").trim().slice(0, 200);
    const target = String(e?.target || "").slice(0, 4000);
    if (!KINDS.has(kind) || !source) continue;
    args.push(field(kind, source), JSON.stringify({ kind, source, target }));
  }
  if (args.length) await cmd(c.db, ["HSET", key.dict(c.user.id), ...args]);
  return json({ ok: true, saved: args.length / 2 });
}

export async function DELETE(req: Request): Promise<Response> {
  const c = await ctx(req);
  if (c instanceof Response) return c;
  const q = new URL(req.url).searchParams;
  const kind = q.get("kind") || "";
  const source = q.get("source") || "";
  if (!KINDS.has(kind) || !source.trim()) return json({ error: "kind and source required" }, 400);
  await cmd(c.db, ["HDEL", key.dict(c.user.id), field(kind, source)]);
  return json({ ok: true });
}
