/**
 * Spoken symbols for social posts: "hashtag summer" → "#summer" (Instagram, Facebook, TikTok, X).
 * Speech models write the spoken word ("hashtag", "hasztag") or a loose "# summer"; both become "#summer".
 * Applied on the server to every dictation, with or without the AI clean-up.
 */
const HASHTAG = /(?<![\p{L}\p{N}#])(?:hash[\s-]?tag|hasz[\s-]?tag|hasz[\s-]?teg|hesz[\s-]?tag|hasztagiem|hashtagiem)\s*[,.:]?\s+([\p{L}\p{N}_]+)/giu;
const LOOSE_HASH = /(^|[\s(])#\s+(\p{L}[\p{L}\p{N}_]*)/gu;

export function spokenSymbols(text: string): string {
  return text.replace(HASHTAG, (_m, word: string) => "#" + word).replace(LOOSE_HASH, (_m, pre: string, word: string) => pre + "#" + word);
}
