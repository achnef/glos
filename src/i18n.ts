// Every UI string ships in Polish and English here; the other languages come from locales.ts
// (generated from i18n/strings.json by scripts/i18n.mjs), with English for anything missing.
import { locales } from "./locales";

export type Lang = "pl" | "en" | "uk" | "cs" | "sk" | "de" | "es" | "fr" | "it" | "pt" | "nl";

/** App languages with their own names, for the language picker. */
export const UI_LANGS: [Lang, string][] = [
  ["pl", "Polski"], ["en", "English"], ["uk", "Українська"], ["cs", "Čeština"], ["sk", "Slovenčina"], ["de", "Deutsch"],
  ["es", "Español"], ["fr", "Français"], ["it", "Italiano"], ["pt", "Português"], ["nl", "Nederlands"],
];

const pl = {
  appName: "Głosay",
  accTitle: "Konto Głosay", accLead: "Jedno konto na komputerze, telefonie i w przeglądarce. Słownik synchronizuje się sam.",
  accWeb: "Zaloguj się w przeglądarce", accGoogle: "Google", accApple: "Apple", accOr: "albo e-mailem",
  accEmail: "E-mail", accPassword: "Hasło (min. 8 znaków)", accSignIn: "Zaloguj się", accSignUp: "Utwórz konto",
  accSendCode: "Wyślij link e-mail", accCode: "Kod z e-maila", accVerify: "Zaloguj kodem",
  accSignedIn: "Zalogowano jako", accSync: "Synchronizuj", accSyncing: "Synchronizuję…", accSynced: "Zsynchronizowano.", accOut: "Wyloguj", accManage: "Plan i konto w przeglądarce",
  accWaiting: "Dokończ logowanie w przeglądarce…", accWrong: "Nieprawidłowy e-mail lub hasło.", accExists: "Konto z tym e-mailem już istnieje. Zaloguj się.",
  accConfirm: "Sprawdź e-mail i kliknij link, aby potwierdzić konto. Potem zaloguj się.", accBadCode: "Link wygasł. Wyślij nowy.", accCodeSent: "Wysłaliśmy link. Kliknij go w e-mailu (na dowolnym urządzeniu), a Głosay zaloguje Cię sam.",
  accOff: "Konta nie są jeszcze włączone na serwerze.", accFail: "Nie udało się. Sprawdź połączenie i spróbuj ponownie.", accTimeout: "Logowanie w przeglądarce nie zostało dokończone.",
  accBeta: "Masz kod bety? Możesz go wpisać zamiast logowania.",
  needAccount: "Zaloguj się do Głosay Cloud w Ustawieniach albo przełącz na tryb prywatny.",
  navNotes: "Notatki", notesTitle: "Notatki", notesNew: "Nowa notatka", notesEmpty: "Nie masz jeszcze notatek", notesEmptyLead: "Zapisz myśl, listę albo szkic maila. Notatki synchronizują się z telefonem.",
  notesBack: "Notatki", notesHint: "Przytrzymaj {key} i mów, a tekst trafi prosto do notatki.", notesPlaceholder: "Pisz albo przytrzymaj skrót i mów…",
  notesTidy: "Uporządkuj", notesBullets: "Lista punktów", notesSummary: "Streść", notesTranslate: "PL ↔ EN", notesEmail: "Zrób e-mail",
  notesWorking: "Pracuję…", notesUndo: "Cofnij AI", notesCopy: "Kopiuj", notesDelete: "Usuń", notesFail: "Nie udało się. Zaloguj się do Głosay Cloud i spróbuj ponownie.",
  navStart: "Start", navHistory: "Historia", navDictionary: "Słownik", navModes: "Tryby", navSettings: "Ustawienia",
  onDevice: "Na urządzeniu", cloudOn: "Cloud-boost włączony",
  speech: "Mowa", rewrite: "Redakcja", rewriteOff: "reguły offline", sentToday: "Wysłano", bytes: "bajtów",
  hello: "Dzień dobry",
  holdHint: "Przytrzymaj {key} w dowolnej aplikacji i mów: w Wiadomościach, Messengerze, WhatsAppie, Slacku, mailu. Po polsku, po angielsku albo w obu naraz.",
  commandHint: "Zaznacz tekst, przytrzymaj {key} i powiedz, co zmienić („skróć to”, „przetłumacz na angielski”).",
  langBoth: "Auto", langPl: "PL", langEn: "EN", spokenLangs: "Języki, którymi mówisz", recognition: "Rozpoznawanie", recAuto: "Automatycznie",
  statWords: "Podyktowane słowa", statWordsSub: "w tym tygodniu",
  statSaved: "Zaoszczędzony czas", statSavedSub: "wobec pisania 40 słów/min",
  statCount: "Dyktowania", statCountSub: "w tym tygodniu",
  statPrivacy: "Prywatność", statPrivacySub: "wysłanych do internetu",
  recent: "Ostatnie dyktowania", seeAll: "Cała historia",
  emptyHistory: "Nic tu jeszcze nie ma. Przytrzymaj skrót i powiedz pierwsze zdanie.",
  compare: "Porównaj", hide: "Ukryj", copy: "Kopiuj", copied: "Skopiowano", del: "Usuń",
  youSaid: "Twoje słowa", inserted: "Wstawiono",
  search: "Szukaj w historii", clearAll: "Wyczyść historię", confirmClear: "Usunąć całą historię? Tego nie da się cofnąć.",
  commandTag: "Polecenie", ago: "temu", now: "przed chwilą", min: "min", h: "h", d: "dni",
  words: "słów",
  dictTitle: "Słownik",
  dictLead: "Imiona, nazwy i żargon, których Głosay ma się nauczyć. Zamiany działają też z polskimi końcówkami (Kowalczyk → Kowalczyka). Słowa zostają na tym komputerze.",
  kindWord: "Słowo", kindReplace: "Zamiana", kindSnippet: "Fragment",
  kindWordHelp: "Nazwa lub termin do rozpoznawania, np. Bielik, Kubernetes",
  kindReplaceHelp: "Gdy usłyszysz „Z”, wpisz „Na”, np. pi ar → PR",
  kindSnippetHelp: "Powiedz wyzwalacz, a Głosay wstawi cały tekst, np. „mój adres”",
  from: "Słowo / wyzwalacz", to: "Wstaw zamiast", add: "Dodaj", type: "Typ", uses: "Użycia",
  dictEmpty: "Słownik jest pusty. Dodaj pierwsze imię lub nazwę.",
  modesTitle: "Tryby", modesLead: "Głosay sam wybiera tryb według aplikacji, w której piszesz. Czat dla komunikatorów, e-mail dla poczty.",
  newMode: "Nowy tryb", resetModes: "Przywróć domyślne", modeName: "Nazwa", modeApps: "Włącza się w (fragmenty nazw aplikacji lub tytułu karty, po przecinku)",
  formality: "Forma", formal: "Pan / Pani", informal: "Na ty", keep: "Jak mówię", shorten: "Skracaj tekst",
  modePrompt: "Twoje zasady dla tego trybu", save: "Zapisz", saved: "Zapisano", deleteMode: "Usuń tryb",
  modesNeedLlm: "Style trybów działają, gdy włączysz model redakcji w Ustawieniach. Bez niego działa szybkie czyszczenie offline.",
  settingsTitle: "Ustawienia",
  sGeneral: "Ogólne", uiLang: "Język aplikacji", dictLang: "Język dyktowania",
  sShortcuts: "Skróty", scDictate: "Dyktowanie (przytrzymaj)", scCommand: "Polecenie na zaznaczonym tekście (przytrzymaj)", scCompare: "Pokaż, co zmienił Głosay",
  record: "Nagraj skrót", pressKeys: "Naciśnij kombinację…", scError: "Nie udało się ustawić skrótu: ",
  sSpeech: "Model mowy", download: "Pobierz", downloading: "Pobieranie…", use: "Używaj", active: "Używany", mb: "MB",
  needModel: "Najpierw pobierz model mowy. To jednorazowe; potem Głosay działa bez internetu.",
  sRewrite: "Redakcja tekstu (AI)",
  rewriteLead: "Model językowy porządkuje tekst, dobiera styl do trybu i obsługuje polecenia.",
  rewriteOn: "Używaj modelu redakcji", endpoint: "Adres (zgodny z OpenAI)", model: "Model", apiKey: "Klucz API (tylko dla chmury)",
  test: "Sprawdź", testing: "Sprawdzam…", testOk: "Działa. Wynik testu:", testFail: "Nie działa: ",
  ollamaTip: "Przykład dla Ollama: ollama pull SpeakLeash/bielik-4.5b-v3.0-instruct:Q8_0, adres http://127.0.0.1:11434/v1.",
  providerBuiltin: "Wbudowany (Bielik)", providerCustom: "Własny serwer",
  builtinLead: "Głosay ma wbudowany silnik AI. Pobierz polski model Bielik i gotowe: nic nie trzeba instalować, wszystko działa na tym komputerze.",
  customLead: "Dla zaawansowanych: dowolny serwer zgodny z OpenAI, np. Ollama lub LM Studio.",
  engineRunning: "Silnik działa", engineIdle: "Silnik uruchomi się po pobraniu modelu",
  obRewrite: "Model redakcji (zalecany)", obRewriteLead: "Porządkuje interpunkcję, styl i poprawki w zdaniu. Możesz pobrać go teraz albo później w Ustawieniach.",
  cloudBoost: "Cloud-boost: pozwól na model w chmurze",
  cloudBoostHelp: "Domyślnie wyłączone. Gdy włączysz i podasz adres poza tym komputerem, tekst (nie nagranie) zostanie wysłany do redakcji. Pigułka pokaże wtedy „Chmura”.",
  sOther: "Inne", fillers: "Usuwaj „yyy”, „eee” i podobne", autostart: "Uruchamiaj Głosay przy logowaniu",
  sPrivacy: "Prywatność i dane", privacyLead: "Głosay nie zapisuje nagrań. Historia, słownik i ustawienia leżą w tym folderze; jeśli jesteś zalogowany, słownik, style i notatki synchronizują się też przez Głosay Cloud (UE):",
  openFolder: "Otwórz folder", wipe: "Usuń wszystkie dane", confirmWipe: "Usunąć historię, słownik, tryby i ustawienia? Modele zostaną.",
  sentEver: "Wysłano do internetu od instalacji:",
  testArea: "Pole testowe: kliknij tutaj, przytrzymaj skrót i mów",
  obWelcome: "Mów. Głosay pisze.",
  obWelcomeLead: "Przytrzymaj skrót, powiedz, co chcesz napisać, a czysty tekst pojawi się w dowolnej aplikacji: w Wiadomościach, Messengerze, WhatsAppie, Slacku czy mailu. Wszystko dzieje się na tym komputerze.",
  obLangQ: "W jakich językach mówisz?", obBoth: "Polski i angielski", obPl: "Polski", obEn: "English",
  obModel: "Pobierz model mowy", obModelLead: "Jednorazowo ok. {mb} MB. Potem Głosay działa bez internetu.",
  obModelDone: "Model gotowy.",
  obMic: "Sprawdźmy mikrofon", obMicLead: "Kliknij i powiedz kilka słów. Głosay słucha tylko, gdy trzymasz skrót.",
  obMicBtn: "Sprawdź mikrofon", obMicOk: "Słyszę Cię.", obMicQuiet: "Bardzo cicho. Sprawdź, czy wybrany jest właściwy mikrofon.", obMicErr: "Brak dostępu do mikrofonu: ",
  obMacPerms: "Na Macu zezwól też w Ustawieniach systemowych → Prywatność i ochrona → Dostępność, żeby Głosay mógł wstawiać tekst.",
  obTry: "Spróbuj teraz", obTryLead: "Kliknij w pole, przytrzymaj {key} i powiedz: „Cześć, testuję Głosay, czy wszystko działa?”",
  obPrivacy: "Twoje słowa zostają u Ciebie",
  obP1: "Rozpoznawanie mowy działa bez internetu.",
  obP2: "Bez zrzutów ekranu. Głosay widzi tylko nazwę aplikacji (i tytuł karty przeglądarki), żeby dobrać tryb.",
  obP3: "Bez konta. Historia i słownik są tylko na tym komputerze.",
  next: "Dalej", back: "Wstecz", start: "Zaczynamy", skip: "Pomiń",
  engineTitle: "Jak działa Głosay",
  engineCloud: "Głosay Cloud", engineCloudDesc: "Zero pobierania, działa od razu na każdym komputerze. Mowa i tekst są przetwarzane na serwerach w UE (Mistral) i od razu usuwane.",
  enginePrivate: "Tryb prywatny", enginePrivateDesc: "Wszystko zostaje na tym komputerze, także bez internetu. Jednorazowo pobierasz ok. 2,2 GB modeli.",
  cloudAddress: "Adres Głosay Cloud", cloudCode: "Kod dostępu", cloudTestOk: "Połączono:", cloudRewrite: "Redakcja AI w chmurze (interpunkcja, styl, polecenia)",
  needCode: "Wpisz kod dostępu do Głosay Cloud w Ustawieniach albo przełącz na tryb prywatny.",
  offlineNote: "Bez internetu Głosay użyje modeli z trybu prywatnego, jeśli są pobrane.",
  pillNoCode: "Wpisz kod w Ustawieniach",
  obEngine: "Jak ma działać Głosay?", obEngineLead: "Możesz to zmienić w każdej chwili w Ustawieniach.",
  pillHold: "Przytrzymaj {key}", pillThinking: "Porządkuję tekst", pillLoading: "Ładuję model…", pillInserted: "Wstawiono",
  pillCompare: "porównaj", pillEmpty: "Nic nie usłyszałem", pillNoModel: "Pobierz model w Ustawieniach", pillCommand: "Polecenie", pillCancelled: "Anulowano", pillEsc: "Esc", pillDone: "puść, by wstawić",
  pillCloud: "Chmura",
};

