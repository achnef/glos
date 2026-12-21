import { UI_LANGS, json } from "../../lib/common.js";
import { cmd, redis } from "../../lib/redis.js";

// Website waitlist. Emails are stored in Upstash Redis (Vercel Marketplace → Upstash for Redis).
// Vercel sets KV_REST_API_URL / KV_REST_API_TOKEN (or UPSTASH_REDIS_REST_URL / _TOKEN).

const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/;

// Anonymous button-click counts for the website (no cookies, no IP, nothing about the person): which button,
// which day. POST { event: "click", id: "hero" } → glos:clicks:<YYYY-MM-DD> hash. Read with GET ?clicks=1 (admin).
const CLICK_ID = /^[a-z0-9-]{1,24}$/;

export async function POST(req: Request): Promise<Response> {
  let body: { email?: unknown; lang?: unknown; website?: unknown; event?: unknown; id?: unknown };
  try {
    body = await req.json();
  } catch {
    return json({ error: "expected JSON" }, 400);
  }
  if (body.event === "click") {
    const id = String(body.id ?? "");
    const db = redis();
    if (!db || !CLICK_ID.test(id)) return json({ ok: false });
    const day = new Date().toISOString().slice(0, 10);
    await Promise.all([cmd(db, ["HINCRBY", `glos:clicks:${day}`, id, 1]), cmd(db, ["EXPIRE", `glos:clicks:${day}`, 400 * 86400])]).catch(() => undefined);
    return json({ ok: true });
  }
  // Honeypot: real people never fill the hidden "website" field.
  if (typeof body.website === "string" && body.website.trim() !== "") return json({ ok: true });

  const email = typeof body.email === "string" ? body.email.trim().toLowerCase() : "";
  if (!EMAIL.test(email) || email.length > 254) return json({ error: "invalid email" }, 400);
  const lang = UI_LANGS.has(String(body.lang)) ? String(body.lang) : "pl";

  const db = redis();
  if (!db) return json({ error: "waitlist not configured" }, 503);
  try {
    const added = (await cmd(db, ["SADD", "glos:waitlist", email])) as number;
    if (added === 1) {
      await cmd(db, ["HSET", `glos:waitlist:${email}`, "email", email, "lang", lang, "at", new Date().toISOString()]);
    }
    return json({ ok: true, already: added === 0 });
  } catch {
    return json({ error: "could not save" }, 502);
  }
}

// Admin export: GET /v1/waitlist with "Authorization: Bearer <GLOS_ADMIN_CODE>" returns CSV (?clicks=1: click counts).
export async function GET(req: Request): Promise<Response> {
  const admin = process.env.GLOS_ADMIN_CODE || "";
  const token = (req.headers.get("authorization") || "").replace(/^Bearer\s+/i, "").trim();
  if (!admin || token !== admin) return json({ error: "not allowed" }, 401);
  const db = redis();
  if (!db) return json({ error: "waitlist not configured" }, 503);
  if (new URL(req.url).searchParams.get("clicks")) {
    // The last 30 days of button clicks: { "2026-12-21": { "hero": 12, "plus": 3 }, … }
    const out: Record<string, Record<string, number>> = {};
    for (let i = 0; i < 30; i++) {
      const day = new Date(Date.now() - i * 86400_000).toISOString().slice(0, 10);
      const h = ((await cmd(db, ["HGETALL", `glos:clicks:${day}`])) as string[]) || [];
      if (!h.length) continue;
      out[day] = {};
      for (let j = 0; j + 1 < h.length; j += 2) out[day][h[j]] = Number(h[j + 1]);
    }
    return json(out);
  }
  const emails = ((await cmd(db, ["SMEMBERS", "glos:waitlist"])) as string[]) || [];
  const rows = ["email,lang,joined"];
  for (const e of emails.sort()) {
    const h = ((await cmd(db, ["HGETALL", `glos:waitlist:${e}`])) as string[]) || [];
    const m: Record<string, string> = {};
    for (let i = 0; i + 1 < h.length; i += 2) m[h[i]] = h[i + 1];
    rows.push([e, m.lang || "", m.at || ""].map((v) => `"${v.replace(/"/g, '""')}"`).join(","));
  }
  return new Response(rows.join("\n") + "\n", {
    headers: { "content-type": "text/csv; charset=utf-8", "content-disposition": 'attachment; filename="glos-waitlist.csv"', "cache-control": "no-store" },
  });
}
