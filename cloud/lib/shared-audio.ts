// Shared audio: voice messages and recordings that people share to Głos from WhatsApp, Telegram,
// Voice Memos or a file manager. Pure helpers (no network), so they can be tested on their own.

/** Formats Mistral's transcription accepts, keyed by the file extension or MIME subtype we may receive. */
const FORMATS: Record<string, string> = {
  mp3: "mp3", mpeg: "mp3", mpga: "mp3",
  wav: "wav", wave: "wav", "x-wav": "wav",
  m4a: "m4a", mp4: "m4a", "x-m4a": "m4a", aac: "m4a",
  flac: "flac", "x-flac": "flac",
  // WhatsApp and Telegram voice messages are Opus inside an Ogg container.
  ogg: "ogg", oga: "ogg", opus: "ogg",
  webm: "webm",
};

/**
 * The file name to give Mistral, from the shared file's name or MIME type ("PTT-2026.opus", "audio/ogg"),
 * or null when the format isn't one we can transcribe.
 */
export function audioFileName(fileName: string, contentType: string): string | null {
  const ext = /\.([a-z0-9]{2,5})$/i.exec(fileName.trim())?.[1]?.toLowerCase();
  if (ext && FORMATS[ext]) return `audio.${FORMATS[ext]}`;
  const sub = /^(?:audio|video)\/([a-z0-9.+-]+)/i.exec(contentType.trim())?.[1]?.toLowerCase().replace(/;.*$/, "");
  if (sub && FORMATS[sub]) return `audio.${FORMATS[sub]}`;
  return null;
}

/** Languages a shared message can be translated into (code → English name for the prompt). */
export const TRANSLATE_TO: Record<string, string> = {
  pl: "Polish", en: "English", uk: "Ukrainian", cs: "Czech", sk: "Slovak", de: "German", es: "Spanish",
  fr: "French", it: "Italian", pt: "Portuguese", nl: "Dutch", ar: "Arabic",
};

const KEEP = " Keep every fact, name and number. Do not add, answer or comment on anything. Reply with the text only, no quotes or markdown.";

/** Light clean-up of someone else's voice message: readable, but still their words and their language. */
export const CLEANUP_PROMPT =
  "You receive the transcript of a voice message. Make it easy to read: fix punctuation and capitalisation, " +
  "split it into short paragraphs, and remove filler sounds (um, uh, eee, yyy) and stutters. Keep the speaker's own words, " +
  "tone and language; if they switch languages, keep each part in the language it was spoken in. Do not translate or summarise." + KEEP;

export function translatePrompt(lang: string): string | null {
  const name = TRANSLATE_TO[lang];
  if (!name) return null;
  return `Translate this voice message into natural, everyday ${name}. Keep the paragraphs and the speaker's tone.` +
    ` If parts are already in ${name}, keep them as they are.` + KEEP;
}

/**
 * Splits a long transcript into pieces of at most `maxWords`, at sentence ends where possible, so each piece
 * can be cleaned or translated in parallel within the function's time limit. At most `maxPieces` pieces;
 * whatever is left goes into the last piece.
 */
export function chunkText(text: string, maxWords = 600, maxPieces = 8): string[] {
  const sentences = text.trim().split(/(?<=[.!?…。؟])\s+|\n+/).filter((s) => s.trim());
  const pieces: string[] = [];
  let cur: string[] = [];
  let count = 0;
  for (const s of sentences) {
    const n = s.split(/\s+/).filter(Boolean).length;
    if (count > 0 && count + n > maxWords && pieces.length < maxPieces - 1) {
      pieces.push(cur.join(" "));
      cur = [];
      count = 0;
    }
    cur.push(s.trim());
    count += n;
  }
  if (cur.length) pieces.push(cur.join(" "));
  return pieces;
}

export function wordCount(text: string): number {
  return text.split(/\s+/).filter(Boolean).length;
}
