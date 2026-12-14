import { json } from "../../../lib/common.js";
import { addUsage, authorize, overLimit, resetsAt } from "../../../lib/auth.js";
import { speechToText, vocabList } from "../../../lib/stt.js";

const MAX_BYTES = 4_000_000; // ~2 minutes of 16 kHz mono WAV, under Vercel's request limit

// OpenAI-compatible speech-to-text: multipart "file" (+ optional "language", "prompt").
export async function POST(req: Request): Promise<Response> {
  const caller = await authorize(req);
  if (caller instanceof Response) return caller;
  if (await overLimit(caller)) return json({ error: "weekly limit reached", resets: resetsAt() }, 429);

  let form: FormData;
  try {
    form = await req.formData();
  } catch {
    return json({ error: "expected multipart form data" }, 400);
  }
  const file = form.get("file");
  if (!(file instanceof Blob)) return json({ error: "file missing" }, 400);
  if (file.size > MAX_BYTES) return json({ error: "audio too long" }, 413);

  const result = await speechToText(file, String(form.get("language") || ""), vocabList(String(form.get("vocab") || "")));
  if ("status" in result) return json({ error: `speech service error ${result.status}` }, 502);
  await addUsage(caller, result.text.split(/\s+/).filter(Boolean).length);
  return json(result);
}
