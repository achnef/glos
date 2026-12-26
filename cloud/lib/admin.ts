// Admin API, served at /v1/admin through /api/v1/config (vercel.json rewrite: the Hobby plan allows 12 functions).
// Two roles, both by verified email: owners (GLOS_ADMIN_EMAILS, comma-separated) and the admins they add on the page.
// Admins can do everything except add or remove admins. Nobody can block an owner or an admin.
// It shows counts, account details and messages people sent to the admin: never their profile (name, birthday),
// notes, dictionary entries, settings or anything dictated.
//
// GET  /v1/admin?do=overview | users | user&uid= | messages | codes | waitlist | system | audit | admins
// POST /v1/admin  { action: "plan" | "reset-trial" | "reset-usage" | "block" | "suspend" | "unblock" | "wipe" | "answered" | "note", uid, plan?, until?, reason?, note? }
// POST /v1/admin  { action: "admin-add" | "admin-remove", email }   (owners only)
import { json } from "./common.js";
import { firebase, idt } from "./firebase.js";
import { cmd, key, pipe, redis, type Db } from "./redis.js";
import { codeId } from "./auth.js";
import { forgetCmds } from "./activity.js";
import { mailReady } from "./mail.js";
import { parseBlock } from "./profile.js";
import { adminRole } from "./admins.js";
import { MAX_ADMINS, UID, adminEmails, checkAction, checkAdminChange, costPln, dayKey, summarize, type Action } from "./admin-rules.js";
import { decide, limits, monthKey, quarterKey, weekStart, type Standing } from "./plans.js";

const DAY = 86_400_000;

type Admin = { email: string; owner: boolean };

/** The admin, or an error Response. */
async function requireAdmin(req: Request): Promise<Admin | Response> {
  if (!adminEmails().length) return json({ error: "admin not configured: set GLOS_ADMIN_EMAILS" }, 503);
  const fb = firebase();
  if (!fb) return json({ error: "accounts not configured" }, 503);
  const token = (req.headers.get("authorization") || "").replace(/^Bearer\s+/i, "").trim();
  if (token.split(".").length !== 3) return json({ error: "sign in required" }, 401);
  const { status, data } = await idt(fb, "lookup", { idToken: token }).catch(() => ({ status: 503, data: null }));
  if (status >= 500) return json({ error: "auth service unavailable" }, 503);
  const u = data?.users?.[0] as { email?: string; emailVerified?: boolean } | undefined;
  const email = (u?.email || "").toLowerCase();
  if (status !== 200 || !email) return json({ error: "sign in required" }, 401);
  let role;
  try { role = await adminRole(redis(), email, u?.emailVerified); } catch { return json({ error: "storage error" }, 502); }
  if (!role) return json({ error: "not an admin" }, 403);
  return { email, owner: role === "owner" };
}

const hash = (v: unknown): Record<string, string> => {
  const a = (Array.isArray(v) ? v : []) as string[];
  const m: Record<string, string> = {};
  for (let i = 0; i + 1 < a.length; i += 2) m[a[i]] = a[i + 1];
  return m;
};

function chunks<T>(a: T[], n: number): T[][] {
  const out: T[][] = [];
  for (let i = 0; i < a.length; i += n) out.push(a.slice(i, i + n));
  return out;
}

const days = (n: number, now = new Date()) => Array.from({ length: n }, (_, i) => dayKey(new Date(now.getTime() - i * DAY)));

export type Row = {
  uid: string;
  email: string;
  created: number | null;
  seen: number | null;
  platform: string;
  /** Plan as the apps see it (beta, trial, free, plus, team). */
  plan: Standing["plan"];
  phase: Standing["phase"];
  /** Plan set on the account (store purchase or by hand), with its end. */
  setPlan: string | null;
  setPlanUntil: number | null;
  weekWords: number;
  monthWords: number;
  trialWords: number;
  blocked: boolean;
  /** End of a suspension (ISO); null when not blocked or blocked with no end. */
  blockedUntil: string | null;
  blockedReason: string;
};

