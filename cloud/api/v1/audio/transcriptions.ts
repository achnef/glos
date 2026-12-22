import { json } from "../../../lib/common.js";
import { addUsage, authorize, standing, type Caller, type Standing } from "../../../lib/auth.js";
import { pausedBody, wordsLeft } from "../../../lib/plans.js";
import { probeLink } from "../../../lib/link-probe.js";
import { arabicPass, rewriteText, speechToText, speechToTextGuarded, vocabList } from "../../../lib/stt.js";
import { parseLanguages } from "../../../lib/language-guard.js";
import { hintWords } from "../../../lib/dictionary-guard.js";
import { audioFileName, chunkText, CLEANUP_PROMPT, estimateSeconds, estimateWords, firstWords, formatOfType, linkTarget, MAX_REWRITE_WORDS, translatePrompt, wordCount } from "../../../lib/shared-audio.js";

const MAX_BYTES = 4_000_000; // ~2 minutes of 16 kHz mono WAV, under Vercel's request limit
const MAX_TEXT = 40_000;
// Long messages are cleaned or translated in pieces, in parallel, so they finish within the time limit.
const PIECE = { maxTokens: 2500, timeoutMs: 40_000 };

// OpenAI-compatible speech-to-text: multipart "file" (+ optional "language", "prompt").
// With source=shared it handles a voice message or recording shared to Glosay (see sharedAudio below).
// It lives in this function because the Vercel plan allows at most 12 functions.
export async function POST(req: Request): Promise<Response> {
  const caller = await authorize(req);
  if (caller instanceof Response) return caller;
  const plan = await standing(caller);
  if (plan.phase === "paused") return json(pausedBody(plan), 429);

  let form: FormData;
  try {
    form = await req.formData();
  } catch {
    return json({ error: "expected multipart form data" }, 400);
  }
  if (form.get("source") === "shared") return sharedAudio(form, caller, plan);

  const file = form.get("file");
  if (!(file instanceof Blob)) return json({ error: "file missing" }, 400);
  if (file.size > MAX_BYTES) return json({ error: "audio too long" }, 413);

  const result = await speechToTextGuarded(file, String(form.get("language") || ""), hintWords(vocabList(String(form.get("vocab") || ""))),
    parseLanguages(String(form.get("languages") || "")), String(form.get("hint") || ""));
  if ("status" in result) return json({ error: `speech service error ${result.status}` }, 502);
  await addUsage(caller, result.text.split(/\s+/).filter(Boolean).length, plan);
  return json(result);
}

/**
 * A shared voice message or recording.
 *   file (+ vocab?)        → { text, clean, language, words, usage }   clean = readable version, or null
 *   url (+ vocab?)         → the same, for a public link to an audio or video file (Mistral downloads it,
 *                            so there is no 4 MB limit). YouTube, TikTok and the like → 422.
 *   text + translate=<lang> → { translation, words, usage }
 * Word limit: the length is estimated first (from the app's `seconds`, the file size, or a link's headers) and a
 * recording that wouldn't fit in the words left is refused with 429 { error: "not enough words left", estimate,
 * left }. If the estimate was too low, the text stops at the limit ({ truncated: true }) and only those words count.
 * The speaker is usually someone else, so the language is always detected (no language guard: a message in
 * a language the person doesn't speak must stay in that language). Words count toward the plan like dictation.
 */
