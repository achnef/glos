// Firebase Authentication over REST. Glosay only uses Firebase to sign people in; the Web API key
// and project id are public values. No service account is needed.

export type Firebase = { apiKey: string; projectId: string; authDomain: string };

export function firebase(): Firebase | null {
  const apiKey = process.env.FIREBASE_API_KEY || "";
  const projectId = process.env.FIREBASE_PROJECT_ID || "";
  if (!apiKey || !projectId) return null;
  return { apiKey, projectId, authDomain: process.env.FIREBASE_AUTH_DOMAIN || `${projectId}.firebaseapp.com` };
}

const IDT = "https://identitytoolkit.googleapis.com/v1/accounts:";

/** Calls an Identity Toolkit method. Returns status and parsed body. */
export async function idt(fb: Firebase, method: string, body: unknown): Promise<{ status: number; data: any }> {
  const r = await fetch(`${IDT}${method}?key=${encodeURIComponent(fb.apiKey)}`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify(body),
  });
  return { status: r.status, data: await r.json().catch(() => ({})) };
}

export async function refreshToken(fb: Firebase, refresh: string): Promise<{ status: number; data: any }> {
  const r = await fetch(`https://securetoken.googleapis.com/v1/token?key=${encodeURIComponent(fb.apiKey)}`, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ grant_type: "refresh_token", refresh_token: refresh }).toString(),
  });
  return { status: r.status, data: await r.json().catch(() => ({})) };
}

/** Firebase error code, e.g. "EMAIL_EXISTS" or "INVALID_LOGIN_CREDENTIALS". */
export function fbError(data: any): string {
  return String(data?.error?.message || "").split(" ")[0].split(":")[0];
}