/** Builds one row from raw Redis values. */
export function toRow(uid: string, u: Record<string, string>, v: (string | null)[], pttl: number, billing: boolean, now = new Date()): Row {
  const [plan, since, trial, week, month, blocked] = v;
  const n = (x: string | null | undefined) => Number(x) || 0;
  const s = decide({ kind: "user", plan: plan || "", billing, now, since: n(since) || now.getTime(), trialWords: n(trial), weekWords: n(week), monthWords: n(month) });
  return {
    uid,
    email: u.email || "",
    created: n(u.created) || null,
    seen: n(u.seen) || null,
    platform: u.platform || "",
    plan: s.plan,
    phase: s.phase,
    setPlan: plan || null,
    setPlanUntil: plan && pttl > 0 ? now.getTime() + pttl : null,
    weekWords: n(week),
    monthWords: n(month),
    trialWords: n(trial),
    blocked: !!blocked,
    blockedUntil: parseBlock(blocked)?.until ?? null,
    blockedReason: parseBlock(blocked)?.reason ?? "",
  };
}

async function loadRows(db: Db, uids: string[], now = new Date()): Promise<Row[]> {
  const billing = process.env.GLOS_BILLING === "1";
  const wk = weekStart(now), mo = monthKey(now);
  const rows: Row[] = [];
  for (const part of chunks(uids, 150)) {
    const cmds = part.flatMap((id) => [
      ["HGETALL", key.user(id)],
      ["MGET", key.plan(id), key.since(id), key.trial(id), key.usage(id, wk), key.month(id, mo), key.blocked(id)],
      ["PTTL", key.plan(id)],
    ]);
    const res = await pipe(db, cmds);
    part.forEach((id, i) => rows.push(toRow(id, hash(res[i * 3]), (res[i * 3 + 1] as (string | null)[]) || [], Number(res[i * 3 + 2]) || -1, billing, now)));
  }
  return rows;
}

async function allUids(db: Db): Promise<string[]> {
  return ((await cmd(db, ["ZRANGE", key.users, 0, -1])) as string[]) || [];
}

async function overview(db: Db) {
  const now = new Date();
  const d30 = days(30, now);
  const rows = await loadRows(db, await allUids(db), now);
  const cmds: (string | number)[][] = [
    ["PFCOUNT", key.dau(d30[0])],
    ["PFCOUNT", ...d30.slice(0, 7).map(key.dau)],
    ["PFCOUNT", ...d30.map(key.dau)],
    ["GET", key.revenue(quarterKey(now))],
    ["SCARD", "glos:waitlist"],
    ...d30.map((d) => ["PFCOUNT", key.dau(d)]),
    ...d30.map((d) => ["HGETALL", key.day(d)]),
    ["ZCARD", key.inbox],
  ];
  const r = await pipe(db, cmds);
  const dayCounts = d30.map((d, i) => ({ day: d, active: Number(r[5 + i]) || 0, ...hash(r[35 + i]) }));
  const signups: Record<string, number> = {};
  for (const row of rows) if (row.created) signups[dayKey(new Date(row.created))] = (signups[dayKey(new Date(row.created))] || 0) + 1;
  const series = dayCounts
    .map((d: Record<string, string | number>) => ({ day: String(d.day), active: Number(d.active) || 0, words: Number(d.words) || 0, signups: signups[String(d.day)] || 0 }))
    .reverse();
  const sum = (n: number) => series.slice(-n).reduce((a, s) => a + s.words, 0);
  const platforms: Record<string, number> = {};
  for (const d of dayCounts) for (const [k, v] of Object.entries(d)) if (k.startsWith("w:")) platforms[k.slice(2)] = (platforms[k.slice(2)] || 0) + Number(v);
  const costPer10k = Number(process.env.GLOS_COST_PER_10K_PLN) || 1.4;
  const limit = Number(process.env.GLOS_QUARTER_LIMIT_PLN) || null; // optional: only shown when set
  const revenue = Math.round((Number(r[3]) || 0) * 100) / 100;
  return {
    ...summarize(rows, now),
    active: { today: Number(r[0]) || 0, week: Number(r[1]) || 0, month: Number(r[2]) || 0 },
    words: { today: series[series.length - 1]?.words || 0, week: sum(7), month: sum(30) },
    platforms,
    cost: { month: costPln(sum(30), costPer10k), per10k: costPer10k },
    revenue: { quarter: quarterKey(now), grossPln: revenue, limitPln: limit, percent: limit ? Math.round((revenue / limit) * 100) : null },
    waitlist: Number(r[4]) || 0,
    messages: Number(r[65]) || 0,
    billing: process.env.GLOS_BILLING === "1",
    series,
    since: series.find((s) => s.active || s.words)?.day || null,
  };
}

