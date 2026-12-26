import { json, mistralKey, MISTRAL } from "../../lib/common.js";
import { authorize, standing } from "../../lib/auth.js";
import { pausedBody } from "../../lib/plans.js";

/** Streaming model. The short-lived key below only works for this exact model. */
export const REALTIME_MODEL = process.env.MISTRAL_RT_MODEL || "voxtral-mini-transcribe-realtime-3";

// Streaming dictation: the app streams the microphone straight to Mistral (EU) while you speak,
// so the text is ready when you let go. This hands the app a short-lived key that only
// opens one kind of connection; the real API key never leaves the server.
// Off unless GLOS_REALTIME=1, so it can be switched off at once without a new app version
// (the apps then use the normal one-request dictation).
export async function GET(req: Request): Promise<Response> {
  const caller = await authorize(req);
  if (caller instanceof Response) return caller;
  if (process.env.GLOS_REALTIME !== "1") return json({ error: "streaming off" }, 404);
  const plan = await standing(caller);
  if (plan.phase === "paused") return json(pausedBody(plan), 429);
  // Slow mode (Plus above the full-speed allowance): no live text, so the apps upload the recording instead.
  if (plan.phase === "slow") return json({ error: "slow mode", resets: plan.resets }, 409);
  const r = await fetch(`${MISTRAL}/client/sessions`, {
    method: "POST",
    headers: { authorization: `Bearer ${mistralKey()}`, "content-type": "application/json" },
    body: JSON.stringify({ purpose: "realtime", model: REALTIME_MODEL }),
    signal: AbortSignal.timeout(4000),
  }).catch(() => null);
  if (!r || !r.ok) {
    console.error(`realtime session failed: status=${r?.status ?? "network"} ${r ? (await r.text()).slice(0, 300) : ""}`);
    return json({ error: "streaming unavailable" }, 503);
  }
  const data = (await r.json()) as { client_secret?: { value?: string; expires_at?: string | number }; expires_at?: string | number };
  const token = data.client_secret?.value;
  if (!token) return json({ error: "streaming unavailable" }, 503);
  const expires = data.client_secret?.expires_at ?? data.expires_at ?? null;
  const at = typeof expires === "number" ? expires * 1000 : Date.parse(expires || "");
  return json({
    token,
    model: REALTIME_MODEL,
    url: `wss://api.mistral.ai/v1/audio/transcriptions/realtime?model=${encodeURIComponent(REALTIME_MODEL)}`,
    expires_at: expires,
    // Seconds left, so the apps can reuse the key for the next dictations whatever their clock says.
    expires_in: Number.isFinite(at) ? Math.round((at - Date.now()) / 1000) : null,
    // Lower = the final words arrive sooner after you stop; higher = a little more context per word.
    delay_ms: Number(process.env.GLOS_RT_DELAY_MS) || 240,
  });
}
