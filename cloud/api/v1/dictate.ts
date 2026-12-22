import { json, mistralKey, MISTRAL } from "../../lib/common.js";
import { addUsage, authorize, standing } from "../../lib/auth.js";
import { pausedBody } from "../../lib/plans.js";
import { rewriteText, speechToTextGuarded, vocabList } from "../../lib/stt.js";
import { parseLanguages, translated } from "../../lib/language-guard.js";
import { dictionaryWords, hintWords, restoreUnspoken } from "../../lib/dictionary-guard.js";
import { spokenSymbols } from "../../lib/spoken-symbols.js";
import { inflectOn, inflectionRules, keepSpokenEndings } from "../../lib/inflection.js";

const MAX_BYTES = 4_000_000;
const MAX_SYSTEM = 12_000;
/** Dictations this short skip the AI rewrite: the speech model's own punctuation is enough, and it saves a round trip. */
const REWRITE_MIN_WORDS = Number(process.env.GLOS_REWRITE_MIN_WORDS) || 7;

// Warm-up: the apps call this while you speak (or when the keyboard opens), so the function,
// the encrypted connection and the sign-in check are ready when the recording arrives.
export async function GET(req: Request): Promise<Response> {
  const caller = await authorize(req);
  if (caller instanceof Response) return caller;
  // Also open the encrypted connection to Mistral now, so the recording's request reuses it.
  await fetch(`${MISTRAL}/models`, { headers: { authorization: `Bearer ${mistralKey()}` }, signal: AbortSignal.timeout(1500) })
    .then((r) => r.body?.cancel())
    .catch(() => undefined);
  return new Response(null, { status: 204, headers: { "cache-control": "no-store" } });
}

// Dictation in one round trip: speech to text, then (if "system" is sent) the style rewrite.
// Live dictation: the app sends finished pieces while you speak (no "system"), then the last
// piece with "prefix" = the text of the earlier pieces, so only a short tail is left at the end.
// multipart: file (or text), language?, system?, vocab?, prefix?  →  { text, rewrite }  (rewrite is null when skipped or failed;
// the app then keeps its own safe cleanup of "text").
export async function POST(req: Request): Promise<Response> {
  const start = Date.now();
  const caller = await authorize(req);
  if (caller instanceof Response) return caller;
  const authMs = Date.now() - start;
  // The plan lookup (Redis) runs while the recording is still being read, so it adds no waiting.
  const planStart = Date.now();
  const planP = standing(caller).then((p) => ({ p, ms: Date.now() - planStart }));
  let form: FormData;
  try {
    form = await req.formData();
  } catch {
    return json({ error: "expected multipart form data" }, 400);
  }
  const { p: plan, ms: planMs } = await planP;
  if (plan.phase === "paused") return json(pausedBody(plan), 429);
  // Streaming dictation sends the finished "text" instead of audio: only the rewrite and the word count are left.
  const given = form.get("text");
  const file = form.get("file");
  let stt: { text: string; model: string; retried?: string } | { status: number };
  let sttMs = 0;
  if (typeof given === "string" && !(file instanceof Blob)) {
    stt = { text: given.slice(0, 20_000), model: "realtime" };
  } else {
    if (!(file instanceof Blob)) return json({ error: "file missing" }, 400);
    if (file.size > MAX_BYTES) return json({ error: "audio too long" }, 413);
    const t0 = Date.now();
    // "languages" (the person's spoken languages) and "hint" (their main one) let the server catch a wrong
    // automatic language guess and transcribe again; see lib/language-guard.ts.
    stt = await speechToTextGuarded(file, String(form.get("language") || ""), hintWords(vocabList(String(form.get("vocab") || ""))),
      parseLanguages(String(form.get("languages") || "")), String(form.get("hint") || ""));
    sttMs = Date.now() - t0;
  }
  const t0 = Date.now() - sttMs;
  if ("status" in stt) return json({ error: `speech service error ${stt.status}` }, 502);
  const words = stt.text.split(/\s+/).filter(Boolean).length;
  const prefix = String(form.get("prefix") || "").slice(0, 20_000).trim();
  // Spoken symbols ("hashtag summer" → "#summer") apply with or without the AI clean-up.
  const full = spokenSymbols([prefix, stt.text.trim()].filter(Boolean).join(" "));
  const fullWords = full.split(/\s+/).filter(Boolean).length;
  const vocab = vocabList(String(form.get("vocab") || ""));
  const appSystem = String(form.get("system") || "").slice(0, MAX_SYSTEM);
  const dictWords = dictionaryWords(vocab, appSystem);
  // Trial (GLOS_INFLECT=1): dictionary words keep the grammatical ending the speaker used.
  const system = inflectionRules(appSystem, dictWords);

  // Usage is written while the rewrite runs, so it adds no waiting.
  const usage = addUsage(caller, words, plan).catch(() => undefined);
  // Short dictations need no AI pass.
  const reply = system && fullWords >= REWRITE_MIN_WORDS ? await rewriteText(system, full).catch(() => null) : null;
  // The clean-up must never translate: if it did, the apps keep the plain transcript.
  const flipped = reply !== null && translated(full, reply);
  if (flipped) console.log("rewrite dropped: translated");
  const rewritten = flipped ? null : reply;
  // A dictionary entry like "Achref05" must not replace a plain spoken "Achref".
  const restored = rewritten ? restoreUnspoken(full, rewritten, dictWords) : null;
  const rewrite = restored ? spokenSymbols(inflectOn() ? keepSpokenEndings(full, restored, dictWords) : restored) : null;
  await usage;
  const rewriteMs = Date.now() - t0 - sttMs;
  // Timing only (never the audio or text), so latency shows up in the Vercel logs.
  const totalMs = Date.now() - start;
  console.log(`dictate timing total_ms=${totalMs} auth_ms=${authMs} plan_ms=${planMs} stt_ms=${sttMs} rewrite_ms=${system && fullWords >= REWRITE_MIN_WORDS ? rewriteMs : 0} words=${words} bytes=${file instanceof Blob ? file.size : 0} system_chars=${system.length} lang_retry=${"retried" in stt && stt.retried ? stt.retried : "-"}`);
  // "usage" lets the apps show the 80% warning and the slow mode note without another request.
  const res = json({ text: full, rewrite, model: stt.model, usage: { plan: plan.plan, phase: plan.phase, words: plan.words + words, limit: plan.limit, warn: plan.warn, resets: plan.resets } });
  res.headers.set("server-timing", `auth;dur=${authMs}, plan;dur=${planMs}, stt;dur=${sttMs}, rewrite;dur=${rewriteMs}, total;dur=${totalMs}`);
  return res;
}
