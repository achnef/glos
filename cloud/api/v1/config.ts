import { json } from "../../lib/common.js";
import { firebase } from "../../lib/firebase.js";
import { revenuecatRevenue, revenuecatWebhook } from "../../lib/revenuecat.js";
import { adminGet, adminPost } from "../../lib/admin.js";

// /v1/billing/revenuecat is served here too (vercel.json rewrite): Vercel's Hobby plan allows at most
// 12 functions per deployment, and a 13th made every production deployment fail.
const isRevenuecat = (req: Request) => {
  const u = new URL(req.url);
  return u.searchParams.get("hook") === "revenuecat" || u.pathname.endsWith("/billing/revenuecat");
};

// /v1/admin (the admin page's API) is served here for the same reason.
const isAdmin = (req: Request) => {
  const u = new URL(req.url);
  return u.searchParams.get("hook") === "admin" || u.pathname.endsWith("/v1/admin");
};

// Public value: the Google web client of the glos-9eccc Firebase project (overridable with GOOGLE_WEB_CLIENT_ID).
const GLOS_GOOGLE_CLIENT = "224796172924-qjgokd9no99cskchrn88188s9ud8aabh.apps.googleusercontent.com";

// Public settings the website and apps need to sign people in. Firebase web config is public by design.
export async function GET(req: Request): Promise<Response> {
  if (isRevenuecat(req)) return revenuecatRevenue(req);
  if (isAdmin(req)) return adminGet(req);
  const fb = firebase();
  return json({
    accounts: !!fb,
    // OAuth web client id Firebase made for Google sign-in; the Android app uses it for the native Google sheet.
    googleClientId: process.env.GOOGLE_WEB_CLIENT_ID || (fb?.projectId === "glos-9eccc" ? GLOS_GOOGLE_CLIENT : null),
    firebase: fb ? { apiKey: fb.apiKey, authDomain: fb.authDomain, projectId: fb.projectId } : null,
    // Paid plans. Off during the free beta. The website links to the payment page with the account
    // id ({uid}) and e-mail ({email}) filled in, e.g. a RevenueCat Web Purchase Link.
    billing: process.env.GLOS_BILLING === "1",
    webCheckout: process.env.GLOS_WEB_CHECKOUT_URL || null,
    webManage: process.env.GLOS_WEB_MANAGE_URL || null,
    // RevenueCat public SDK keys (public by design). Set them to show "Get Plus" in the apps.
    revenuecat: { ios: process.env.REVENUECAT_IOS_KEY || null, android: process.env.REVENUECAT_ANDROID_KEY || null },
  });
}

export async function POST(req: Request): Promise<Response> {
  if (isRevenuecat(req)) return revenuecatWebhook(req);
  if (isAdmin(req)) return adminPost(req);
  return json({ error: "method not allowed" }, 405);
}
