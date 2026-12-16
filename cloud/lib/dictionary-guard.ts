/**
 * The AI clean-up sometimes "corrects" a spoken word to a dictionary entry that has digits or symbols
 * in it: "Achref Nebzi" became "Achref05 Nebzi" because "Achref05" is in the dictionary. When an entry
 * like that shows up in the rewrite but was never said, it goes back to the word that was said.
 */

/** Dictionary words sent with the request, plus those listed in the clean-up instructions. */
export function dictionaryWords(vocab: string[], system: string): string[] {
  const m = system.match(/(?:spell it exactly like this|Spell these names and terms exactly like this)[^:]*:\s*([^\n]*?)\.?\s*$/m);
  const fromSystem = m ? m[1].split(",").map((w) => w.trim()).filter(Boolean) : [];
  return [...new Set([...vocab, ...fromSystem])];
}

const escape = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
const norm = (s: string) => s.toLowerCase().replace(/[^\p{L}\p{N}]/gu, "");

export function restoreUnspoken(said: string, rewrite: string, words: string[]): string {
  let out = rewrite;
  const saidNorm = norm(said);
  for (const w of words) {
    // Only entries with something besides letters (digits, symbols) after a spoken-looking start.
    const stem = w.match(/^\p{L}{2,}/u)?.[0];
    if (!stem || stem.length === w.length || /\s/.test(w)) continue;
    if (saidNorm.includes(norm(w))) continue; // it was said (e.g. "achref 05"): keep it
    const spoken = said.match(new RegExp(`(?<![\\p{L}\\p{N}])${escape(stem)}(?![\\p{N}])`, "iu"))?.[0];
    if (!spoken) continue;
    out = out.replace(new RegExp(`(?<![\\p{L}\\p{N}])${escape(w)}(?![\\p{L}\\p{N}])`, "giu"), spoken);
  }
  return out;
}

/**
 * Speech hints: an entry with digits or symbols ("Achref05", "S2S") makes the speech model write it
 * whenever it hears something close ("Achref" → "Achref05"). Such entries are sent as their leading
 * letters ("Achref"), or not at all when that is shorter than two letters.
 */
export function hintWords(vocab: string[]): string[] {
  const out: string[] = [];
  for (const w of vocab) {
    const hint = /^[\p{L}\s'’.-]+$/u.test(w) ? w : w.match(/^\p{L}{2,}/u)?.[0];
    if (hint && !out.some((o) => o.toLowerCase() === hint.toLowerCase())) out.push(hint);
  }
  return out;
}
