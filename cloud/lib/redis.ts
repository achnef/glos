// Upstash Redis over REST (Vercel Marketplace → Upstash for Redis). Holds the waitlist and
// each account's synced data: dictionary, settings, plan and weekly usage. No SQL, no setup.

export type Db = { url: string; token: string };

export function redis(): Db | null {
  const url = process.env.KV_REST_API_URL || process.env.UPSTASH_REDIS_REST_URL;
  const token = process.env.KV_REST_API_TOKEN || process.env.UPSTASH_REDIS_REST_TOKEN;
  return url && token ? { url: url.replace(/\/$/, ""), token } : null;
}

export async function cmd(db: Db, args: (string | number)[]): Promise<unknown> {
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

/** Keys for one account. */
export const key = {
  dict: (uid: string) => `glos:u:${uid}:dict`,
  notes: (uid: string) => `glos:u:${uid}:notes`,
  ai: (uid: string, day: string) => `glos:u:${uid}:ai:${day}`,
  settings: (uid: string) => `glos:u:${uid}:settings`,
  plan: (uid: string) => `glos:u:${uid}:plan`,
  usage: (uid: string, week: string) => `glos:u:${uid}:usage:${week}`,
  month: (uid: string, month: string) => `glos:u:${uid}:month:${month}`,
  since: (uid: string) => `glos:u:${uid}:since`,
  trial: (uid: string) => `glos:u:${uid}:trial`,
  revenue: (quarter: string) => `glos:revenue:${quarter}`,
  link: (sid: string) => `glos:link:${sid}`,
};
