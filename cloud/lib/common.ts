// Shared helpers for Glosay Cloud. Content (audio, text) is never logged or stored.

export const MISTRAL = "https://api.mistral.ai/v1";

export function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" },
  });
}

export function mistralKey(): string | null {
  return process.env.MISTRAL_API_KEY || null;
}

export { authorize as checkAuth } from "./auth.js";

/** Languages the website and apps are translated into (sign-in links and the waitlist remember it). */
export const UI_LANGS = new Set(["pl", "en", "uk", "cs", "sk", "de", "es", "fr", "it", "pt", "nl"]);
