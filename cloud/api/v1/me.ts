import { json } from "../../lib/common.js";
import { authorize, usedThisWeek, weeklyLimit } from "../../lib/auth.js";

// Lets the app check its sign-in (or access code) and see where requests are processed.
export async function GET(req: Request): Promise<Response> {
  const caller = await authorize(req);
  if (caller instanceof Response) return caller;
  const base = { ok: true, region: process.env.VERCEL_REGION || "fra1", provider: "mistral" };
  if (caller.kind === "code") return json({ ...base, account: null, usage: { words: await usedThisWeek(caller), limit: weeklyLimit(caller) } });
  return json({
    ...base,
    account: { id: caller.id, email: caller.email, plan: caller.plan },
    usage: { words: await usedThisWeek(caller), limit: weeklyLimit(caller) },
  });
}