export type Key = keyof typeof pl;

const en: Record<Key, string> = {
  appName: "Glosay",
  accTitle: "Glosay account", accLead: "One account on your computer, phone and browser. Your dictionary syncs automatically.",
  accWeb: "Sign in with your browser", accGoogle: "Google", accApple: "Apple", accOr: "or with email",
  accEmail: "Email", accPassword: "Password (8+ characters)", accSignIn: "Sign in", accSignUp: "Create account",
  accSendCode: "Email me a link", accCode: "Code from the email", accVerify: "Sign in with code",
  accSignedIn: "Signed in as", accSync: "Sync now", accSyncing: "Syncing…", accSynced: "Synced.", accOut: "Sign out", accManage: "Plan and account online",
  accWaiting: "Finish signing in in your browser…", accWrong: "Wrong email or password.", accExists: "An account with this email already exists. Sign in instead.",
  accConfirm: "Check your email and click the link to confirm your account, then sign in.", accBadCode: "The link expired. Send a new one.", accCodeSent: "We sent a link. Tap it in the email (on any device) and Glosay signs you in by itself.",
  accOff: "Accounts aren't switched on on the server yet.", accFail: "That didn't work. Check your connection and try again.", accTimeout: "Signing in in the browser wasn't finished.",
  accBeta: "Have a beta code? You can enter it instead of signing in.",
  needAccount: "Sign in to Glosay Cloud in Settings, or switch to private mode.",
  navNotes: "Notes", notesTitle: "Notes", notesNew: "New note", notesEmpty: "Your notes will appear here", notesEmptyLead: "Jot down a thought, a list or an email draft. Notes sync with your phone.",
  notesBack: "Notes", notesHint: "Hold {key} and speak; the text goes straight into the note.", notesPlaceholder: "Type, or hold the shortcut and speak…",
  notesTidy: "Tidy up", notesBullets: "Bullet points", notesSummary: "Summarize", notesTranslate: "PL ↔ EN", notesEmail: "Turn into email",
  notesWorking: "Working…", notesUndo: "Undo AI", notesCopy: "Copy", notesDelete: "Delete", notesFail: "That didn’t work. Sign in to Glosay Cloud and try again.",
  navStart: "Home", navHistory: "History", navDictionary: "Dictionary", navModes: "Modes", navSettings: "Settings",
  onDevice: "On-device", cloudOn: "Cloud-boost on",
  speech: "Speech", rewrite: "Rewrite", rewriteOff: "offline rules", sentToday: "Sent", bytes: "bytes",
  hello: "Hello",
  holdHint: "Hold {key} in any app and speak: Messages, Messenger, WhatsApp, Slack, email. Polish, English or both at once.",
  commandHint: "Select text, hold {key} and say what to change (\"shorten this\", \"translate to Polish\").",
  langBoth: "Auto", langPl: "PL", langEn: "EN", spokenLangs: "Languages you speak", recognition: "Recognition", recAuto: "Automatic",
  statWords: "Words dictated", statWordsSub: "this week",
  statSaved: "Time saved", statSavedSub: "vs typing 40 words/min",
  statCount: "Dictations", statCountSub: "this week",
  statPrivacy: "Privacy", statPrivacySub: "sent to the internet",
  recent: "Recent dictations", seeAll: "All history",
  emptyHistory: "Nothing here yet. Hold the shortcut and say your first sentence.",
  compare: "Compare", hide: "Hide", copy: "Copy", copied: "Copied", del: "Delete",
  youSaid: "You said", inserted: "Inserted",
  search: "Search history", clearAll: "Clear history", confirmClear: "Delete all history? This can't be undone.",
  commandTag: "Command", ago: "ago", now: "just now", min: "min", h: "h", d: "days",
  words: "words",
  dictTitle: "Dictionary",
  dictLead: "Names, brands and jargon Glosay should learn. Replacements also work with Polish endings (Kowalczyk → Kowalczyka). Words stay on this computer.",
  kindWord: "Word", kindReplace: "Replace", kindSnippet: "Snippet",
  kindWordHelp: "A name or term to recognise, e.g. Bielik, Kubernetes",
  kindReplaceHelp: "When you hear \"From\", write \"To\", e.g. pee are → PR",
  kindSnippetHelp: "Say the trigger and Glosay inserts the whole text, e.g. \"my address\"",
  from: "Word / trigger", to: "Insert instead", add: "Add", type: "Type", uses: "Uses",
  dictEmpty: "The dictionary is empty. Add a first name or term.",
  modesTitle: "Modes", modesLead: "Glosay picks a mode from the app you are typing in. Chat for messengers, email for mail.",
  newMode: "New mode", resetModes: "Restore defaults", modeName: "Name", modeApps: "Turns on in (fragments of app names or tab titles, comma separated)",
  formality: "Tone", formal: "Formal", informal: "Casual", keep: "As spoken", shorten: "Shorten text",
  modePrompt: "Your rules for this mode", save: "Save", saved: "Saved", deleteMode: "Delete mode",
  modesNeedLlm: "Mode styles apply when the rewrite model is on in Settings. Without it, fast offline clean-up runs.",
  settingsTitle: "Settings",
  sGeneral: "General", uiLang: "App language", dictLang: "Dictation language",
  sShortcuts: "Shortcuts", scDictate: "Dictate (hold)", scCommand: "Command on selected text (hold)", scCompare: "Show what Glosay changed",
  record: "Record shortcut", pressKeys: "Press a combination…", scError: "Couldn't set the shortcut: ",
  sSpeech: "Speech model", download: "Download", downloading: "Downloading…", use: "Use", active: "In use", mb: "MB",
  needModel: "Download a speech model first. It's one-time; after that Glosay works offline.",
  sRewrite: "Text rewrite (AI)",
  rewriteLead: "A language model tidies the text, matches each mode's style and runs commands.",
  rewriteOn: "Use the rewrite model", endpoint: "Address (OpenAI-compatible)", model: "Model", apiKey: "API key (cloud only)",
  test: "Test", testing: "Testing…", testOk: "Works. Test result:", testFail: "Not working: ",
  ollamaTip: "Example for Ollama: ollama pull SpeakLeash/bielik-4.5b-v3.0-instruct:Q8_0, address http://127.0.0.1:11434/v1.",
  providerBuiltin: "Built-in (Bielik)", providerCustom: "Your own server",
  builtinLead: "Glosay has a built-in AI engine. Download the Polish Bielik model and you're done: nothing to install, everything runs on this computer.",
  customLead: "For advanced users: any OpenAI-compatible server, e.g. Ollama or LM Studio.",
  engineRunning: "Engine running", engineIdle: "The engine starts once a model is downloaded",
  obRewrite: "Rewrite model (recommended)", obRewriteLead: "Fixes punctuation, style and mid-sentence corrections. Download it now or later in Settings.",
  cloudBoost: "Cloud-boost: allow a cloud model",
  cloudBoostHelp: "Off by default. When on and the address is outside this computer, text (never audio) is sent for rewriting. The pill then shows \"Cloud\".",
  sOther: "Other", fillers: "Remove \"um\", \"uh\", \"yyy\" and similar", autostart: "Start Glosay at login",
  sPrivacy: "Privacy and data", privacyLead: "Glosay never stores recordings. History, dictionary and settings live in this folder; when you are signed in, your dictionary, styles and notes also sync through Glosay Cloud (EU):",
  openFolder: "Open folder", wipe: "Delete all data", confirmWipe: "Delete history, dictionary, modes and settings? Models stay.",
  sentEver: "Sent to the internet since install:",
  testArea: "Test field: click here, hold the shortcut and speak",
  obWelcome: "Speak. Glosay writes.",
  obWelcomeLead: "Hold a shortcut, say what you want to write, and clean text appears in any app: Messages, Messenger, WhatsApp, Slack or email. Everything happens on this computer.",
  obLangQ: "Which languages do you speak?", obBoth: "Polish and English", obPl: "Polski", obEn: "English",
  obModel: "Download the speech model", obModelLead: "One-time, about {mb} MB. After that Glosay works offline.",
  obModelDone: "Model ready.",
  obMic: "Let's check the microphone", obMicLead: "Click and say a few words. Glosay only listens while you hold the shortcut.",
  obMicBtn: "Check microphone", obMicOk: "I can hear you.", obMicQuiet: "Very quiet. Check that the right microphone is selected.", obMicErr: "No microphone access: ",
  obMacPerms: "On a Mac, also allow Glosay in System Settings → Privacy & Security → Accessibility so it can insert text.",
  obTry: "Try it now", obTryLead: "Click the field, hold {key} and say: \"Hi, I'm testing Glosay, does it work?\"",
  obPrivacy: "Your words stay with you",
  obP1: "Speech recognition works offline.",
  obP2: "No screenshots. Glosay only sees the app name (and the browser tab title) to pick a mode.",
  obP3: "No account. History and dictionary live only on this computer.",
  next: "Next", back: "Back", start: "Let's go", skip: "Skip",
  engineTitle: "How Glosay works",
  engineCloud: "Glosay Cloud", engineCloudDesc: "Nothing to download, works right away on any computer. Speech and text are processed on EU servers (Mistral) and deleted immediately.",
  enginePrivate: "Private mode", enginePrivateDesc: "Everything stays on this computer, even offline. One-time download of about 2.2 GB of models.",
  cloudAddress: "Glosay Cloud address", cloudCode: "Access code", cloudTestOk: "Connected:", cloudRewrite: "AI rewrite in the cloud (punctuation, style, commands)",
  needCode: "Enter your Glosay Cloud access code in Settings, or switch to private mode.",
  offlineNote: "Without internet, Glosay uses the private-mode models if they are downloaded.",
  pillNoCode: "Enter your code in Settings",
  obEngine: "How should Glosay work?", obEngineLead: "You can change this any time in Settings.",
  pillHold: "Hold {key}", pillThinking: "Tidying up", pillLoading: "Loading model…", pillInserted: "Inserted",
  pillCompare: "compare", pillEmpty: "Didn't catch that", pillNoModel: "Download a model in Settings", pillCommand: "Command", pillCancelled: "Cancelled", pillEsc: "Esc", pillDone: "release to insert",
  pillCloud: "Cloud",
};

