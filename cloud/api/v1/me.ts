import { checkAuth, json } from "../../lib/common.js";

// Lets the app check its access code and see where requests are processed.
export async function GET(req: Request): Promise<Response> {
  const denied = checkAuth(req);
  if (denied) return denied;
  return json({ ok: true, region: process.env.VERCEL_REGION || "fra1", provider: "mistral" });
}
