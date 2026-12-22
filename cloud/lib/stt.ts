import { mistralKey, MISTRAL } from "./common.js";
import { languageByWords, offTarget, retryLanguage } from "./language-guard.js";
import { deepgramArabic, deepgramForArabic, isPlainArabic } from "./deepgram.js";

/** Languages the apps may send as the speech hint (their main or forced language). */
const KNOWN_LANGUAGES = new Set(["pl", "en", "uk", "cs", "sk", "de", "es", "fr", "it", "pt", "nl", "ar"]);

/** Listens again when the first model's language guess was wrong. */
const SECOND_OPINION = "voxtral-small-transcribe-3-0";

/** Speech to text through Mistral. Newest model first (Voxtral 3 supports Polish); falls back if the account can't use it. */
/** Turns the app's "vocab" field (one term per line) into at most 100 short terms for context biasing. */
export function vocabList(raw: string): string[] {
  return raw.split("\n").map((t) => t.trim()).filter((t) => t.length > 0 && t.length <= 80).filter((t, i, all) => all.indexOf(t) === i).slice(0, 100);
}

/**
 * Speech to text with the language guard: in automatic mode (no language sent) a transcript in a language
 * the person doesn't speak is transcribed once more with their main language. `languages` and `hint` come
 * from the apps (their spoken languages and main language); older apps send neither and get no guard.
 */
export async function speechToTextGuarded(file: Blob, language: string, vocab: string[], languages: string[], hint: string):
  Promise<{ text: string; model: string; retried?: string } | { status: number }> {
  // Arabic chosen as the only language: straight to the Arabic model.
  if (language === "ar" && deepgramForArabic()) {
    const dg = await deepgramArabic(file, vocab);
    if (!("status" in dg)) return dg;
  }
  const first = await speechToText(file, language, vocab);
  if ("status" in first) return first;
  if (KNOWN_LANGUAGES.has(language) || languages.length === 0) return arabicPass(file, first, vocab);
  if (!offTarget(first.text, first.language, languages)) return arabicPass(file, first, vocab);
  const retry = retryLanguage(hint, languages, first);
  if (!retry) return first;
  // Only the decision is logged (never the audio or text).
  console.log(`language guard: retry lang=${retry} detected=${first.language ?? "none"}`);
  if (retry === "ar" && deepgramForArabic()) {
    const dg = await deepgramArabic(file, vocab);
    if (!("status" in dg)) return { ...dg, retried: retry };
  }
  // Forcing the usual language is a guess, and forcing Polish on English speech translates it. When the person
  // speaks several languages and the first try gives no clue, another model listens too, at the same time and
  // without the dictionary (its names can pull the guess toward one language).
  const others = languages.filter((l) => l !== "ar");
  const unsure = others.length > 1 && languageByWords(first.text, 2, 1) !== retry;
  const [second, opinion] = await Promise.all([
    speechToText(file, retry, vocab),
    unsure ? speechToText(file, "", [], "audio.wav", SECOND_OPINION).catch(() => null) : null,
  ]);
  if (opinion && !("status" in opinion)) {
    const heard = languageByWords(opinion.text) ?? (opinion.language ?? "").trim().toLowerCase();
    if (heard !== retry && others.includes(heard) && !offTarget(opinion.text, heard, languages)) {
      console.log(`language guard: second opinion lang=${heard}`);
      return { ...opinion, retried: heard };
    }
  }
  return "status" in second ? first : { ...second, retried: retry };
}

/**
 * Arabic goes to Deepgram's Arabic model (better with dialects), everything else stays on Mistral: when
 * Mistral's transcript is plain Arabic, Deepgram transcribes the same audio again. Mixed Arabic with French
 * or English keeps Mistral's text (Deepgram's Arabic model is Arabic-only). Any Deepgram failure keeps
 * Mistral's text too.
 */
export async function arabicPass<T extends { text: string; model: string; language?: string | null }>(
  file: Blob | { url: string }, first: T, vocab: string[]): Promise<T | { text: string; model: string; language: string }> {
  if (!deepgramForArabic() || !isPlainArabic(first.text)) return first;
  const dg = await deepgramArabic(file, vocab);
  if ("status" in dg || !dg.text.trim()) return first;
  console.log("arabic: deepgram");
  return dg;
}

