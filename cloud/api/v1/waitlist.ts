import { json } from "../../lib/common.js";

// Website waitlist. Emails are stored in Upstash Redis (Vercel Marketplace → Upstash for Redis).
// Vercel sets KV_REST_API_URL / KV_REST_API_TOKEN (or UPSTASH_REDIS_REST_URL / _TOKEN).

const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/;

function redis(): { url: string; token: string } | null {
  const url = process.env.KV_REST_API_URL || process.env.UPSTASH_REDIS_REST_URL;
  const token = process.env.KV_REST_API_TOKEN || process.env.UPSTASH_REDIS_REST_TOKEN;
  return url && token ? { url: url.replace(/\/$/, ""), token } : null;
}

async function cmd(db: { url: string; token: string }, args: (string | number)[]): Promise<unknown> {
  const r = await fetch(db.url, {
    method: "POST",
    headers: { authorization: `Bearer ${db.token}`, "content-type": "application/json" },
    body: JSON.stringify(args),
  });
  if (!r.ok) throw new Error(`redis ${r.status}`);
  const data = (await r.json()) as { result?: unknown; error?: string };
  if (data.error) throw new Error(data.error);
  return data.result;
}

export async function POST(req: Request): Promise<Response> {
  let body: { email?: unknown; lang?: unknown; website?: unknown };
  try {
    body = await req.json();
  } catch {
    return json({ error: "expected JSON" }, 400);
  }
  // Honeypot: real people never fill the hidden "website" field.
  if (typeof body.website === "string" && body.website.trim() !== "") return json({ ok: true });

  const email = typeof body.email === "string" ? body.email.trim().toLowerCase() : "";
  if (!EMAIL.test(email) || email.length > 254) return json({ error: "invalid email" }, 400);
  const lang = body.lang === "en" ? "en" : "pl";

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

// Admin export: GET /v1/waitlist with "Authorization: Bearer <GLOS_ADMIN_CODE>" returns CSV.
export async function GET(req: Request): Promise<Response> {
  const admin = process.env.GLOS_ADMIN_CODE || "";
  const token = (req.headers.get("authorization") || "").replace(/^Bearer\s+/i, "").trim();
  if (!admin || token !== admin) return json({ error: "not allowed" }, 401);
  const db = redis();
  if (!db) return json({ error: "waitlist not configured" }, 503);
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
