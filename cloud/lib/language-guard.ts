/**
 * Language guard for automatic language.
 *
 * With several spoken languages the apps send no language, so the speech model detects it. On short
 * pieces it often guesses wrong and writes the sounds down in a language the person doesn't speak:
 * Polish came back as Hindi in Devanagari, as Portuguese or as German; Arabic came back as Persian,
 * Urdu or Maltese. When that happens the dictation is transcribed once more in the right language.
 *
 * Three checks, any of which marks a transcript as wrong:
 *   1. the model's own language guess is not one of the person's languages;
 *   2. letters in a writing system none of their languages uses;
 *   3. (when the model gives no guess) the common words clearly belong to another language.
 */

type Script = "latin" | "cyrillic" | "arabic" | "other";

/** The writing system each app language uses. */
const SCRIPT_OF: Record<string, Script> = {
  pl: "latin", en: "latin", cs: "latin", sk: "latin", de: "latin", es: "latin",
  fr: "latin", it: "latin", pt: "latin", nl: "latin", uk: "cyrillic", ar: "arabic",
};

/**
 * What the model writes when it mishears Arabic (any dialect): languages in Arabic script, Hebrew, and
 * Maltese (a Latin-script language close to North African Arabic).
 */
const ARABIC_LOOKALIKES = new Set(["ar", "fa", "ur", "ps", "ku", "ckb", "sd", "ug", "he", "mt"]);

/**
 * Arabic script is never treated as wrong, even for people who haven't added Arabic to their languages
 * (it was not choosable before, and people already dictated Tunisian Arabic in automatic mode).
 */
const ALWAYS_ALLOWED: Script[] = ["arabic"];

/** Very common words that give a language away (same lists as the apps' Languages files), plus Maltese. */
const STOPWORDS: Record<string, Set<string>> = {
  pl: new Set("i w z na nie się to że jest do jak ale co tak już jestem mam czy jeszcze bardzo dzięki dziękuję być był była ten ta tego mnie ci go od po za o dla który może wszystko też teraz".split(" ")),
  en: new Set("the and is are to of a in that it you i for on with this be have was will not but what can we do my your at so just thanks please hi hello how".split(" ")),
  fr: new Set("le la les et est un une des je tu il nous vous pas que qui pour dans avec sur merci oui bonjour c'est".split(" ")),
  nl: new Set("de het een en is ik je niet van dat op met voor zijn maar wat ook dank hoe ja nee we".split(" ")),
  es: new Set("el la los las y es un una que de en no por para con pero gracias hola sí yo tú muy está".split(" ")),
  it: new Set("il lo la gli le e è un una che di non per con ma grazie ciao sono sì io tu molto anche".split(" ")),
  uk: new Set("і в у на не що це з та як але так я ти ми ви він вона вони мене до по за від для вже ще дуже дякую привіт бути є був було тут там коли чи".split(" ")),
  cs: new Set("a je se na to že v ve s z ale jak co jsem jsi není by byl být mám ten také taky už ještě děkuji díky ahoj prosím tak jo ano protože který".split(" ")),
  sk: new Set("a je sa na to že v vo s z ale ako čo som si nie by bol byť mám ten tá tiež už ešte ďakujem vďaka ahoj prosím tak áno pretože ktorý".split(" ")),
  de: new Set("der die das und ist ich du nicht ein eine zu mit auf für aber was wir sie es ja nein danke bitte hallo auch noch sehr wie den dem im".split(" ")),
  pt: new Set("o a os as e é um uma que de do da em não para com mas obrigado obrigada olá eu você muito está isso também sim".split(" ")),
  mt: new Set("il u li ta jien inti huwa hija aħna intom huma mhux ħafna grazzi kif għal fil tal".split(" ")),
};

function scriptOf(ch: string): Script | null {
  if (!/\p{L}/u.test(ch)) return null;
  if (/\p{Script=Latin}/u.test(ch)) return "latin";
  if (/\p{Script=Cyrillic}/u.test(ch)) return "cyrillic";
  if (/\p{Script=Arabic}/u.test(ch)) return "arabic";
  return "other";
}

/** Share of letters in each writing system. */
function scripts(text: string): Record<Script, number> {
  const n: Record<Script, number> = { latin: 0, cyrillic: 0, arabic: 0, other: 0 };
  let letters = 0;
  for (const ch of text) {
    const s = scriptOf(ch);
    if (!s) continue;
    letters++;
    n[s]++;
  }
  if (letters) for (const k of Object.keys(n) as Script[]) n[k] /= letters;
  return n;
}

/** "pl,en, fr" → ["pl","en","fr"] (known codes only, in order, no repeats). */
export function parseLanguages(raw: string): string[] {
  return raw.split(",").map((s) => s.trim().toLowerCase()).filter((c, i, all) => c in SCRIPT_OF && all.indexOf(c) === i);
}

/**
 * The language whose common words clearly dominate the text, when it is NOT one of the person's
 * languages; null otherwise. Needs at least 3 such words and twice the best of the person's languages.
 */
