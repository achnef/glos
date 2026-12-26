import { json } from "./common.js";
import { cmd, key, redis } from "./redis.js";
import { grossPln, planChanges, quarterKey, type RcEvent } from "./plans.js";

// Served at /v1/billing/revenuecat (through /api/v1/config, see vercel.json: the Hobby plan allows 12 functions).
// RevenueCat calls this when someone subscribes, renews, cancels or their plan ends — on iPhone,
// Android or the website. It sets the account's plan to "plus" until the paid time ends (plus 3 days).
// Set the same secret in RevenueCat (Integrations → Webhooks → Authorization header) and in Vercel
// as REVENUECAT_WEBHOOK_AUTH. In RevenueCat the apps log in with the Glosay account id, so
// app_user_id is the account.
export async function revenuecatWebhook(req: Request): Promise<Response> {
  const secret = process.env.REVENUECAT_WEBHOOK_AUTH;
  if (!secret) return json({ error: "billing not configured" }, 503);
  const given = (req.headers.get("authorization") || "").replace(/^Bearer\s+/i, "").trim();
  if (given !== secret.replace(/^Bearer\s+/i, "").trim()) return json({ error: "unauthorized" }, 401);
  const db = redis();
  if (!db) return json({ error: "storage not configured" }, 503);

  let event: RcEvent;
  try {
    event = ((await req.json()) as { event?: RcEvent }).event || {};
  } catch {
    return json({ error: "bad body" }, 400);
  }
  if (event.environment === "SANDBOX" && process.env.REVENUECAT_IGNORE_SANDBOX === "1") return json({ ok: true, ignored: "sandbox" });

  try {
    for (const c of planChanges(event)) {
      if (c.action === "grant") {
        await cmd(db, ["SET", key.plan(c.uid), "plus", "PXAT", c.untilMs]);
      } else if (((await cmd(db, ["GET", key.plan(c.uid)])) as string | null) === "plus") {
        // Only Plus bought in a store is removed; a plan set by hand (team) stays.
        await cmd(db, ["DEL", key.plan(c.uid)]);
      }
    }
    // Money taken this quarter (gross, what customers paid), shown on the admin page. GLOS_QUARTER_LIMIT_PLN adds an optional limit to watch.
    const pln = event.environment === "SANDBOX" ? 0 : grossPln(event, Number(process.env.GLOS_USD_PLN) || 4.16);
    if (pln) {
      const total = Number(await cmd(db, ["INCRBYFLOAT", key.revenue(quarterKey()), pln.toFixed(2)]));
      const limit = Number(process.env.GLOS_QUARTER_LIMIT_PLN) || null;
      if (limit && total >= 0.8 * limit) console.warn(`revenue this quarter ${total.toFixed(2)} zł — ${Math.round((total / limit) * 100)}% of the ${limit} zł limit`);
    }
  } catch {
    return json({ error: "storage error" }, 502); // RevenueCat retries
  }
  return json({ ok: true });
}

// GET with the same secret: money taken this quarter, for the founder.
export async function revenuecatRevenue(req: Request): Promise<Response> {
  const secret = process.env.REVENUECAT_WEBHOOK_AUTH;
  const given = (req.headers.get("authorization") || "").replace(/^Bearer\s+/i, "").trim();
  if (!secret || given !== secret.replace(/^Bearer\s+/i, "").trim()) return json({ error: "unauthorized" }, 401);
  const db = redis();
  if (!db) return json({ error: "storage not configured" }, 503);
  const q = quarterKey();
  const total = Number(await cmd(db, ["GET", key.revenue(q)])) || 0;
  const limit = Number(process.env.GLOS_QUARTER_LIMIT_PLN) || null;
  return json({ quarter: q, grossPln: Math.round(total * 100) / 100, limitPln: limit, percent: limit ? Math.round((total / limit) * 100) : null });
}
