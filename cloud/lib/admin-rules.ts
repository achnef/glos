// Pure rules for statistics and the admin page (no network, no imports), so they can be tested.

export type Platform = "ios" | "android" | "desktop" | "web" | "other";

/** The apps send no platform header, so this is a best guess from the User-Agent each one sends by default. */
export function platformOf(ua: string | null | undefined): Platform {
  const u = (ua || "").trim();
  if (!u) return "desktop"; // the Mac/Windows app (Rust reqwest) sends no User-Agent
  if (/okhttp|dalvik|android/i.test(u)) return "android";
  if (/cfnetwork|darwin|iphone|ipad/i.test(u)) return "ios";
  if (/mozilla/i.test(u)) return "web";
  return "other";
}

/** YYYY-MM-DD (UTC). */
export const dayKey = (now = new Date()) => now.toISOString().slice(0, 10);

/** Allowed admin emails from GLOS_ADMIN_EMAILS (comma-separated, any case). */
export function adminEmails(env: Record<string, string | undefined> = process.env): string[] {
  return (env.GLOS_ADMIN_EMAILS || "").split(",").map((e) => e.trim().toLowerCase()).filter(Boolean);
}

/** Who may use the admin API: a listed email that Firebase has verified. */
export function isAdmin(email: string | undefined, verified: boolean | undefined, allowed: string[]): boolean {
  const e = (email || "").trim().toLowerCase();
  return !!e && !!verified && allowed.includes(e);
}

/** Added admins at most; the owners come from GLOS_ADMIN_EMAILS. */
export const MAX_ADMINS = 20;

/** Checks adding or removing an admin by email. Returns the change, or an error message. */
export function checkAdminChange(a: { action?: string; email?: unknown }, owners: string[]): { kind: "admin-add" | "admin-remove"; email: string } | string {
  if (a.action !== "admin-add" && a.action !== "admin-remove") return "unknown action";
  const email = typeof a.email === "string" ? a.email.trim().toLowerCase() : "";
  if (email.length > 254 || !/^[^\s@<>"',]+@[^\s@<>"',]+\.[^\s@<>"',]+$/.test(email)) return "enter a full email address";
  if (owners.includes(email)) return "this person is an owner (set in Vercel)";
  return { kind: a.action, email };
}

export const UID = /^[A-Za-z0-9_-]{6,128}$/;

export type Action = { action: string; uid: string; plan?: string; until?: string | number | null; reason?: unknown; note?: unknown };

export type Checked =
  | { kind: "plan"; uid: string; plan: "plus" | "team" | "none"; untilMs: number | null }
  | { kind: "suspend"; uid: string; untilMs: number; reason: string }
  | { kind: "block"; uid: string; reason: string }
  | { kind: "note"; uid: string; note: string }
  | { kind: "reset-trial" | "reset-usage" | "unblock" | "wipe" | "answered"; uid: string };

/** Checks an admin action. Returns an error message for bad input. */
export function checkAction(a: Action, now = Date.now()): Checked | string {
  if (!a || !UID.test(a.uid || "")) return "bad uid";
  const text = (v: unknown) => (typeof v === "string" ? v.trim() : "");
  switch (a.action) {
    case "plan": {
      if (a.plan !== "plus" && a.plan !== "team" && a.plan !== "none") return "plan must be plus, team or none";
      if (a.plan === "none" || a.until == null || a.until === "") return { kind: "plan", uid: a.uid, plan: a.plan, untilMs: null };
      const until = typeof a.until === "number" ? a.until : Date.parse(String(a.until));
      if (!Number.isFinite(until) || until <= now) return "until must be a future date";
      return { kind: "plan", uid: a.uid, plan: a.plan, untilMs: until };
    }
    case "suspend": {
      const until = typeof a.until === "number" ? a.until : Date.parse(String(a.until ?? ""));
      if (!Number.isFinite(until) || until <= now) return "until must be a future date";
      if (text(a.reason).length > 300) return "reason is too long";
      return { kind: "suspend", uid: a.uid, untilMs: until, reason: text(a.reason) };
    }
    case "block":
      if (text(a.reason).length > 300) return "reason is too long";
      return { kind: "block", uid: a.uid, reason: text(a.reason) };
    case "note":
      if (text(a.note).length > 2000) return "note is too long";
      return { kind: "note", uid: a.uid, note: text(a.note) };
    case "reset-trial":
    case "reset-usage":
    case "unblock":
    case "wipe":
    case "answered":
      return { kind: a.action, uid: a.uid };
    default:
      return "unknown action";
  }
}

export type RowLike = { created: number | null; plan: string; phase: string; blocked: boolean };

/** Headline numbers for the overview tab. */
export function summarize(rows: RowLike[], now = new Date()) {
  const t = now.getTime();
  const DAY = 86_400_000;
  const plans: Record<string, number> = {};
  for (const r of rows) plans[r.plan] = (plans[r.plan] || 0) + 1;
  return {
    accounts: rows.length,
    newToday: rows.filter((r) => r.created && dayKey(new Date(r.created)) === dayKey(now)).length,
    new7: rows.filter((r) => r.created && r.created >= t - 7 * DAY).length,
    new30: rows.filter((r) => r.created && r.created >= t - 30 * DAY).length,
    plans,
    blocked: rows.filter((r) => r.blocked).length,
    paused: rows.filter((r) => r.phase === "paused").length,
    slow: rows.filter((r) => r.phase === "slow").length,
  };
}

/** Rough Mistral cost in złoty for a number of words (default 1.4 zł per 10,000 words, from the pricing plan). */
export function costPln(words: number, per10k = 1.4): number {
  return Math.round((words / 10_000) * per10k * 100) / 100;
}
