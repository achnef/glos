import { json } from "../../lib/common.js";
import { firebase } from "../../lib/firebase.js";

// Public settings the website and apps need to sign people in. Firebase web config is public by design.
export async function GET(): Promise<Response> {
  const fb = firebase();
  return json({
    accounts: !!fb,
    // OAuth web client id Firebase made for Google sign-in; the Android app uses it for the native Google sheet.
    googleClientId: process.env.GOOGLE_WEB_CLIENT_ID || null,
    firebase: fb ? { apiKey: fb.apiKey, authDomain: fb.authDomain, projectId: fb.projectId } : null,
  });
}
