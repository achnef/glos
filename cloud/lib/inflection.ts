/**
 * Inflection-aware dictionary (trial, off by default; turn on with GLOS_INFLECT=1).
 *
 * In Polish and other inflected languages a dictionary word changes its ending: "Kowalczyk" →
 * "z Kowalczykiem", "Agnieszka" → "do Agnieszki". The speaker usually already says the right form,
 * but the clean-up model was told to "spell it exactly like this" and sometimes puts the word back
 * into its base form ("z Kowalczyk"). Two parts fix that:
 *  1. inflectionRules(): a clearer instruction added to the clean-up prompt.
 *  2. keepSpokenEndings(): a safety net that puts back an ending the speaker said if the clean-up dropped it.
 * Neither sends or stores anything new. No imports, so the tests can load this file directly.
 */

export function inflectOn(env: Record<string, string | undefined> = process.env): boolean {
  return env.GLOS_INFLECT === "1";
}

const RULES = `
Dictionary words in languages with grammatical endings (Polish, Ukrainian, Czech, Slovak, German and others): the speaker usually already says the right form. Keep the case, number and ending the speaker used, and only correct the spelling of the word's stem to match the dictionary (said "z kowalczykiem" → "z Kowalczykiem"; said "do agnieszki" with the entry "Agnieszka" → "do Agnieszki"). Never turn a dictionary word back into its base form when the sentence needs another form. If the speaker said the base form where grammar needs another one, use the form the sentence needs. Do not add endings to entries with digits or symbols, to acronyms in capitals, or to names the speaker left unchanged. English words used inside a Polish sentence keep the Polish ending the speaker gave them (na Slacku, z Microsoftem, zdeployowałem); do not translate them.`;

/** The clean-up instructions with the inflection rules added, only when the instructions list dictionary words. */
export function inflectionRules(system: string, words: string[], env: Record<string, string | undefined> = process.env): string {
  if (!inflectOn(env) || !system || words.length === 0 || system.includes("Dictionary words in languages with grammatical endings")) return system;
  return system + RULES;
}

const VOWEL_END = /[aeiouyąęó]$/iu;
const lettersOnly = (w: string) => /^\p{L}{3,}$/u.test(w);
const escape = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");

/** "Agnieszka" → "agniesz", "Kowalczyk" → "kowalczyk": the part that stays the same in most forms. */
function stemOf(w: string): string {
  const lower = w.toLowerCase();
  return VOWEL_END.test(lower) && lower.length > 4 ? lower.slice(0, -1).replace(/k$/u, "") : lower;
}

/**
 * Safety net: if the speaker said an inflected form of a dictionary word ("kowalczykiem") but the
 * clean-up wrote the bare entry ("Kowalczyk"), put the spoken ending back, spelled like the entry.
 * Conservative on purpose: one plain-letter, one-word entry; exactly one spoken inflected form;
 * the base form never said; the bare entry appears in the clean-up exactly once.
 */
export function keepSpokenEndings(said: string, rewrite: string, words: string[]): string {
  let out = rewrite;
  for (const w of words) {
    if (!lettersOnly(w) || w === w.toUpperCase()) continue;
    const base = w.toLowerCase();
    const stem = stemOf(w);
    const tokens = said.match(/\p{L}+/gu) ?? [];
    if (tokens.some((t) => t.toLowerCase() === base)) continue; // the base form was said: nothing to restore
    const forms = [...new Set(tokens.map((t) => t.toLowerCase()).filter((t) => t.startsWith(stem) && t !== base && t.length > stem.length && t.length <= base.length + 4))];
    if (forms.length !== 1) continue;
    const bare = new RegExp(`(?<![\\p{L}\\p{N}])${escape(w)}(?![\\p{L}\\p{N}])`, "gu");
    const hits = out.match(bare);
    if (!hits || hits.length !== 1) continue;
    // Already written in some inflected form elsewhere: leave it.
    if (new RegExp(`(?<![\\p{L}])${escape(forms[0])}(?![\\p{L}])`, "iu").test(out)) continue;
    const spoken = forms[0];
    // Keep the dictionary's spelling for the shared part, then the spoken ending.
    const shared = w.slice(0, stem.length);
    out = out.replace(bare, shared + spoken.slice(stem.length));
  }
  return out;
}
