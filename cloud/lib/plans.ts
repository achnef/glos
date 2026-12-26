// Plans and limits, as pure rules (no network), so they can be tested.
// Everything is counted in words. Nothing here sees what was said.

export type Phase = "full" | "slow" | "paused";
export type PlanName = "beta" | "code" | "trial" | "free" | "plus" | "team";

export type Standing = {
  plan: PlanName;
  /** full: normal; slow: no live text (uploads only); paused: dictation stops until `resets`. */
  phase: Phase;
  /** Words used in the current period. */
  words: number;
  /** The allowance shown to the person (null = no limit shown). For Plus this is the full-speed allowance. */
  limit: number | null;
  period: "week" | "month" | "trial";
  /** When the period ends (ISO). */
  resets: string;
  /** True at 80% or more of `limit` while still at full speed. */
  warn: boolean;
};

const n = (v: string | undefined, d: number) => (Number(v) > 0 ? Number(v) : d);

export function limits(env: Record<string, string | undefined> = process.env) {
  return {
    trialDays: n(env.GLOS_TRIAL_DAYS, 7),
    trialWords: n(env.GLOS_TRIAL_WORDS, 10_000),
    freeWeekly: n(env.GLOS_FREE_WEEKLY_WORDS, 1_000),
    plusFull: n(env.GLOS_PLUS_FULL_WORDS, 100_000),
    plusCap: n(env.GLOS_PLUS_CAP_WORDS, 170_000),
    codeWeekly: n(env.GLOS_CODE_WEEKLY_WORDS, 20_000),
  };
}

/** Monday of the current week (UTC), as YYYY-MM-DD. */
export function weekStart(now = new Date()): string {
  const d = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
  d.setUTCDate(d.getUTCDate() - ((d.getUTCDay() + 6) % 7));
  return d.toISOString().slice(0, 10);
}

export function nextWeek(now = new Date()): string {
  const d = new Date(weekStart(now) + "T00:00:00Z");
  d.setUTCDate(d.getUTCDate() + 7);
  return d.toISOString();
}

/** YYYY-MM (UTC). */
export function monthKey(now = new Date()): string {
  return now.toISOString().slice(0, 7);
}

export function nextMonth(now = new Date()): string {
  return new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() + 1, 1)).toISOString();
}

export type Facts = {
  kind: "user" | "code";
  /** Value of the plan key: "plus", "team", or empty. */
  plan: string;
  /** GLOS_BILLING=1: limits and plans are on. Off = free beta: nobody is limited (beta codes still are). */
  billing: boolean;
  now: Date;
  /** First time this account was seen with billing on (ms). */
  since: number;
  trialWords: number;
  weekWords: number;
  monthWords: number;
};

export function decide(f: Facts, env: Record<string, string | undefined> = process.env): Standing {
  const L = limits(env);
  const warn = (words: number, limit: number) => words >= 0.8 * limit;

  if (f.kind === "code") {
    const paused = f.weekWords >= L.codeWeekly;
    return { plan: "code", phase: paused ? "paused" : "full", words: f.weekWords, limit: L.codeWeekly, period: "week", resets: nextWeek(f.now), warn: !paused && warn(f.weekWords, L.codeWeekly) };
  }
  if (!f.billing) {
    return { plan: "beta", phase: "full", words: f.weekWords, limit: null, period: "week", resets: nextWeek(f.now), warn: false };
  }
  if (f.plan === "plus" || f.plan === "team") {
    const w = f.monthWords;
    const phase: Phase = w >= L.plusCap ? "paused" : w >= L.plusFull ? "slow" : "full";
    return { plan: f.plan, phase, words: w, limit: L.plusFull, period: "month", resets: nextMonth(f.now), warn: phase === "full" && warn(w, L.plusFull) };
  }
  const trialEnds = f.since + L.trialDays * 86_400_000;
  if (f.now.getTime() < trialEnds && f.trialWords < L.trialWords) {
    return { plan: "trial", phase: "full", words: f.trialWords, limit: L.trialWords, period: "trial", resets: new Date(trialEnds).toISOString(), warn: warn(f.trialWords, L.trialWords) };
  }
  const paused = f.weekWords >= L.freeWeekly;
  return { plan: "free", phase: paused ? "paused" : "full", words: f.weekWords, limit: L.freeWeekly, period: "week", resets: nextWeek(f.now), warn: !paused && warn(f.weekWords, L.freeWeekly) };
}