export function foreignByWords(text: string, languages: string[]): string | null {
  const words = text.toLowerCase().split(/[^\p{L}']+/u).filter(Boolean);
  if (words.length < 4) return null;
  const score = (lang: string) => words.reduce((n, w) => n + (STOPWORDS[lang]?.has(w) ? 1 : 0), 0);
  const ours = Math.max(0, ...languages.map(score));
  let best: [string, number] | null = null;
  for (const lang of Object.keys(STOPWORDS)) {
    if (languages.includes(lang)) continue;
    const s = score(lang);
    if (!best || s > best[1]) best = [lang, s];
  }
  return best && best[1] >= 3 && best[1] >= 2 * ours + 1 ? best[0] : null;
}

const wordsOf = (text: string) => text.toLowerCase().split(/[^\p{L}']+/u).filter(Boolean);
const hits = (words: string[], lang: string) => words.reduce((n, w) => n + (STOPWORDS[lang]?.has(w) ? 1 : 0), 0);

/**
 * The language whose common words lead every other language's by `margin`, with at least `min` of them.
 * Null when unclear: too short, or mixed.
 */
export function languageByWords(text: string, min = 3, margin = 2): string | null {
  const words = wordsOf(text);
  const ranked = Object.keys(STOPWORDS).map((lang) => [lang, hits(words, lang)] as const).sort((a, b) => b[1] - a[1]);
  const [best, second] = ranked;
  return best[1] >= min && best[1] - second[1] >= margin ? best[0] : null;
}

/**
 * Whether the AI clean-up translated the dictation instead of cleaning it (English spoken, Polish returned).
 * Only when the original is clearly in one language, so mixed speech is never flagged.
 */
export function translated(before: string, after: string): boolean {
  const from = languageByWords(before);
  if (!from) return false;
  const to = languageByWords(after);
  if (to && to !== from) return true;
  // A short translation can have few common words, but it shares almost no words with the original.
  const a = wordsOf(before), b = wordsOf(after);
  if (b.length < 3) return false;
  const known = new Set(a);
  const kept = b.filter((w) => known.has(w)).length / b.length;
  return kept < 0.3 && hits(b, from) <= hits(a, from) / 3;
}

/**
 * Whether an automatic transcript is in a language the person doesn't speak.
 * `detected` is the speech model's own language guess (may be missing).
 */
export function offTarget(text: string, detected: string | null | undefined, languages: string[]): boolean {
  if (languages.length === 0) return false;
  const code = (detected ?? "").trim().toLowerCase();
  const share = scripts(text);
  // Arabic heard as Arabic is fine for everyone (see ALWAYS_ALLOWED).
  if (code === "ar" && share.latin < 0.5) return false;
  // The label can be wrong while the text is right ("nl" on a plain English sentence): keep such a text.
  // Transcribing it again in the main language would translate it.
  const clear = share.latin > 0.8 ? languageByWords(text) : null;
  if (clear && languages.includes(clear)) return false;
  // 1. The model says which language it heard: outside the person's languages means a wrong guess.
  if (/^[a-z]{2,3}$/.test(code) && code !== "ar" && !languages.includes(code)) return true;
  // 2. Letters in a writing system none of the person's languages uses (Devanagari for a Polish speaker).
  const allowed = new Set<Script>([...languages.map((l) => SCRIPT_OF[l]), ...ALWAYS_ALLOWED]);
  const foreign = (Object.keys(share) as Script[]).filter((s) => !allowed.has(s)).reduce((n, s) => n + share[s], 0);
  // A stray symbol or name is fine; a fifth of the letters is not.
  if (foreign > 0.2) return true;
  // 3. No guess from the model: the words themselves (Polish written down as Portuguese, Arabic as Maltese).
  if (!code && share.latin > 0.8 && foreignByWords(text, languages)) return true;
  return false;
}

/**
 * The language to retry with. Arabic when the person speaks it and the first try looks like misheard
 * Arabic (Arabic script, or a guess like Persian, Urdu, Hebrew or Maltese); otherwise their main language.
 */
export function retryLanguage(hint: string, languages: string[], first?: { text: string; language?: string | null }): string | null {
  if (first && languages.includes("ar")) {
    const code = (first.language ?? "").trim().toLowerCase();
    const looksArabic = ARABIC_LOOKALIKES.has(code) || scripts(first.text).arabic > 0.3 ||
      (!code && foreignByWords(first.text, languages.filter((l) => l !== "ar")) === "mt");
    if (looksArabic) return "ar";
  }
  // Not Arabic: a Latin or Cyrillic language was misheard, so Arabic is never the retry (forcing Arabic on
  // French speech writes it out in Arabic letters).
  const h = hint.trim().toLowerCase();
  const others = languages.filter((l) => l !== "ar");
  // Words of one of their languages in the first try beat the usual language.
  const heard = first ? languageByWords(first.text, 2, 1) : null;
  if (heard && others.includes(heard)) return heard;
  if (others.includes(h)) return h;
  return others[0] ?? (first ? null : languages[0] ?? null);
}
