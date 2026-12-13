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
  });
}
