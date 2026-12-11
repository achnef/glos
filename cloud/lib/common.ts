// Shared helpers for Głos Cloud. Content (audio, text) is never logged or stored.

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

function safeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

/**
 * Beta access: the app sends "Authorization: Bearer <access code>".
 * Codes live in the GLOS_ACCESS_CODES env var, comma separated.
 * Returns an error Response, or null when the caller is allowed.
 */
export function checkAuth(req: Request): Response | null {
  const header = req.headers.get("authorization") || "";
  const token = header.replace(/^Bearer\s+/i, "").trim();
  const codes = (process.env.GLOS_ACCESS_CODES || "")
    .split(",")
    .map((c) => c.trim())
    .filter(Boolean);
  if (!token || !codes.some((c) => safeEqual(c, token))) {
    return json({ error: "invalid access code" }, 401);
  }
  if (!mistralKey()) return json({ error: "server not configured" }, 500);
  return null;
}
