# Glosay

Voice dictation for Mac and Windows. Hold a shortcut, speak Polish, English or both in one sentence, and clean text appears wherever your cursor is: Messages, Messenger, WhatsApp, Slack, Teams, Gmail, Word, VS Code.

Two ways to run it:

- **Glosay Cloud (default):** nothing to download. Speech and text go to our EU server (`cloud/`, Vercel Frankfurt), which uses Mistral and deletes them right away.
- **Private mode:** one-time download of about 2.2 GB; everything runs on the computer, also offline.

## What it does

| Feature | How |
| --- | --- |
| Dictate anywhere | Hold **⌘⇧Space** (Mac) / **Ctrl+Shift+Space** (Windows), speak, release. Text is pasted at the cursor and your clipboard is restored. |
| Polish + English | Whisper large-v3 turbo on-device, auto language per dictation, PL/EN mixing. |
| Clean text | Built-in AI engine (llama.cpp) with the Polish Bielik model, downloaded in-app: punctuation, self-corrections ("w czwartek, nie, w piątek"), numbers ("1 200 zł"). Offline rules (fillers, capitals, dictionary) always run too. Nothing else to install. |
| Modes per app | Chat (Messages, Messenger, WhatsApp, Telegram, Signal, Slack, Teams…), E-mail, Notes, Code, AI prompt, plus your own. Browser tabs (messenger.com, web.whatsapp.com, Gmail) are recognised by tab title. |
| Command mode | Select text, hold **⌘⇧K** / **Ctrl+Shift+K**, say "skróć to" / "make it formal" / "przetłumacz na angielski". Needs the AI rewrite. |
| Compare view | **⌥⇧Space** / **Alt+Shift+Space** shows exactly what you said vs what was inserted. |
| Dictionary | Words to recognise, replacements that keep Polish endings (Kowalczik → Kowalczyka), and snippets (say "mój adres", get your full address). |
| Developer mode | "camel case user id" → `userId`, "snake case max retries" → `max_retries`. |
| Privacy | Account optional (it syncs dictionary, styles and Scratchpad notes through EU servers), no screenshots, recordings never stored by Glosay, a counter of bytes sent from the computer. See [privacy.html](cloud/public/privacy.html). |

## Set up Glosay Cloud (one time, about 10 minutes)

1. **Mistral:** sign in at https://console.mistral.ai, add billing, then API Keys → Create new key. Keep it secret; never put it in the app or the repo.
2. **Vercel:** Add New → Project → import `achnef/glos`, set **Root Directory** to `cloud`, framework "Other".
3. In the Vercel project → Settings → Environment Variables add:
   - `MISTRAL_API_KEY` = your Mistral key
   - `GLOS_ACCESS_CODES` = one or more codes for testers, comma separated (e.g. `ania-7f3k`)