const tables: Record<string, Partial<Record<Key, string>>> = { pl, en, ...locales };

let current: Lang = "pl";
export function setLang(l: string) { current = UI_LANGS.some(([c]) => c === l) ? (l as Lang) : "en"; }
export function lang(): Lang { return current; }
/** BCP 47 locale for numbers and dates. */
export function locale(): string { return current === "en" ? "en-US" : current; }
export function t(k: Key, vars: Record<string, string | number> = {}): string {
  let s = tables[current][k] ?? en[k] ?? k;
  for (const [name, v] of Object.entries(vars)) s = s.replace(`{${name}}`, String(v));
  return s;
}

/** "CommandOrControl+Shift+Space" -> ["⌘", "⇧", "Space"] on Mac, ["Ctrl", "Shift", "Space"] elsewhere. */
export function keyParts(accel: string, platform: string): string[] {
  const mac = platform === "macos";
  return accel.split("+").filter(Boolean).map((p) => {
    const k = p.trim();
    const low = k.toLowerCase();
    if (low === "commandorcontrol" || low === "cmdorctrl" || low === "cmdorcontrol") return mac ? "⌘" : "Ctrl";
    if (low === "command" || low === "cmd" || low === "super" || low === "meta") return mac ? "⌘" : "Win";
    if (low === "control" || low === "ctrl") return mac ? "⌃" : "Ctrl";
    if (low === "alt" || low === "option") return mac ? "⌥" : "Alt";
    if (low === "shift") return mac ? "⇧" : "Shift";
    if (low.startsWith("key") && k.length === 4) return k.slice(3).toUpperCase();
    if (low.startsWith("digit")) return k.slice(5);
    return k;
  });
}