type Message = { at: number; email: string; text: string };

const parseAll = (v: unknown): Message[] =>
  ((v as string[]) || []).map((s) => { try { return JSON.parse(s) as Message; } catch { return null; } }).filter((m): m is Message => !!m);

/** People waiting for an answer, newest first, with everything they wrote. */
async function messages(db: Db) {
  const uids = ((await cmd(db, ["ZREVRANGE", key.inbox, 0, 199])) as string[]) || [];
  const r = await pipe(db, uids.flatMap((id) => [["LRANGE", key.messages(id), 0, 49], ["GET", key.blocked(id)]]));
  return uids.map((uid, i) => {
    const list = parseAll(r[i * 2]);
    return { uid, email: list[0]?.email || "", blocked: !!r[i * 2 + 1], messages: list };
  }).filter((t) => t.messages.length);
}

async function userDetail(db: Db, uid: string) {
  const now = new Date();
  const [row] = await loadRows(db, [uid], now);
  const weeks = Array.from({ length: 8 }, (_, i) => weekStart(new Date(now.getTime() - i * 7 * DAY)));
  const months = Array.from({ length: 6 }, (_, i) => monthKey(new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() - i, 1))));
  const r = await pipe(db, [
    ["MGET", ...weeks.map((w) => key.usage(uid, w))],
    ["MGET", ...months.map((m) => key.month(uid, m))],
    ["GET", key.ai(uid, dayKey(now))],
    ["LRANGE", key.audit, 0, 999],
    ["HLEN", key.dict(uid)],
    ["HLEN", key.notes(uid)],
    ["LRANGE", key.messages(uid), 0, 49],
    ["GET", key.adminNote(uid)],
  ]);
  const w = (r[0] as (string | null)[]) || [], m = (r[1] as (string | null)[]) || [];
  const audit = ((r[3] as string[]) || []).map((s) => { try { return JSON.parse(s); } catch { return null; } }).filter((a) => a && a.uid === uid);
  return {
    ...row,
    weeks: weeks.map((k, i) => ({ week: k, words: Number(w[i]) || 0 })),
    months: months.map((k, i) => ({ month: k, words: Number(m[i]) || 0 })),
    aiToday: Number(r[2]) || 0,
    // Sizes only; the content is never read here.
    dictionaryEntries: Number(r[4]) || 0,
    notes: Number(r[5]) || 0,
    messages: parseAll(r[6]),
    note: (r[7] as string | null) || "",
    audit,
  };
}

async function codes(db: Db) {
  const list = (process.env.GLOS_ACCESS_CODES || "").split(",").map((c) => c.trim()).filter(Boolean);
  const now = new Date();
  const ids = await Promise.all(list.map(codeId));
  const r = await pipe(db, ids.flatMap((id) => [["MGET", key.usage(id, weekStart(now)), key.month(id, monthKey(now))], ["HGETALL", key.code(id)]]));
  const L = limits();
  return list.map((c, i) => {
    const v = (r[i * 2] as (string | null)[]) || [];
    const h = hash(r[i * 2 + 1]);
    return { label: c.length > 4 ? c.slice(0, 4) + "…" : "…", id: ids[i], weekWords: Number(v[0]) || 0, monthWords: Number(v[1]) || 0, weeklyLimit: L.codeWeekly, seen: Number(h.seen) || null, platform: h.platform || "" };
  });
}

async function waitlist(db: Db) {
  const emails = ((await cmd(db, ["SMEMBERS", "glos:waitlist"])) as string[]) || [];
  const r = await pipe(db, emails.map((e) => ["HGETALL", `glos:waitlist:${e}`]));
  const people = emails.map((e, i) => ({ email: e, lang: hash(r[i]).lang || "", at: hash(r[i]).at || "" })).sort((a, b) => b.at.localeCompare(a.at));
  const d30 = days(30);
  const c = await pipe(db, d30.map((d) => ["HGETALL", `glos:clicks:${d}`]));
  const clicks = d30.map((d, i) => ({ day: d, ...Object.fromEntries(Object.entries(hash(c[i])).map(([k, v]) => [k, Number(v)])) })).filter((d) => Object.keys(d).length > 1);
  return { count: people.length, people, clicks };
}

