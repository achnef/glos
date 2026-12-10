# Głos Cloud

A small server in Frankfurt (Vercel, region `fra1`) that the Głos app calls for speech-to-text and rewriting. It forwards to Mistral (EU) and holds the Mistral API key, so the key is never inside the app.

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
| `MISTRAL_STT_MODEL` | Optional, default `voxtral-mini-latest` |
| `MISTRAL_CHAT_MODEL` | Optional, default `mistral-small-latest` |

## Deploy

1. vercel.com → Add New → Project → import `achnef/glos`.
2. **Root Directory:** `cloud`. Framework preset: Other. No build command.
3. Add the environment variables above, then Deploy.
4. Your address is `https://<project>.vercel.app/v1`. Test it:
   `curl -H "Authorization: Bearer <code>" https://<project>.vercel.app/v1/me`

Next steps before public launch: real accounts and payments (replace access codes), weekly free quota per user, request size and rate limits per user.
