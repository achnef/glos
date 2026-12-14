import { mistralKey, MISTRAL } from "./common.js";

/** Speech to text through Mistral. Newest model first (Voxtral 3 supports Polish); falls back if the account can't use it. */
export async function speechToText(file: Blob, language: string): Promise<{ text: string; model: string } | { status: number }> {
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
      return { text: data.text ?? "", model };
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

/** One chat completion with the server's model. Returns null on failure. */
export async function rewriteText(system: string, user: string, temperature = 0.1): Promise<string | null> {
  const r = await fetch(`${MISTRAL}/chat/completions`, {
    method: "POST",
    headers: { authorization: `Bearer ${mistralKey()}`, "content-type": "application/json" },
    body: JSON.stringify({
      model: process.env.MISTRAL_CHAT_MODEL || "mistral-small-latest",
      messages: [{ role: "system", content: system }, { role: "user", content: user }],
      temperature,
      max_tokens: 1500,
    }),
  });
  if (!r.ok) return null;
  const data = (await r.json()) as { choices?: { message?: { content?: string } }[] };
  return data.choices?.[0]?.message?.content ?? null;
}