function system() {
  const e = process.env;
  const on = (k: string) => !!e[k];
  return {
    region: e.VERCEL_REGION || "fra1",
    commit: (e.VERCEL_GIT_COMMIT_SHA || "").slice(0, 7) || null,
    flags: {
      billing: e.GLOS_BILLING === "1",
      enforceLimits: e.GLOS_ENFORCE_LIMITS === "1",
      realtime: e.GLOS_REALTIME || null,
      ignoreSandbox: e.REVENUECAT_IGNORE_SANDBOX === "1",
    },
    configured: {
      mistral: on("MISTRAL_API_KEY"),
      firebase: on("FIREBASE_API_KEY") && on("FIREBASE_PROJECT_ID"),
      redis: !!redis(),
      revenuecatWebhook: on("REVENUECAT_WEBHOOK_AUTH"),
      revenuecatIos: on("REVENUECAT_IOS_KEY"),
      revenuecatAndroid: on("REVENUECAT_ANDROID_KEY"),
      webCheckout: on("GLOS_WEB_CHECKOUT_URL"),
      messageAlerts: mailReady(),
      accessCodes: (e.GLOS_ACCESS_CODES || "").split(",").filter((c) => c.trim()).length,
      admins: adminEmails().length,
    },
    limits: { ...limits(), aiDailyRequests: Number(e.GLOS_AI_DAILY_REQUESTS) || 200 },
    firebaseConsole: e.FIREBASE_PROJECT_ID ? `https://console.firebase.google.com/project/${e.FIREBASE_PROJECT_ID}/authentication/users` : null,
  };
}

/** Admins added on the page, by email. */
async function addedAdmins(db: Db) {
  return Object.entries(hash(await cmd(db, ["HGETALL", key.admins]))).map(([email, v]) => {
    let j: { by?: string; at?: string } = {};
    try { j = JSON.parse(v); } catch { /* still listed, so it can be removed */ }
    return { email, by: j.by || "", at: j.at || "" };
  }).sort((a, b) => a.email.localeCompare(b.email));
}

const log = (db: Db, entry: Record<string, unknown>) => pipe(db, [["LPUSH", key.audit, JSON.stringify(entry)], ["LTRIM", key.audit, 0, 999]]);

async function changeAdmin(db: Db, me: Admin, a: { action?: string; email?: unknown }): Promise<Response> {
  if (!me.owner) return json({ error: "only an owner can add or remove admins" }, 403);
  const c = checkAdminChange(a, adminEmails());
  if (typeof c === "string") return json({ error: c }, 400);
  const at = new Date().toISOString();
  if (c.kind === "admin-add") {
    if (Number(await cmd(db, ["HLEN", key.admins])) >= MAX_ADMINS) return json({ error: `at most ${MAX_ADMINS} added admins` }, 400);
    await cmd(db, ["HSET", key.admins, c.email, JSON.stringify({ by: me.email, at })]);
  } else await cmd(db, ["HDEL", key.admins, c.email]);
  await log(db, { at, by: me.email, action: c.kind, uid: "", email: c.email });
  return json({ ok: true });
}

export async function adminGet(req: Request): Promise<Response> {
  const admin = await requireAdmin(req);
  if (admin instanceof Response) return admin;
  const url = new URL(req.url);
  const what = url.searchParams.get("do") || "overview";
  if (what === "system") return json({ ...system(), you: admin.email, owner: admin.owner });
  const db = redis();
  if (!db) return json({ error: "storage not configured" }, 503);
  try {
    switch (what) {
      case "overview": return json(await overview(db));
      case "users": return json({ users: await loadRows(db, await allUids(db)) });
      case "user": {
        const uid = url.searchParams.get("uid") || "";
        if (!UID.test(uid)) return json({ error: "bad uid" }, 400);
        return json(await userDetail(db, uid));
      }
      case "codes": return json({ codes: await codes(db) });
      case "messages": return json({ threads: await messages(db) });
      case "admins": return json({ owners: adminEmails(), admins: await addedAdmins(db), owner: admin.owner });
      case "waitlist": return json(await waitlist(db));
      case "audit": {
        const a = ((await cmd(db, ["LRANGE", key.audit, 0, 199])) as string[]) || [];
        return json({ audit: a.map((s) => { try { return JSON.parse(s); } catch { return null; } }).filter(Boolean) });
      }
      default: return json({ error: "unknown" }, 400);
    }
  } catch {
    return json({ error: "storage error" }, 502);
  }
}

