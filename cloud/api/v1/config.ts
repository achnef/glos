import { json } from "../../lib/common.js";
import { firebase } from "../../lib/firebase.js";

// Public value: the Google web client of the glos-9eccc Firebase project (overridable with GOOGLE_WEB_CLIENT_ID).
const GLOS_GOOGLE_CLIENT = "224796172924-qjgokd9no99cskchrn88188s9ud8aabh.apps.googleusercontent.com";

// Public settings the website and apps need to sign people in. Firebase web config is public by design.
export async function GET(): Promise<Response> {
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
