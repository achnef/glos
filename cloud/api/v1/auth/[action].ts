import { UI_LANGS, json } from "../../../lib/common.js";
import { fbError, firebase, idt, refreshToken } from "../../../lib/firebase.js";
import { cmd, key, redis } from "../../../lib/redis.js";

// Sign-in for the apps, so they need no Firebase SDK. Every success returns the same shape:
// { access_token, refresh_token, expires_in, user: { id, email } }
//
// POST /v1/auth/password {email, password}   sign in
// POST /v1/auth/signup   {email, password}   create account
// POST /v1/auth/google  {id_token}         native Google sheet on Android → session
// POST /v1/auth/apple   {id_token, nonce}  native Sign in with Apple on iPhone → session
// POST /v1/auth/refresh  {refresh_token}     new access token (no user field)
// POST /v1/auth/link     {email, lang}       email a sign-in link → {sid}
// POST /v1/auth/verify   {sid}               after the link was tapped → session, or 404 while waiting
// POST /v1/auth/claim    {sid, access_token, refresh_token}   called by login.html when the link is opened

const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/;

function session(d: any) {
  return {
    access_token: d.idToken,
    refresh_token: d.refreshToken,
    expires_in: Number(d.expiresIn) || 3600,
    user: { id: d.localId, email: d.email || "" },
  };
}

function site(req: Request): string {
  const u = new URL(req.url);
  const host = req.headers.get("x-forwarded-host") || u.host;
  const proto = req.headers.get("x-forwarded-proto") || u.protocol.replace(":", "");
  return `${proto}://${host}`;
}

export async function POST(req: Request): Promise<Response> {
  const fb = firebase();
  if (!fb) return json({ error: "accounts not configured" }, 503);
  const action = new URL(req.url).pathname.split("/").filter(Boolean).pop() || "";
  let b: Record<string, unknown>;
  try { b = (await req.json()) as Record<string, unknown>; } catch { return json({ error: "expected JSON" }, 400); }
  const email = String(b.email || "").trim().toLowerCase();
  const password = String(b.password || "");

  switch (action) {
    case "password": {
      const r = await idt(fb, "signInWithPassword", { email, password, returnSecureToken: true });
      if (r.status === 200) return json(session(r.data));
      const e = fbError(r.data);
      if (e === "TOO_MANY_ATTEMPTS_TRY_LATER") return json({ error: "too many attempts" }, 429);
      return json({ error: "wrong email or password" }, r.status >= 500 ? 502 : 400);
    }
    case "signup": {
      if (!EMAIL.test(email)) return json({ error: "invalid email" }, 400);
      const r = await idt(fb, "signUp", { email, password, returnSecureToken: true });
      if (r.status === 200) return json(session(r.data));
      const e = fbError(r.data);
      if (e === "EMAIL_EXISTS") return json({ error: "account exists" }, 422);
      if (e === "WEAK_PASSWORD") return json({ error: "password must have at least 6 characters" }, 400);
      return json({ error: e || "could not sign up" }, r.status >= 500 ? 502 : 400);
    }
    case "google": {
      const idToken = String(b.id_token || "");
      if (idToken.split(".").length !== 3) return json({ error: "invalid token" }, 400);
      const r = await idt(fb, "signInWithIdp", {
        postBody: new URLSearchParams({ id_token: idToken, providerId: "google.com" }).toString(),
        requestUri: site(req),
        returnSecureToken: true,
        returnIdpCredential: true,
      });
      if (r.status === 200 && r.data.idToken) return json(session(r.data));
      return json({ error: fbError(r.data) || "google sign-in failed" }, r.status >= 500 ? 502 : 401);
    }
    case "apple": {
      const idToken = String(b.id_token || "");
      const nonce = String(b.nonce || "");
      if (idToken.split(".").length !== 3 || !nonce) return json({ error: "invalid token" }, 400);
      const r = await idt(fb, "signInWithIdp", {
        postBody: new URLSearchParams({ id_token: idToken, providerId: "apple.com", nonce }).toString(),
        requestUri: site(req),
        returnSecureToken: true,
        returnIdpCredential: true,
      });
      if (r.status === 200 && r.data.idToken) return json(session(r.data));
      return json({ error: fbError(r.data) || "apple sign-in failed" }, r.status >= 500 ? 502 : 401);
    }
    case "refresh": {
      const r = await refreshToken(fb, String(b.refresh_token || ""));
      if (r.status !== 200) return json({ error: "session expired" }, r.status >= 500 ? 502 : 401);
      return json({ access_token: r.data.id_token, refresh_token: r.data.refresh_token, expires_in: Number(r.data.expires_in) || 3600 });
    }
    case "link": {
      if (!EMAIL.test(email)) return json({ error: "invalid email" }, 400);
      const db = redis();
      if (!db) return json({ error: "accounts not configured" }, 503);
      const sid = crypto.randomUUID().replace(/-/g, "") + crypto.randomUUID().replace(/-/g, "");
      await cmd(db, ["SET", key.link(sid), "waiting", "EX", 900]);
      const lang = UI_LANGS.has(String(b.lang)) ? String(b.lang) : "pl";
      const continueUrl = `${site(req)}/login.html?sid=${sid}&email=${encodeURIComponent(email)}&lang=${lang}`;
      const r = await idt(fb, "sendOobCode", { requestType: "EMAIL_SIGNIN", email, continueUrl, canHandleCodeInApp: true });
      if (r.status !== 200) return json({ error: fbError(r.data) || "could not send email" }, r.status >= 500 ? 502 : 400);
      return json({ ok: true, sid });
    }
    case "claim": {
      const db = redis();
      const sid = String(b.sid || "");
      if (!db || !/^[a-f0-9]{64}$/.test(sid)) return json({ error: "bad request" }, 400);
      if ((await cmd(db, ["GET", key.link(sid)])) !== "waiting") return json({ error: "link expired" }, 410);
      // Only store a session Firebase itself confirms.
      const look = await idt(fb, "lookup", { idToken: String(b.access_token || "") });
      const u = look.data?.users?.[0];
      if (look.status !== 200 || !u?.localId || !b.refresh_token) return json({ error: "invalid session" }, 401);
      const s = { access_token: b.access_token, refresh_token: b.refresh_token, expires_in: 3600, user: { id: u.localId, email: u.email || "" } };
      await cmd(db, ["SET", key.link(sid), JSON.stringify(s), "EX", 300]);
      return json({ ok: true });
    }
    case "verify": {
      const db = redis();
      const sid = String(b.sid || "");
      if (!db || !/^[a-f0-9]{64}$/.test(sid)) return json({ error: "bad request" }, 400);
      const v = (await cmd(db, ["GET", key.link(sid)])) as string | null;
      if (!v) return json({ error: "link expired" }, 410);
      if (v === "waiting") return json({ error: "not yet" }, 404);
      await cmd(db, ["DEL", key.link(sid)]);
      return json(JSON.parse(v));
    }
  }
  return json({ error: "unknown action" }, 404);
}
