# Releasing Glosay

One version tag builds everything:

```
git tag v0.2.0 && git push origin v0.2.0
```

| Workflow | What it makes | Where it goes |
| --- | --- | --- |
| **Build** | Windows `.exe`/`.msi`, macOS `.dmg` | GitHub Release (public, linked from the website) |
| **Android release** | Signed `.aab` and `.apk` | Google Play (internal testing) + `.apk` on the GitHub Release |
| **iOS TestFlight** | iPhone + iPad app with the Glosay keyboard | TestFlight |

**Build (Windows and Mac) also publishes by itself** on every merge to `main` that changes the desktop app:
a new public release `v<major>.<minor>.<run number>` (major and minor from `src-tauri/tauri.conf.json`), made the
"latest" release only after both installers have uploaded. Direct links that always download the newest installer:
`https://github.com/achnef/glos/releases/latest/download/Glosay-Windows.exe` (or `Glosay-Windows.msi`, `Glosay-Mac.dmg`),
and for Android `https://github.com/achnef/glos/releases/download/android-latest/Glosay-Android.apk`.

**Android release also runs by itself** on every merge to `main` that changes `mobile/android/` (signed `.apk` in the run's artifacts; Google Play internal testing once `PLAY_SERVICE_ACCOUNT_JSON` is set).

**iOS TestFlight also runs by itself** on every merge to `main` that changes `mobile/ios/`, using the version in `mobile/ios/project.yml` and a new build number each time.

Each workflow can also be started by hand: GitHub → Actions → pick it → **Run workflow**.
Phones, tablets (Android tablets, foldables, iPad) and computers are all covered by these three.

All secrets go to GitHub → **Settings → Secrets and variables → Actions → New repository secret**.
Never paste them into chat or commit them.

---

## 1. Android → Google Play (internal testing)

**Upload key** (one time, on your computer with Java installed, or Android Studio → Build → Generate Signed Bundle):

```
keytool -genkeypair -v -keystore upload.jks -alias upload -keyalg RSA -keysize 4096 -validity 10000
```

Keep `upload.jks` and its password safe (a password manager). Google Play keeps the real app-signing key,
so a lost upload key can be reset through Play support.

Secrets:

| Name | Value |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | the file encoded: `base64 -w0 upload.jks` (macOS: `base64 -i upload.jks`) |
| `ANDROID_KEYSTORE_PASSWORD` | the keystore password |

**Play Console** (play.google.com/console, $25 account):

1. **Create app** → name *Glosay*, app, free.
2. Run **Android release** once by hand, download `Glosay-Android.aab` from the run's artifacts,
   then **Testing → Internal testing → Create new release** and upload it by hand. (Google requires the
   very first upload to be manual.)
3. Fill in **App content**: privacy policy URL, data safety (audio sent to EU servers for transcription,
   not stored), and the **Accessibility API declaration** (explain the bubble: it inserts dictated text into
   the focused field; include a short screen recording).
4. **Testing → Internal testing → Testers**: add up to 100 emails and share the opt-in link.
5. For automatic uploads: Google Cloud → create a **service account**, give it access in Play Console
   (**Users and permissions → Invite** → Release manager), create a JSON key, and add it as the
   `PLAY_SERVICE_ACCOUNT_JSON` secret. From then on every tag uploads to internal testing by itself.

## 2. iPhone and iPad → TestFlight

In **developer.apple.com** (Certificates, Identifiers & Profiles):

1. **Identifiers → App Groups → +** → `group.app.glos`.
2. **Identifiers → App IDs → +** → `app.glos` (enable *App Groups*, tick `group.app.glos`) and
   `app.glos.keyboard` and `app.glos.share` (the "Transcribe with Glosay" share extension), both with the same App Group.

In **appstoreconnect.apple.com**:

3. **Apps → + → New App** → iOS, name *Glosay* (in Polish: *Głosay*), bundle ID `app.glos`, SKU `glos`.
4. **Users and Access → Integrations → App Store Connect API → +** → role *App Manager*.
   Download the `.p8` key (only once!) and note the **Key ID** and **Issuer ID**.

Secrets:

| Name | Value |
| --- | --- |
| `ASC_KEY_ID` | Key ID |
| `ASC_ISSUER_ID` | Issuer ID |
| `ASC_KEY_P8` | the whole text of the `.p8` file |
| `APPLE_TEAM_ID` | 10-character Team ID (developer.apple.com → Membership) |

Then run **iOS TestFlight**. After about 15 minutes the build appears in App Store Connect → TestFlight:

- **Internal testers** (your team, up to 100): available right away.
- **External testers** (up to 10,000, public link): first build needs a short Beta App Review.

## 3. Mac and Windows

The desktop apps are published on every tag to the GitHub Release; the website's download links point there.

**Mac signing and notarization** (removes the "unidentified developer" warning; uses the same Apple account):

1. Xcode → Settings → Accounts → Manage Certificates → **+ Developer ID Application**.
2. Keychain Access → export that certificate as `.p12` with a password.
3. appleid.apple.com → **App-specific passwords** → create one for notarization.

| Name | Value |
| --- | --- |
| `APPLE_CERTIFICATE` | `base64 -i cert.p12` |
| `APPLE_CERTIFICATE_PASSWORD` | the `.p12` password |
| `APPLE_SIGNING_IDENTITY` | e.g. `Developer ID Application: Your Name (TEAMID)` |
| `APPLE_ID` | your Apple ID email |
| `APPLE_PASSWORD` | the app-specific password |
| `APPLE_TEAM_ID` | Team ID (same as above) |

Without these the Mac app is still built, just unsigned.

**Windows signing** is optional for the beta (testers click *More info → Run anyway*). Before launch,
Microsoft **Azure Trusted Signing** (about $10/month) removes the SmartScreen warning.
