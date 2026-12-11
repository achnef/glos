import { json, mistralKey, MISTRAL } from "../../../lib/common.js";
import { addUsage, authorize, overLimit } from "../../../lib/auth.js";

const MAX_BYTES = 4_000_000; // ~2 minutes of 16 kHz mono WAV, under Vercel's request limit

// OpenAI-compatible speech-to-text: multipart "file" (+ optional "language", "prompt").
export async function POST(req: Request): Promise<Response> {
  const caller = await authorize(req);
  if (caller instanceof Response) return caller;
  if (await overLimit(caller)) return json({ error: "weekly limit reached" }, 429);

  let form: FormData;
  try {
    form = await req.formData();
  } catch {
    return json({ error: "expected multipart form data" }, 400);
  }
  const file = form.get("file");
  if (!(file instanceof Blob)) return json({ error: "file missing" }, 400);
  if (file.size > MAX_BYTES) return json({ error: "audio too long" }, 413);

  const language = String(form.get("language") || "");
  // Newest model first (Voxtral 3 supports Polish); fall back if the account can't use it.
  const models = [process.env.MISTRAL_STT_MODEL || "voxtral-mini-transcribe-3-0", "voxtral-mini-transcribe-3-0", "voxtral-small-transcribe-3-0", "voxtral-mini-latest"]
    .filter((m, i, all) => all.indexOf(m) === i);

  let lastStatus = 0;
  for (const model of models) {
    const out = new FormData();
    out.append("model", model);
    out.append("file", file, "audio.wav");
    if (language === "pl" || language === "en") out.append("language", language);
    const r = await fetch(`${MISTRAL}/audio/transcriptions`, {
      method: "POST",
      headers: { authorization: `Bearer ${mistralKey()}` },
      body: out,
    });
    if (r.ok) {
      const data = (await r.json()) as { text?: string };
      const text = data.text ?? "";
      await addUsage(caller, text.split(/\s+/).filter(Boolean).length);
      return json({ text, model });
    }
    lastStatus = r.status;
    // Log only Mistral's error message (never the audio or text) so problems show in Vercel logs.
    const detail = (await r.text()).slice(0, 300);
    console.error(`transcription failed: model=${model} status=${r.status} ${detail}`);
    // Only a model problem is worth retrying with another model.
    if (![400, 403, 404, 422].includes(r.status)) break;
  }
  return json({ error: `speech service error ${lastStatus}` }, 502);
}
