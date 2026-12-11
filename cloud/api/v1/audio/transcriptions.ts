import { checkAuth, json, mistralKey, MISTRAL } from "../../../lib/common.js";

const MAX_BYTES = 4_000_000; // ~2 minutes of 16 kHz mono WAV, under Vercel's request limit

// OpenAI-compatible speech-to-text: multipart "file" (+ optional "language", "prompt").
export async function POST(req: Request): Promise<Response> {
  const denied = checkAuth(req);
  if (denied) return denied;

  let form: FormData;
  try {
    form = await req.formData();
  } catch {
    return json({ error: "expected multipart form data" }, 400);
  }
  const file = form.get("file");
  if (!(file instanceof Blob)) return json({ error: "file missing" }, 400);
  if (file.size > MAX_BYTES) return json({ error: "audio too long" }, 413);

  const out = new FormData();
  out.append("model", process.env.MISTRAL_STT_MODEL || "voxtral-mini-transcribe-3-0");
  out.append("file", file, "audio.wav");
  const language = String(form.get("language") || "");
  if (language === "pl" || language === "en") out.append("language", language);

  const r = await fetch(`${MISTRAL}/audio/transcriptions`, {
    method: "POST",
    headers: { authorization: `Bearer ${mistralKey()}` },
    body: out,
  });
  if (!r.ok) return json({ error: `speech service error ${r.status}` }, 502);
  const data = (await r.json()) as { text?: string };
  return json({ text: data.text ?? "" });
}
