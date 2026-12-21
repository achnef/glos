// Arabic speech goes to Deepgram Nova-3 Arabic (17 regional variants: Gulf, Levantine, Egyptian, Maghrebi,
// Iraqi…), everything else stays on Mistral. Deepgram's EU endpoint keeps audio and inference in the EU, and
// mip_opt_out keeps our audio out of their model improvement programme. Pay as you go, pre-recorded audio.
//
// Vercel settings:
//   DEEPGRAM_API_KEY   the key (without it, Arabic stays on Mistral)
//   GLOS_ARABIC_STT    "deepgram" (default when the key is set) or "voxtral" to switch back without a deploy
//   DEEPGRAM_BASE      default https://api.eu.deepgram.com

/** Whether Arabic should go to Deepgram. */
export function deepgramForArabic(env: Record<string, string | undefined> = process.env): boolean {
  if (!env.DEEPGRAM_API_KEY) return false;
  return (env.GLOS_ARABIC_STT || "deepgram").toLowerCase() === "deepgram";
}

/**
 * Whether a transcript is Arabic that Deepgram should redo: mostly Arabic letters, and not a mix with a
 * Latin-script language (Deepgram's Arabic model is Arabic-only, so French or English words would suffer).
 */
export function isPlainArabic(text: string): boolean {
  let arabic = 0, latin = 0, letters = 0;
  for (const ch of text) {
    if (!/\p{L}/u.test(ch)) continue;
    letters++;
    if (/\p{Script=Arabic}/u.test(ch)) arabic++;
    else if (/\p{Script=Latin}/u.test(ch)) latin++;
  }
  return letters >= 4 && arabic / letters >= 0.6 && latin / letters <= 0.15;
}

/** The request URL for Nova-3 Arabic, with the person's names and terms as key terms. */
export function deepgramUrl(vocab: string[], base = process.env.DEEPGRAM_BASE || "https://api.eu.deepgram.com"): string {
  const q = new URLSearchParams({ model: "nova-3", language: "ar", smart_format: "true", punctuate: "true", mip_opt_out: "true" });
  for (const term of vocab.slice(0, 50)) q.append("keyterm", term);
  return `${base.replace(/\/+$/, "")}/v1/listen?${q}`;
}

/** Transcribes Arabic audio (or a public link) with Deepgram. Same result shape as speechToText. */
export async function deepgramArabic(file: Blob | { url: string }, vocab: string[] = [], timeoutMs = 30_000):
  Promise<{ text: string; model: string; language: string } | { status: number }> {
  const key = process.env.DEEPGRAM_API_KEY;
  if (!key) return { status: 503 };
  const isLink = !(file instanceof Blob);
  let r: Response;
  try {
    r = await fetch(deepgramUrl(vocab), {
      method: "POST",
      headers: {
        authorization: `Token ${key}`,
        "content-type": isLink ? "application/json" : (file as Blob).type || "audio/wav",
      },
      body: isLink ? JSON.stringify({ url: (file as { url: string }).url }) : (file as Blob),
      signal: AbortSignal.timeout(timeoutMs),
    });
  } catch {
    return { status: 504 };
  }
  if (!r.ok) {
    // Only Deepgram's error message (never the audio or text).
    console.error(`deepgram failed: status=${r.status} ${(await r.text()).slice(0, 300)}`);
    return { status: r.status };
  }
  const data = (await r.json()) as { results?: { channels?: { alternatives?: { transcript?: string }[] }[] } };
  return { text: data.results?.channels?.[0]?.alternatives?.[0]?.transcript ?? "", model: "deepgram-nova-3-ar", language: "ar" };
}
