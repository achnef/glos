// Shared audio: voice messages and recordings that people share to Glosay from WhatsApp, Telegram,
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

/** Longest transcript that is cleaned up or translated (8 pieces of 600 words, in parallel). */
export const MAX_REWRITE_WORDS = 4800;

// Video and music platforms: their terms forbid downloading, Apple rejects apps that do it, and they block servers.
const PLATFORMS = [
  "youtube.com", "youtu.be", "youtube-nocookie.com", "tiktok.com", "instagram.com", "facebook.com", "fb.watch",
  "fb.com", "messenger.com", "x.com", "twitter.com", "vimeo.com", "dailymotion.com", "twitch.tv", "spotify.com",
  "soundcloud.com", "music.apple.com", "podcasts.apple.com", "netflix.com", "linkedin.com", "threads.net", "snapchat.com",
];

/**
 * A link someone shared to Glosay, as a URL Mistral can download the recording from.
 * Share links of Dropbox and Google Drive become their direct-download form.
 * "platform": YouTube, TikTok and the like (not supported); "invalid": not a public https link.
 */
export function linkTarget(raw: string): { url: string } | { error: "platform" | "invalid" } {
  const found = /https?:\/\/[^\s<>"']+/i.exec(raw.trim())?.[0]?.replace(/[).,;!?]+$/, "");
  if (!found || found.length > 2083) return { error: "invalid" };
  let u: URL;
  try {
    u = new URL(found);
  } catch {
    return { error: "invalid" };
  }
  const host = u.hostname.toLowerCase().replace(/^www\.|^m\.|^mobile\./, "");
  if (PLATFORMS.some((p) => host === p || host.endsWith("." + p))) return { error: "platform" };
  // Only public web addresses: no local machines, IP addresses or credentials in the link.
  if (u.username || u.password || !host.includes(".") || /^[\d.]+$/.test(host) || host.includes(":") ||
      host === "localhost" || host.endsWith(".local") || host.endsWith(".internal")) return { error: "invalid" };
  if (u.protocol === "http:") u.protocol = "https:";
  if (u.protocol !== "https:") return { error: "invalid" };

  if (host === "dropbox.com" || host.endsWith(".dropbox.com")) {
    u.searchParams.delete("dl");
    u.searchParams.set("dl", "1");
  }
  if (host === "drive.google.com") {
    const id = /\/file\/d\/([\w-]+)/.exec(u.pathname)?.[1] ?? u.searchParams.get("id");
    if (id) return { url: `https://drive.usercontent.google.com/download?id=${id}&export=download&confirm=t` };
  }
  return { url: u.toString() };
}

/** A brisk speaking pace, so estimates lean high: better to warn early than to run past the limit. */
export const WORDS_PER_MINUTE = 150;

// Typical bitrates (kbit/s) of what people share. Lower than usual where it matters, so durations lean long.
const KBPS: Record<string, number> = { ogg: 24, webm: 24, mp3: 64, m4a: 64, wav: 256, flac: 400 };
const VIDEO_KBPS = 1500;

/** Rough length in seconds of a recording of `bytes` in `format` ("ogg", "m4a"… or "video"). */
export function estimateSeconds(bytes: number, format: string): number {
  const kbps = format === "video" ? VIDEO_KBPS : KBPS[format] ?? 64;
  return Math.ceil((bytes * 8) / (kbps * 1000));
}

export function estimateWords(seconds: number): number {
  return Math.ceil((seconds / 60) * WORDS_PER_MINUTE);
}

/** The format key for a MIME type from a download ("audio/mpeg" → "mp3", "video/mp4" → "video"), or null. */
export function formatOfType(contentType: string): string | null {
  const t = contentType.trim().toLowerCase();
  if (t.startsWith("video/")) return "video";
  if (!t.startsWith("audio/") && t !== "application/ogg") return null;
  return audioFileName("", t === "application/ogg" ? "audio/ogg" : t)?.slice("audio.".length) ?? "m4a";
}

/** The first `n` words of `text`, keeping its spacing and line breaks. */
export function firstWords(text: string, n: number): string {
  if (n <= 0) return "";
  const re = /\S+/g;
  let m: RegExpExecArray | null;
  let count = 0;
  while ((m = re.exec(text))) {
    if (++count === n) return text.slice(0, m.index + m[0].length);
  }
  return text;
}
