// Pure rules for the profile, synced preferences and messages to the admin (no network, no imports), so they can be tested.

export type Profile = { firstName: string; lastName: string; birthday: string };

/** The privacy policy says Glosay is not for people under 16. */
export const MIN_AGE = 16;

/** Full years between a YYYY-MM-DD birthday and today, or null when it isn't a real past date. */
export function ageOn(birthday: string, now = new Date()): number | null {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(birthday);
  if (!m) return null;
  const [y, mo, d] = [Number(m[1]), Number(m[2]), Number(m[3])];
  const date = new Date(Date.UTC(y, mo - 1, d));
  if (y < 1900 || date.getUTCMonth() !== mo - 1 || date.getUTCDate() !== d || date > now) return null;
  const before = now.getUTCMonth() + 1 < mo || (now.getUTCMonth() + 1 === mo && now.getUTCDate() < d);
  return now.getUTCFullYear() - y - (before ? 1 : 0);
}

const line = (v: unknown) => String(v ?? "").replace(/[\u0000-\u001f\u007f]+/g, " ").replace(/\s+/g, " ").trim();

/** Checks a profile. Every field is optional (empty clears it). Returns an error code for bad input. */
export function checkProfile(p: unknown, now = new Date()): Profile | "bad profile" | "bad name" | "bad birthday" | "too young" {
  if (!p || typeof p !== "object" || Array.isArray(p)) return "bad profile";
  const o = p as Record<string, unknown>;
  const out = { firstName: line(o.firstName), lastName: line(o.lastName), birthday: line(o.birthday) };
  if (out.firstName.length > 80 || out.lastName.length > 80) return "bad name";
  if (out.birthday) {
    const age = ageOn(out.birthday, now);
    if (age === null) return "bad birthday";
    if (age < MIN_AGE) return "too young";
  }
  return out;
}

const isObject = (v: unknown): v is Record<string, unknown> => !!v && typeof v === "object" && !Array.isArray(v);

/** New settings over the saved ones, so an app that doesn't know a setting can't erase it. */
export function mergeSettings(old: unknown, next: Record<string, unknown>): Record<string, unknown> {
  const o = isObject(old) ? old : {};
  const out = { ...o, ...next };
  if (isObject(o.tones) && isObject(next.tones)) out.tones = { ...o.tones, ...next.tones };
  return out;
}

export const MESSAGE_MAX = 2000;
export const MESSAGES_PER_DAY = 5;

/** The trimmed message, or null when it is empty or too long. */
export function checkMessage(v: unknown): string | null {
  if (typeof v !== "string") return null;
  const s = v.replace(/\r\n/g, "\n").trim();
  return s && s.length <= MESSAGE_MAX ? s : null;
}

export const REASON_MAX = 300;
export const NOTE_MAX = 2000;

/** until: end of a suspension (ISO), null when there is none. reason: shown to the person, may be empty. */
export type Block = { until: string | null; reason: string };

/** Reads the stored block: JSON, or the older "1" (no end) and plain ISO date. Null when not blocked. */
export function parseBlock(v: string | null | undefined): Block | null {
  if (!v) return null;
  if (/^\d{4}-/.test(v)) return { until: v, reason: "" };
  try {
    const j = JSON.parse(v) as unknown;
    if (isObject(j)) return { until: typeof j.until === "string" ? j.until : null, reason: typeof j.reason === "string" ? j.reason : "" };
  } catch { /* an unknown value still blocks */ }
  return { until: null, reason: "" };
}