4. Deploy. Your address is `https://<project>.vercel.app/v1`. The live server is `https://glosay.app/v1` (the app's default; apps from before 23 Dec 2026 use `https://glos-topaz.vercel.app/v1`, so keep it working).
5. In Glosay → Ustawienia → Glosay Cloud, enter the address and your access code, press **Sprawdź**.

Details: [cloud/README.md](cloud/README.md).

## Install and test (easiest: download a build)

Every push to `main` builds installers on GitHub.

1. Open the repo on GitHub → **Actions** → the latest **Build** run → scroll to **Artifacts**.
2. Download **Glosay-macOS** (`.dmg`) or **Glosay-Windows** (`.msi` or `-setup.exe`) and unzip.
3. Install:
   - **Mac:** open the `.dmg`, drag Glosay to Applications. The app is not signed yet, so the first time **right-click Glosay → Open → Open**. If macOS says it is damaged, run `xattr -cr /Applications/Glosay.app` in Terminal.
   - **Windows:** run the installer. SmartScreen will warn (unsigned): **More info → Run anyway**.
4. First run walks you through: languages → **Glosay Cloud** (enter your access code) or **Private mode** (download the speech model, ~550 MB, and the Polish Bielik rewrite model, 1.7 GB) → microphone check → a test field.
5. **Mac permissions** (required):
   - System Settings → Privacy & Security → **Microphone** → Glosay on.
   - System Settings → Privacy & Security → **Accessibility** → Glosay on (needed to paste text into other apps). Restart Glosay after enabling.
   - When you first dictate in Safari/Chrome, allow Glosay to read the tab title (used only to pick Chat vs E-mail mode).

### Test checklist

1. Open Messages / Messenger / WhatsApp, click in the message box, hold the shortcut and say: *"Cześć, będę za dziesięć minut, nie, za piętnaście."* → release. Text should appear in under 2 seconds.
2. Open Gmail or Mail and dictate a sentence; the history should show the E-mail mode.
3. Say a mixed sentence: *"Zmergowałem pull request i zrobię deploy na staging."*
4. Press **⌥⇧Space** / **Alt+Shift+Space** to see what Glosay changed.
5. Add a word in **Słownik** and dictate it.
6. Select some text, hold **⌘⇧K** / **Ctrl+Shift+K** and say *"skróć to"* (command mode).
7. Ustawienia → Redakcja tekstu → **Sprawdź** tests the built-in engine. Advanced users can switch to their own server (Ollama, LM Studio) there.

## Build it yourself

Requirements:

- **Node.js 20+** and **Rust** (https://rustup.rs)
- **Mac:** Xcode Command Line Tools (`xcode-select --install`) and CMake (`brew install cmake`)
- **Windows:** Visual Studio 2022 Build Tools ("Desktop development with C++"), CMake, and LLVM (`winget install LLVM.LLVM`); then set `LIBCLANG_PATH=C:\Program Files\LLVM\bin`

```bash
git clone https://github.com/achnef/glos
cd glos
./scripts/build-llama-server.sh        # Windows: ./scripts/build-llama-server.ps1 (one-time, builds the AI engine)
npm install
npm run tauri dev      # run in development (hot reload for the UI)
npm run tauri build    # make an installer in src-tauri/target/release/bundle/
```

The first Rust build compiles whisper.cpp and takes 5–10 minutes; later builds are fast. Run the clean-up tests with `cd src-tauri && cargo test --lib`.

## How it works

```
hold shortcut ──► mic (cpal, 16 kHz, in memory) ──► release
   │                                                   │
   └─ active app + tab title (for the mode)            ▼
                                   Whisper (whisper.cpp, Metal on Apple Silicon)
                                                       ▼
                    snippet? ─► rules (fillers, dictionary, dev identifiers)
                                                       ▼
             rewrite: built-in llama-server (Bielik) on 127.0.0.1, or your own server
                                                       ▼
                        clipboard + ⌘V / Ctrl+V ─► clipboard restored ─► history
```

| Path | What |
| --- | --- |
| `src-tauri/src/lib.rs` | Shortcuts, dictation flow, tray, commands for the UI |
| `src-tauri/src/audio.rs` | Microphone capture and resampling |
| `src-tauri/src/stt.rs` | Whisper speech-to-text, Polish hallucination filter |
| `src-tauri/src/cleanup.rs` | Rules, modes, LLM rewrite, command mode (with tests) |
| `src-tauri/src/insert.rs` | Paste at cursor, copy selection |
| `src-tauri/src/context.rs` | Active app and browser tab title |
| `src-tauri/src/models.rs` | Speech and rewrite model catalogue and download |
| `src-tauri/src/cloud.rs` | Glosay Cloud client (WAV upload, access code) |
| `cloud/` | Glosay Cloud server (Vercel, Frankfurt → Mistral) |
| `src-tauri/src/engine.rs` | Built-in AI engine (llama-server sidecar) lifecycle |
| `scripts/build-llama-server.*` | Build the engine binary for the current platform |
| `src-tauri/src/store.rs` | Settings, modes, dictionary, history (JSON in the app data folder) |
| `src/main.ts` | Main window: Start, Historia, Słownik, Tryby, Ustawienia, onboarding |
| `src/pill.ts`, `pill.html` | The floating mic pill |
| `src/i18n.ts` | All UI text in Polish and English |

Design system: https://claude.ai/artifact/Xx9DQhDjW44tgiCUDzBHnt · Screens: https://claude.ai/artifact/V4C82qksao9MQoDbRPon9w

## Status and next steps

This is the first version. It was written without a local compile, so the first CI run may need small fixes. Planned next:

- Code signing and notarisation (Apple Developer account, Windows certificate) and auto-updates
- Parakeet v3 as an alternative speech model (faster, 25 European languages)
- Glosay Cloud (EU) for weak computers and phones
- Learning from your edits after insertion
- iOS and Android keyboards
- Encrypted sync and Teams (later, optional)
