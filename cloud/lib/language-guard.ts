/**
 * Language guard for automatic language.
 *
 * With several spoken languages the apps send no language, so the speech model detects it. On short
 * pieces it often guesses wrong and writes the sounds down in a language the person doesn't speak:
 * Polish came back as Hindi in Devanagari, as Portuguese or as German. When that happens the dictation
 * is transcribed once more with the person's main language.
 */

type Script = "latin" | "cyrillic" | "arabic" | "other";

/** The writing system each app language uses. */
const SCRIPT_OF: Record<string, Script> = {
  pl: "latin", en: "latin", cs: "latin", sk: "latin", de: "latin", es: "latin",
  fr: "latin", it: "latin", pt: "latin", nl: "latin", uk: "cyrillic", ar: "arabic",
};

/**
 * Arabic is not a choosable language yet, but people already dictate Tunisian Arabic in automatic mode
 * (the model hears it fine). Until Arabic is in the language list, Arabic script is never treated as wrong.
 */
const ALWAYS_ALLOWED: Script[] = ["arabic"];

function scriptOf(ch: string): Script | null {
  if (!/\p{L}/u.test(ch)) return null;
  if (/\p{Script=Latin}/u.test(ch)) return "latin";
  if (/\p{Script=Cyrillic}/u.test(ch)) return "cyrillic";
  if (/\p{Script=Arabic}/u.test(ch)) return "arabic";
  return "other";
}

/** "pl,en, fr" → ["pl","en","fr"] (known codes only, in order, no repeats). */
export function parseLanguages(raw: string): string[] {
  return raw.split(",").map((s) => s.trim().toLowerCase()).filter((c, i, all) => c in SCRIPT_OF && all.indexOf(c) === i);
}

/**
 * Whether an automatic transcript is in a language the person doesn't speak.
 * `detected` is the speech model's own language guess (may be missing).
 */
export function offTarget(text: string, detected: string | null | undefined, languages: string[]): boolean {
  if (languages.length === 0) return false;
  // 1. The model says which language it heard: outside the person's languages means a wrong guess.
  const code = (detected ?? "").trim().toLowerCase();
  if (/^[a-z]{2}$/.test(code) && code in SCRIPT_OF && !languages.includes(code) && code !== "ar") return true;
  if (/^[a-z]{2}$/.test(code) && !(code in SCRIPT_OF)) return true; // e.g. "hi", "ja": never one of ours
  // 2. Letters in a writing system none of the person's languages uses (Devanagari for a Polish speaker).
  const allowed = new Set<Script>([...languages.map((l) => SCRIPT_OF[l]), ...ALWAYS_ALLOWED]);
  let letters = 0;
  let foreign = 0;
  for (const ch of text) {
    const s = scriptOf(ch);
    if (!s) continue;
    letters++;
    if (!allowed.has(s)) foreign++;
  }
  // A stray symbol or name is fine; a fifth of the letters is not.
  return letters > 0 && foreign / letters > 0.2;
}

/** The language to retry with: the person's main language, if it is one of theirs. */
export function retryLanguage(hint: string, languages: string[]): string | null {
  const h = hint.trim().toLowerCase();
  if (languages.includes(h) && h !== "ar") return h;
  return languages.find((l) => l !== "ar") ?? null;
}
