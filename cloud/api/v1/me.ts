import { json } from "../../lib/common.js";
import { authorize, standing } from "../../lib/auth.js";

// Lets the app check its sign-in (or access code), its plan and words used, and where requests are processed.
// usage: { words, limit, plan, phase, period, resets, warn }. limit is null when nothing is limited (free beta).
export async function GET(req: Request): Promise<Response> {
  const caller = await authorize(req);
  if (caller instanceof Response) return caller;
  const s = await standing(caller);
  const base = { ok: true, region: process.env.VERCEL_REGION || "fra1", provider: "mistral", billing: process.env.GLOS_BILLING === "1" };
  const usage = { words: s.words, limit: s.limit, plan: s.plan, phase: s.phase, period: s.period, resets: s.resets, warn: s.warn };
  if (caller.kind === "code") return json({ ...base, account: null, usage });
  return json({ ...base, account: { id: caller.id, email: caller.email, plan: s.plan }, usage });
}