/** `file` is the audio itself, or `{ url }` for a public link that Mistral downloads (no size limit on our side). */
export async function speechToText(file: Blob | { url: string }, language: string, vocab: string[] = [], fileName = "audio.wav", only?: string): Promise<{ text: string; model: string; language?: string | null } | { status: number }> {
  const models = only ? [only] : [process.env.MISTRAL_STT_MODEL || "voxtral-mini-transcribe-3-0", "voxtral-mini-transcribe-3-0", "voxtral-small-transcribe-3-0", "voxtral-mini-latest"]
    .filter((m, i, all) => all.indexOf(m) === i);
  let lastStatus = 0;
  for (const model of models) {
    const out = new FormData();
    out.append("model", model);
    if (file instanceof Blob) out.append("file", file, fileName);
    else out.append("file_url", file.url);
    if (KNOWN_LANGUAGES.has(language)) out.append("language", language);
    // The person's dictionary steers recognition toward their names and terms.
    for (const term of vocab) out.append("context_bias", term);
    let r = await fetch(`${MISTRAL}/audio/transcriptions`, {
      method: "POST",
      headers: { authorization: `Bearer ${mistralKey()}` },
      body: out,
    });
    if (r.status === 400 && vocab.length) {
      // Too much context for this recording: try once more without the vocabulary.
      console.error(`transcription retry without context_bias: model=${model}`);
      out.delete("context_bias");
      r = await fetch(`${MISTRAL}/audio/transcriptions`, {
        method: "POST",
        headers: { authorization: `Bearer ${mistralKey()}` },
        body: out,
      });
    }
    if (r.ok) {
      const data = (await r.json()) as { text?: string; language?: string | null };
      return { text: data.text ?? "", model, language: data.language ?? null };
    }
    lastStatus = r.status;
    // Log only Mistral's error message (never the audio or text) so problems show in Vercel logs.
    const detail = (await r.text()).slice(0, 300);
    console.error(`transcription failed: model=${model} status=${r.status} ${detail}`);
    // Only a model problem is worth retrying with another model.
    if (![400, 403, 404, 422].includes(r.status)) break;
  }
  return { status: lastStatus };
}

/**
 * The dictation cleanup: one chat completion. A small, fast model is enough for removing fillers and fixing
 * punctuation, and it decides how long people wait for longer messages. Falls back to the larger model if
 * the fast one fails. Returns null on failure (the app then keeps the plain transcript).
 */
export async function rewriteText(system: string, user: string, temperature = 0.1,
  opts: { maxTokens?: number; timeoutMs?: number } = {}): Promise<string | null> {
  // Ministral 3 14B was tried: slower in practice and it rewrote Polish badly (repeated words, *markdown*),
  // so the cleanup stays on Mistral Small unless MISTRAL_REWRITE_MODEL says otherwise.
  const fast = process.env.MISTRAL_REWRITE_MODEL || process.env.MISTRAL_CHAT_MODEL || "mistral-small-latest";
  const full = process.env.MISTRAL_CHAT_MODEL || "mistral-small-latest";
  for (const model of fast === full ? [fast] : [fast, full]) {
    const r = await fetch(`${MISTRAL}/chat/completions`, {
      method: "POST",
      headers: { authorization: `Bearer ${mistralKey()}`, "content-type": "application/json" },
      body: JSON.stringify({
        model,
        messages: [{ role: "system", content: system }, { role: "user", content: user }],
        temperature,
        max_tokens: opts.maxTokens ?? 1500,
      }),
      signal: AbortSignal.timeout(opts.timeoutMs ?? 8000),
    }).catch(() => null);
    if (!r || !r.ok) {
      console.error(`rewrite failed: model=${model} status=${r?.status ?? "network"}`);
      continue;
    }
    const data = (await r.json()) as { choices?: { message?: { content?: string } }[] };
    // Dictated text is plain text: drop markdown emphasis a model may add (*word*, **word**).
    const text = data.choices?.[0]?.message?.content?.replace(/(\*{1,2})([^*\n]+?)\1/g, "$2");
    if (text) return text;
  }
  return null;
}