/** Redis commands for a checked action (all but wipe). */
function actionCmds(c: Exclude<ReturnType<typeof checkAction>, string>, now = new Date()): (string | number)[][] {
  const uid = c.uid;
  switch (c.kind) {
    case "plan":
      if (c.plan === "none") return [["DEL", key.plan(uid)]];
      return [c.untilMs ? ["SET", key.plan(uid), c.plan, "PXAT", c.untilMs] : ["SET", key.plan(uid), c.plan]];
    case "reset-trial": return [["DEL", key.since(uid), key.trial(uid)]];
    case "reset-usage": return [["DEL", key.usage(uid, weekStart(now)), key.month(uid, monthKey(now))]];
    case "block": return [["SET", key.blocked(uid), JSON.stringify({ until: null, reason: c.reason })]];
    case "suspend": return [["SET", key.blocked(uid), JSON.stringify({ until: new Date(c.untilMs).toISOString(), reason: c.reason }), "PXAT", c.untilMs]];
    case "note": return [c.note ? ["SET", key.adminNote(uid), c.note] : ["DEL", key.adminNote(uid)]];
    case "answered": return [["ZREM", key.inbox, uid]];
    case "unblock": return [["DEL", key.blocked(uid)]];
    default: return [];
  }
}

export async function adminPost(req: Request): Promise<Response> {
  const admin = await requireAdmin(req);
  if (admin instanceof Response) return admin;
  const db = redis();
  if (!db) return json({ error: "storage not configured" }, 503);
  let a: Action;
  try { a = (await req.json()) as Action; } catch { return json({ error: "expected JSON" }, 400); }
  if (a?.action === "admin-add" || a?.action === "admin-remove") {
    try { return await changeAdmin(db, admin, a as unknown as { action: string; email?: unknown }); } catch { return json({ error: "storage error" }, 502); }
  }
  const c = checkAction(a);
  if (typeof c === "string") return json({ error: c }, 400);
  try {
    const email = (hash(await cmd(db, ["HGETALL", key.user(c.uid)])).email || "").toLowerCase();
    if ((c.kind === "block" || c.kind === "suspend") && email && (await adminRole(db, email, true))) return json({ error: "an admin account can't be blocked" }, 400);
    if (c.kind === "wipe") {
      // Same data as DELETE /v1/account. The Firebase sign-in itself can only be removed in the Firebase console.
      const uid = c.uid;
      const blocked = !!(await cmd(db, ["GET", key.blocked(uid)]));
      const extra = (await Promise.all([key.usage(uid, "*"), key.month(uid, "*"), key.ai(uid, "*")].map((p) => cmd(db, ["KEYS", p])))).flat() as string[];
      await pipe(db, [["DEL", key.dict(uid), key.settings(uid), key.plan(uid), key.notes(uid), key.since(uid), key.trial(uid), ...extra], ...forgetCmds(uid, blocked)]);
    } else {
      await pipe(db, actionCmds(c));
    }
    const entry = { at: new Date().toISOString(), by: admin.email, action: c.kind, uid: c.uid, email, plan: c.kind === "plan" ? c.plan : undefined, until: (c.kind === "plan" || c.kind === "suspend") && c.untilMs ? new Date(c.untilMs).toISOString() : undefined, reason: (c.kind === "block" || c.kind === "suspend") && c.reason ? c.reason : undefined };
    await log(db, entry);
    return json({ ok: true, note: "Apps pick up plan and block changes within about 5 minutes." });
  } catch {
    return json({ error: "storage error" }, 502);
  }
}
