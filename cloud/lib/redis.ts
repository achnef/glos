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

/** Several commands in one round trip (Upstash /pipeline). A failed command gives null, not an exception. */
export async function pipe(db: Db, cmds: (string | number)[][]): Promise<unknown[]> {
  if (!cmds.length) return [];
  const r = await fetch(`${db.url}/pipeline`, {
    method: "POST",
    headers: { authorization: `Bearer ${db.token}`, "content-type": "application/json" },
    body: JSON.stringify(cmds),
  });
  if (!r.ok) throw new Error(`redis ${r.status}`);
  const data = (await r.json()) as { result?: unknown; error?: string }[];
  return data.map((d) => (d && !d.error ? d.result : null));
}

/** Keys for one account. */
export const key = {
  dict: (uid: string) => `glos:u:${uid}:dict`,
  notes: (uid: string) => `glos:u:${uid}:notes`,
  ai: (uid: string, day: string) => `glos:u:${uid}:ai:${day}`,
  settings: (uid: string) => `glos:u:${uid}:settings`,
  /** JSON: first name, last name, birthday (all optional, entered by the person). */
  profile: (uid: string) => `glos:u:${uid}:profile`,
  /** List of the person's messages to the admin (JSON), newest first. */
  messages: (uid: string) => `glos:u:${uid}:messages`,
  messageCount: (uid: string, day: string) => `glos:u:${uid}:messages:${day}`,
  plan: (uid: string) => `glos:u:${uid}:plan`,
  usage: (uid: string, week: string) => `glos:u:${uid}:usage:${week}`,
  month: (uid: string, month: string) => `glos:u:${uid}:month:${month}`,
  since: (uid: string) => `glos:u:${uid}:since`,
  trial: (uid: string) => `glos:u:${uid}:trial`,
  revenue: (quarter: string) => `glos:revenue:${quarter}`,
  link: (sid: string) => `glos:link:${sid}`,
  // Admin and statistics. Counts and account details only, never what anyone said or wrote.
  /** JSON { until, reason } (see parseBlock); the key expires when a suspension ends. */
  blocked: (uid: string) => `glos:u:${uid}:blocked`,
  /** Hash: email, created (first seen, ms), seen (last seen, ms), platform. */
  user: (uid: string) => `glos:user:${uid}`,
  /** Sorted set of account ids by first seen (ms). */
  users: "glos:users",
  /** Sorted set of account ids by last seen (ms). */
  seen: "glos:seen",
  /** HyperLogLog of accounts active that day (YYYY-MM-DD). */
  dau: (day: string) => `glos:dau:${day}`,
  /** Hash for one day: words, w:<platform>. */
  day: (day: string) => `glos:day:${day}`,
  /** Hash per beta code label: seen, platform. */
  code: (id: string) => `glos:code:${id}`,
  /** Hash of added admins: email → JSON { by, at }. The owners are in GLOS_ADMIN_EMAILS. */
  admins: "glos:admins",
  /** The admin's own note about an account. */
  adminNote: (uid: string) => `glos:u:${uid}:adminnote`,
  /** Sorted set of account ids with a message waiting for an answer, by time (ms). */
  inbox: "glos:inbox",
  /** List of admin actions, newest first (JSON). */
  audit: "glos:audit",
};