async function sharedAudio(form: FormData, caller: Caller, plan: Standing): Promise<Response> {
  const left = wordsLeft(plan);
  const tooMuch = (estimate: number) =>
    json({ error: "not enough words left", estimate, left, period: plan.period, resets: plan.resets, plan: plan.plan }, 429);
  const usageOf = (words: number) => ({ plan: plan.plan, phase: plan.phase, words: plan.words + words, limit: plan.limit, warn: plan.warn, resets: plan.resets });

  const given = form.get("text");
  if (typeof given === "string") {
    const system = translatePrompt(String(form.get("translate") || ""));
    if (!system) return json({ error: "unknown language" }, 400);
    const text = given.slice(0, MAX_TEXT).trim();
    if (!text) return json({ error: "text missing" }, 400);
    if (wordCount(text) > MAX_REWRITE_WORDS) return json({ error: "too long to translate" }, 413);
    if (wordCount(text) > left) return tooMuch(wordCount(text));
    const pieces = await Promise.all(chunkText(text).map((p) => rewriteText(system, p, 0.2, PIECE).catch(() => null)));
    // A translation with a missing piece would read as complete; better to say it failed.
    if (pieces.some((p) => !p)) return json({ error: "translation failed" }, 502);
    const words = wordCount(text);
    await addUsage(caller, words, plan).catch(() => undefined);
    console.log(`shared translate words=${words} pieces=${pieces.length}`);
    return json({ translation: pieces.join("\n\n"), words, usage: usageOf(words) });
  }

  const link = form.get("url");
  let source: Blob | { url: string };
  let name = "link";
  let bytes = 0;
  if (typeof link === "string") {
    const target = linkTarget(link);
    if ("error" in target) return json({ error: target.error === "platform" ? "unsupported site" : "invalid link" }, target.error === "platform" ? 422 : 400);
    source = target;
    if (Number.isFinite(left)) {
      // Headers only; when the server doesn't tell, the limit is applied to the text afterwards.
      const head = await probeLink(target.url);
      const format = head ? formatOfType(head.type) ?? audioFileName(new URL(target.url).pathname, "")?.slice(6) ?? null : null;
      if (head && format) {
        const estimate = estimateWords(estimateSeconds(head.bytes, format));
        console.log(`shared link estimate format=${format} bytes=${head.bytes} words=${estimate} left=${left}`);
        if (estimate > left) return tooMuch(estimate);
      }
    }
  } else {
    const file = form.get("file");
    if (!(file instanceof Blob)) return json({ error: "file missing" }, 400);
    if (file.size > MAX_BYTES) return json({ error: "audio too long" }, 413);
    const fileName = audioFileName(file instanceof File ? file.name : String(form.get("name") || ""), file.type || String(form.get("type") || ""));
    if (!fileName) return json({ error: "unsupported audio format" }, 415);
    source = file;
    name = fileName;
    bytes = file.size;
    // The app sends the length when the phone can read it; otherwise it's estimated from the size.
    const sent = Number(form.get("seconds"));
    const seconds = sent > 0 && sent < 86_400 ? sent : estimateSeconds(file.size, fileName.slice(6));
    const estimate = estimateWords(seconds);
    if (estimate > left) return tooMuch(estimate);
  }

  const t0 = Date.now();
  // A link that isn't a recording, or that Mistral couldn't download, also comes back as 400/422 → 415.
  const vocab = hintWords(vocabList(String(form.get("vocab") || "")));
  const first = await speechToText(source, "", vocab, name);
  // Arabic voice messages go to the Arabic model (see arabicPass).
  const stt = "status" in first ? first : await arabicPass(source, first, vocab);
  if ("status" in stt) return json({ error: `speech service error ${stt.status}` }, stt.status === 400 || stt.status === 422 ? 415 : 502);
  let text = stt.text.trim();
  // The estimate was too low: stop at the limit, and count only what is returned.
  const truncated = wordCount(text) > left;
  if (truncated) text = firstWords(text, left).trim();
  const words = wordCount(text);
  const usage = addUsage(caller, words, plan).catch(() => undefined);
  const sttMs = Date.now() - t0;
  // Very short messages ("ok, on my way") read fine as they are; very long ones (lectures, meetings) are
  // already punctuated by the speech model and would not finish cleaning within the time limit.
  const pieces = words >= 8 && words <= MAX_REWRITE_WORDS ? await Promise.all(chunkText(text).map((p) => rewriteText(CLEANUP_PROMPT, p, 0.1, PIECE).catch(() => null))) : [];
  // A piece whose clean-up failed keeps its plain transcript.
  const clean = pieces.length ? chunkText(text).map((p, i) => pieces[i] || p).join("\n\n") : null;
  await usage;
  // Timing and size only (never the audio or text).
  console.log(`shared audio format=${name} bytes=${bytes} words=${words} truncated=${truncated} stt_ms=${sttMs} total_ms=${Date.now() - t0} pieces=${pieces.length}`);
  return json({ text, clean, language: stt.language ?? null, words, truncated, usage: usageOf(words) });
}
