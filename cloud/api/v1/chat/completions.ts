import { json, mistralKey, MISTRAL } from "../../../lib/common.js";
import { authorize, overAiLimit } from "../../../lib/auth.js";
import { dictionaryWords, restoreUnspoken } from "../../../lib/dictionary-guard.js";
import { inflectOn, inflectionRules, keepSpokenEndings } from "../../../lib/inflection.js";

type Msg = { role: string; content: string };
const MAX_CHARS = 24_000;

// OpenAI-compatible chat endpoint used for the rewrite step and command mode.
// The model is chosen by the server, so the app can't run up costs with a bigger one.
export async function POST(req: Request): Promise<Response> {
  const caller = await authorize(req);
  if (caller instanceof Response) return caller;
  if (await overAiLimit(caller)) return json({ error: "daily AI limit reached" }, 429);

  let body: { messages?: unknown; temperature?: unknown };
  try {
    body = await req.json();
  } catch {
    return json({ error: "expected JSON" }, 400);
  }
  const messages = Array.isArray(body.messages) ? (body.messages as Msg[]) : [];
  const valid =
    messages.length > 0 &&
    messages.length <= 8 &&
    messages.every((m) => ["system", "user", "assistant"].includes(m?.role) && typeof m?.content === "string");
  if (!valid) return json({ error: "invalid messages" }, 400);
  if (messages.reduce((n, m) => n + m.content.length, 0) > MAX_CHARS) return json({ error: "text too long" }, 413);

  // Trial (GLOS_INFLECT=1): when this is a dictation clean-up with dictionary words (the desktop app's
  // rewrite step), dictionary words keep the grammatical ending the speaker used.
  const sys = messages.find((m) => m.role === "system");
  const said = messages.filter((m) => m.role === "user").map((m) => m.content).join("\n");
  const dictWords = sys && inflectOn() ? dictionaryWords([], sys.content) : [];
  if (sys && dictWords.length) sys.content = inflectionRules(sys.content, dictWords);

  const temperature = typeof body.temperature === "number" ? Math.min(Math.max(body.temperature, 0), 1) : 0.1;
  const r = await fetch(`${MISTRAL}/chat/completions`, {
    method: "POST",
    headers: { authorization: `Bearer ${mistralKey()}`, "content-type": "application/json" },
    body: JSON.stringify({
      model: process.env.MISTRAL_CHAT_MODEL || "mistral-small-latest",
      messages: messages.map((m) => ({ role: m.role, content: m.content })),
      temperature,
      max_tokens: 1500,
    }),
  });
  if (!r.ok) return json({ error: `rewrite service error ${r.status}` }, 502);
  const data = (await r.json()) as { choices?: { message?: { content?: string } }[] };
  const raw = data.choices?.[0]?.message?.content ?? "";
  const content = dictWords.length && raw ? keepSpokenEndings(said, restoreUnspoken(said, raw, dictWords), dictWords) : raw;
  return json({ choices: [{ index: 0, message: { role: "assistant", content } }] });
}
