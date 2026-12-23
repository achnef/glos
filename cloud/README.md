# Glosay Cloud

A small server in Frankfurt (Vercel, region `fra1`) that the Glosay app calls for speech-to-text and rewriting. It forwards to Mistral (EU) and holds the Mistral API key, so the key is never inside the app.

| Endpoint | What |
| --- | --- |
| `GET /v1/me` | Checks the access code |
| `POST /v1/audio/transcriptions` | Speech-to-text (Voxtral), multipart `file` + optional `language` |
| `POST /v1/chat/completions` | Rewrite and command mode (Mistral Small), OpenAI-compatible |

Audio and text are not logged or stored by this server.

## Environment variables (Vercel → Project → Settings → Environment Variables)

| Name | Value |
| --- | --- |
| `MISTRAL_API_KEY` | Your key from console.mistral.ai (secret) |
| `GLOS_ACCESS_CODES` | Comma-separated beta codes you give to testers, e.g. `ania-7f3k,test-92jd` |
| `FIREBASE_API_KEY` | Firebase Web API key (public). Turns on accounts: sign-in, sync, account page |
| `FIREBASE_PROJECT_ID` | Firebase project id, e.g. `glos-app` |
| `FIREBASE_AUTH_DOMAIN` | Optional. Defaults to `<project id>.firebaseapp.com` |
| `MISTRAL_STT_MODEL` | Optional, default `voxtral-mini-transcribe-3-0` (Voxtral 3, supports Polish) |
| `MISTRAL_CHAT_MODEL` | Optional, default `mistral-small-latest` |
| `GLOS_INFLECT` | Optional trial, off unless `1`. Dictionary words keep the grammatical ending the speaker said ("z Kowalczykiem", not "z Kowalczyk"). Check it first with `cloud/eval/inflection-eval.ts`. |

## Deploy

1. vercel.com → Add New → Project → import `achnef/glos`.
2. **Root Directory:** `cloud`. Framework preset: Other. No build command.
3. Add the environment variables above, then Deploy.
4. Your address is `https://<project>.vercel.app/v1`. Test it:
   `curl -H "Authorization: Bearer <code>" https://<project>.vercel.app/v1/me`

Next steps before public launch: real accounts and payments (replace access codes), weekly free quota per user, request size and rate limits per user.

## Website and waitlist

`public/index.html` is the website (Polish and English) served at the root of the domain.
The beta form posts to `POST /v1/waitlist`, which stores emails in Upstash Redis.

1. In Vercel: project → Storage → Create database → **Upstash for Redis** → connect it to this project
   (it adds `KV_REST_API_URL` and `KV_REST_API_TOKEN` automatically).
2. Add env var `GLOS_ADMIN_CODE` (any long random text) and redeploy.
3. Download the list: `curl -H "Authorization: Bearer <GLOS_ADMIN_CODE>" https://<domain>/v1/waitlist -o waitlist.csv`

## Accounts

Firebase Authentication signs people in (Google, Apple, email + password, email link). The apps never talk to
Firebase directly: they call `/v1/auth/*` here. Synced data (dictionary, styles, plan, weekly usage) lives in the
same Upstash Redis as the waitlist, keyed by Firebase user id, so there is no database to set up and no SQL to run.

## Admin page

`/admin.html` shows accounts, activity, words, estimated Mistral cost, revenue this quarter, beta codes, the waitlist
and server settings, and lets an admin set Plus or Team by hand, reset a trial or word counts, block an account or
delete its synced data. Every change is logged (Log tab).

1. In Vercel add `GLOS_ADMIN_EMAILS` = your email and redeploy. This makes you an **owner**. Owners add and remove other admins on the page itself (Admins tab); those admins can do everything except that.
2. Open `https://<domain>/admin.html` and sign in with that account. The email must be verified (Google sign-in is).

The API behind it is `GET/POST /v1/admin`, served by `api/v1/config.ts` (the Hobby plan allows 12 functions).
It shows counts and account details only, never notes, dictionary entries or dictated text.

Statistics start when this is deployed: each account gets a small record (email, first and last seen, platform)
when an app calls the server, and each day keeps anonymous totals (active accounts, words by platform) for 400 days.
Platform is guessed from the User-Agent. Plan and block changes reach the apps within about 5 minutes (sign-in cache).
Deleting someone's synced data does not remove their Firebase sign-in; do that in the Firebase console.

Messages people send from their account page wait in the Messages tab. For an email alert when someone new is waiting:

1. Verify your domain at resend.com (it gives you DNS records to add) and create an API key.
2. In Vercel add `RESEND_API_KEY` = the key and `GLOS_MAIL_FROM` = `Glosay <alerts@your-domain>`, then redeploy.
3. Alerts go to `GLOS_ADMIN_EMAILS`. They contain no name, address or message text. System tab → "Email alert for messages" shows `on`.

Deleting an account that uses Sign in with Apple also disconnects Glosay from the person's Apple account. This runs through
Firebase, which needs the Apple provider's Services ID, Team ID, Key ID and private key filled in (Firebase console →
Authentication → Sign-in method → Apple). Without them the account is still deleted, only the Apple link stays.

Optional: `GLOS_COST_PER_10K_PLN` (default 1.4) for the cost estimate.

