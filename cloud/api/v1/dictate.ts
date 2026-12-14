import { json } from "../../lib/common.js";
import { addUsage, authorize, overLimit } from "../../lib/auth.js";
import { rewriteText, speechToText } from "../../lib/stt.js";

const MAX_BYTES = 4_000_000;
const MAX_SYSTEM = 12_000;

// Dictation in one round trip: speech to text, then (if "system" is sent) the style rewrite.
// multipart: file, language?, system?  →  { text, rewrite }  (rewrite is null when skipped or failed;
// the app then keeps its own safe cleanup of "text").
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

  const stt = await speechToText(file, String(form.get("language") || ""));
  if ("status" in stt) return json({ error: `speech service error ${stt.status}` }, 502);
  const words = stt.text.split(/\s+/).filter(Boolean).length;
  const system = String(form.get("system") || "").slice(0, MAX_SYSTEM);

  // Usage is written while the rewrite runs, so it adds no waiting.
  const usage = addUsage(caller, words).catch(() => undefined);
  // One or two words need no AI pass.
  const rewrite = system && words > 2 ? await rewriteText(system, stt.text).catch(() => null) : null;
  await usage;
  return json({ text: stt.text, rewrite, model: stt.model });
}