/**
 * Words left before dictation pauses (Infinity when there is no limit). For Plus this runs to the hard cap,
 * through slow mode, since recordings and links are uploads anyway.
 */
export function wordsLeft(s: Standing, env: Record<string, string | undefined> = process.env): number {
  if (s.phase === "paused") return 0;
  const cap = s.plan === "plus" || s.plan === "team" ? limits(env).plusCap : s.limit;
  return cap == null ? Infinity : Math.max(0, cap - s.words);
}

/** The error the apps get when dictation is paused. Status 429 is what all apps already treat as "limit reached". */
export function pausedBody(s: Standing) {
  const msg =
    s.plan === "plus" || s.plan === "team"
      ? "monthly limit reached"
      : s.plan === "code"
        ? "weekly limit reached"
        : s.plan === "trial" || s.period === "week"
          ? "free words used up"
          : "limit reached";
  return { error: msg, plan: s.plan, resets: s.resets };
}

// ---- RevenueCat webhooks (App Store, Google Play and web purchases in one place) ----

export type RcEvent = {
  type?: string;
  app_user_id?: string;
  original_app_user_id?: string;
  aliases?: string[];
  expiration_at_ms?: number | null;
  entitlement_ids?: string[] | null;
  transferred_from?: string[];
  transferred_to?: string[];
  environment?: string;
  price_in_purchased_currency?: number;
  currency?: string;
  price?: number;
};

export type PlanChange = { uid: string; action: "grant"; untilMs: number } | { uid: string; action: "revoke" };

const GRANT = new Set(["INITIAL_PURCHASE", "RENEWAL", "PRODUCT_CHANGE", "UNCANCELLATION", "NON_RENEWING_PURCHASE", "SUBSCRIPTION_EXTENDED", "TEMPORARY_ENTITLEMENT_GRANT"]);
/** Days of access kept after the store's expiry, so a late renewal never cuts someone off. */
const GRACE_MS = 3 * 86_400_000;

/** Our account ids are Firebase ids; RevenueCat's anonymous ids are ignored. */
const ours = (id?: string) => !!id && !id.startsWith("$RCAnonymousID") && /^[A-Za-z0-9_-]{6,128}$/.test(id);

export function planChanges(e: RcEvent, now = Date.now()): PlanChange[] {
  const type = e.type || "";
  if (e.entitlement_ids && e.entitlement_ids.length && !e.entitlement_ids.includes("plus")) return [];
  const uid = ours(e.app_user_id) ? e.app_user_id! : ours(e.original_app_user_id) ? e.original_app_user_id! : "";
  if (GRANT.has(type) && uid) {
    const until = e.expiration_at_ms && e.expiration_at_ms > now ? e.expiration_at_ms + GRACE_MS : now + 35 * 86_400_000;
    return [{ uid, action: "grant", untilMs: until }];
  }
  if (type === "EXPIRATION" && uid) return [{ uid, action: "revoke" }];
  if (type === "TRANSFER") {
    return [
      ...(e.transferred_from || []).filter(ours).map((u) => ({ uid: u, action: "revoke" as const })),
      ...(e.transferred_to || []).filter(ours).map((u) => ({ uid: u, action: "grant" as const, untilMs: now + 35 * 86_400_000 })),
    ];
  }
  // CANCELLATION and BILLING_ISSUE: access stays until the paid time ends (the grant above expires by itself).
  return [];
}

/** Calendar quarter, e.g. 2026Q4. */
export function quarterKey(now = new Date()): string {
  return `${now.getUTCFullYear()}Q${Math.floor(now.getUTCMonth() / 3) + 1}`;
}

/** Gross amount the customer paid, in złoty (other currencies via the USD price). Used for the quarterly total on the admin page. */
export function grossPln(e: RcEvent, usdPln = 4.16): number {
  if (e.currency === "PLN" && typeof e.price_in_purchased_currency === "number") return e.price_in_purchased_currency;
  return typeof e.price === "number" ? e.price * usdPln : 0;
}
