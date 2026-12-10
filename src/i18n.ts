// Every UI string ships in Polish and English.
export type Lang = "pl" | "en";

const pl = {
  navStart: "Start", navHistory: "Historia", navDictionary: "Słownik", navModes: "Tryby", navSettings: "Ustawienia",
  onDevice: "Na urządzeniu", cloudOn: "Cloud-boost włączony",
  speech: "Mowa", rewrite: "Redakcja", rewriteOff: "reguły offline", sentToday: "Wysłano", bytes: "bajtów",
  hello: "Dzień dobry",
  holdHint: "Przytrzymaj {key} w dowolnej aplikacji i mów: w Wiadomościach, Messengerze, WhatsAppie, Slacku, mailu. Po polsku, po angielsku albo w obu naraz.",
  commandHint: "Zaznacz tekst, przytrzymaj {key} i powiedz, co zmienić („skróć to”, „przetłumacz na angielski”).",
  langBoth: "PL + EN", langPl: "PL", langEn: "EN",
  statWords: "Podyktowane słowa", statWordsSub: "w tym tygodniu",
  statSaved: "Zaoszczędzony czas", statSavedSub: "wobec pisania 40 słów/min",
  statCount: "Dyktowania", statCountSub: "w tym tygodniu",
  statPrivacy: "Prywatność", statPrivacySub: "wysłanych do internetu",
  recent: "Ostatnie dyktowania", seeAll: "Cała historia",
  emptyHistory: "Nic tu jeszcze nie ma. Przytrzymaj skrót i powiedz pierwsze zdanie.",
  compare: "Porównaj", hide: "Ukryj", copy: "Kopiuj", copied: "Skopiowano", del: "Usuń",
  youSaid: "Powiedziałeś", inserted: "Wstawiono",
  search: "Szukaj w historii", clearAll: "Wyczyść historię", confirmClear: "Usunąć całą historię? Tego nie da się cofnąć.",
  commandTag: "Polecenie", ago: "temu", now: "przed chwilą", min: "min", h: "h", d: "dni",
  words: "słów",
  dictTitle: "Słownik",
  dictLead: "Imiona, nazwy i żargon, których Głos ma się nauczyć. Zamiany działają też z polskimi końcówkami (Kowalczyk → Kowalczyka). Słowa zostają na tym komputerze.",
  kindWord: "Słowo", kindReplace: "Zamiana", kindSnippet: "Fragment",
  kindWordHelp: "Nazwa lub termin do rozpoznawania, np. Bielik, Kubernetes",
  kindReplaceHelp: "Gdy usłyszysz „Z”, wpisz „Na”, np. pi ar → PR",
  kindSnippetHelp: "Powiedz wyzwalacz, a Głos wstawi cały tekst, np. „mój adres”",
  from: "Słowo / wyzwalacz", to: "Wstaw zamiast", add: "Dodaj", type: "Typ", uses: "Użycia",
  dictEmpty: "Słownik jest pusty. Dodaj pierwsze imię lub nazwę.",
  modesTitle: "Tryby", modesLead: "Głos sam wybiera tryb według aplikacji, w której piszesz. Czat dla komunikatorów, e-mail dla poczty.",
  newMode: "Nowy tryb", resetModes: "Przywróć domyślne", modeName: "Nazwa", modeApps: "Włącza się w (fragmenty nazw aplikacji lub tytułu karty, po przecinku)",
  formality: "Forma", formal: "Pan / Pani", informal: "Na ty", keep: "Jak mówię", shorten: "Skracaj tekst",
  modePrompt: "Twoje zasady dla tego trybu", save: "Zapisz", saved: "Zapisano", deleteMode: "Usuń tryb",
  modesNeedLlm: "Style trybów działają, gdy włączysz model redakcji w Ustawieniach. Bez niego działa szybkie czyszczenie offline.",
  settingsTitle: "Ustawienia",
  sGeneral: "Ogólne", uiLang: "Język aplikacji", dictLang: "Język dyktowania",
  sShortcuts: "Skróty", scDictate: "Dyktowanie (przytrzymaj)", scCommand: "Polecenie na zaznaczonym tekście (przytrzymaj)", scCompare: "Pokaż, co zmienił Głos",
  record: "Nagraj skrót", pressKeys: "Naciśnij kombinację…", scError: "Nie udało się ustawić skrótu: ",
  sSpeech: "Model mowy", download: "Pobierz", downloading: "Pobieranie…", use: "Używaj", active: "Używany", mb: "MB",
  needModel: "Najpierw pobierz model mowy. To jednorazowe; potem Głos działa bez internetu.",
  sRewrite: "Redakcja tekstu (AI)",
  rewriteLead: "Model językowy porządkuje tekst, dobiera styl do trybu i obsługuje polecenia.",
  rewriteOn: "Używaj modelu redakcji", endpoint: "Adres (zgodny z OpenAI)", model: "Model", apiKey: "Klucz API (tylko dla chmury)",
  test: "Sprawdź", testing: "Sprawdzam…", testOk: "Działa. Wynik testu:", testFail: "Nie działa: ",
  ollamaTip: "Przykład dla Ollama: ollama pull SpeakLeash/bielik-4.5b-v3.0-instruct:Q8_0, adres http://127.0.0.1:11434/v1.",
  providerBuiltin: "Wbudowany (Bielik)", providerCustom: "Własny serwer",
  builtinLead: "Głos ma wbudowany silnik AI. Pobierz polski model Bielik i gotowe: nic nie trzeba instalować, wszystko działa na tym komputerze.",
  customLead: "Dla zaawansowanych: dowolny serwer zgodny z OpenAI, np. Ollama lub LM Studio.",
  engineRunning: "Silnik działa", engineIdle: "Silnik uruchomi się po pobraniu modelu",
  obRewrite: "Model redakcji (zalecany)", obRewriteLead: "Porządkuje interpunkcję, styl i poprawki w zdaniu. Możesz pobrać go teraz albo później w Ustawieniach.",
  cloudBoost: "Cloud-boost: pozwól na model w chmurze",
  cloudBoostHelp: "Domyślnie wyłączone. Gdy włączysz i podasz adres poza tym komputerem, tekst (nie nagranie) zostanie wysłany do redakcji. Pigułka pokaże wtedy „Chmura”.",
  sOther: "Inne", fillers: "Usuwaj „yyy”, „eee” i podobne", autostart: "Uruchamiaj Głos przy logowaniu",
  sPrivacy: "Prywatność i dane", privacyLead: "Nagrania są usuwane zaraz po wstawieniu tekstu. Historia, słownik i ustawienia leżą tylko w tym folderze:",
  openFolder: "Otwórz folder", wipe: "Usuń wszystkie dane", confirmWipe: "Usunąć historię, słownik, tryby i ustawienia? Modele zostaną.",
  sentEver: "Wysłano do internetu od instalacji:",
  testArea: "Pole testowe: kliknij tutaj, przytrzymaj skrót i mów",
  obWelcome: "Mów. Głos pisze.",
  obWelcomeLead: "Przytrzymaj skrót, powiedz, co chcesz napisać, a czysty tekst pojawi się w dowolnej aplikacji: w Wiadomościach, Messengerze, WhatsAppie, Slacku czy mailu. Wszystko dzieje się na tym komputerze.",
  obLangQ: "W jakich językach mówisz?", obBoth: "Polski i angielski", obPl: "Polski", obEn: "English",
  obModel: "Pobierz model mowy", obModelLead: "Jednorazowo ok. {mb} MB. Potem Głos działa bez internetu.",
  obModelDone: "Model gotowy.",
  obMic: "Sprawdźmy mikrofon", obMicLead: "Kliknij i powiedz kilka słów. Głos słucha tylko, gdy trzymasz skrót.",
  obMicBtn: "Sprawdź mikrofon", obMicOk: "Słyszę Cię.", obMicQuiet: "Bardzo cicho. Sprawdź, czy wybrany jest właściwy mikrofon.", obMicErr: "Brak dostępu do mikrofonu: ",
  obMacPerms: "Na Macu zezwól też w Ustawieniach systemowych → Prywatność i ochrona → Dostępność, żeby Głos mógł wstawiać tekst.",
  obTry: "Spróbuj teraz", obTryLead: "Kliknij w pole, przytrzymaj {key} i powiedz: „Cześć, testuję Głos, czy wszystko działa?”",
  obPrivacy: "Twoje słowa zostają u Ciebie",
  obP1: "Rozpoznawanie mowy działa bez internetu.",
  obP2: "Bez zrzutów ekranu. Głos widzi tylko nazwę aplikacji (i tytuł karty przeglądarki), żeby dobrać tryb.",
  obP3: "Bez konta. Historia i słownik są tylko na tym komputerze.",
  next: "Dalej", back: "Wstecz", start: "Zaczynamy", skip: "Pomiń",
  pillHold: "Przytrzymaj {key}", pillThinking: "Porządkuję tekst", pillLoading: "Ładuję model…", pillInserted: "Wstawiono",
  pillCompare: "porównaj", pillEmpty: "Nic nie usłyszałem", pillNoModel: "Pobierz model w Ustawieniach", pillCommand: "Polecenie",
  pillCloud: "Chmura",
};

export type Key = keyof typeof pl;

const en: Record<Key, string> = {
  navStart: "Home", navHistory: "History", navDictionary: "Dictionary", navModes: "Modes", navSettings: "Settings",
  onDevice: "On-device", cloudOn: "Cloud-boost on",
  speech: "Speech", rewrite: "Rewrite", rewriteOff: "offline rules", sentToday: "Sent", bytes: "bytes",
  hello: "Hello",
  holdHint: "Hold {key} in any app and speak: Messages, Messenger, WhatsApp, Slack, email. Polish, English or both at once.",
  commandHint: "Select text, hold {key} and say what to change (\"shorten this\", \"translate to Polish\").",
  langBoth: "PL + EN", langPl: "PL", langEn: "EN",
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
  dictLead: "Names, brands and jargon Głos should learn. Replacements also work with Polish endings (Kowalczyk → Kowalczyka). Words stay on this computer.",
  kindWord: "Word", kindReplace: "Replace", kindSnippet: "Snippet",
  kindWordHelp: "A name or term to recognise, e.g. Bielik, Kubernetes",
  kindReplaceHelp: "When you hear \"From\", write \"To\", e.g. pee are → PR",
  kindSnippetHelp: "Say the trigger and Głos inserts the whole text, e.g. \"my address\"",
  from: "Word / trigger", to: "Insert instead", add: "Add", type: "Type", uses: "Uses",
  dictEmpty: "The dictionary is empty. Add a first name or term.",
  modesTitle: "Modes", modesLead: "Głos picks a mode from the app you are typing in. Chat for messengers, email for mail.",
  newMode: "New mode", resetModes: "Restore defaults", modeName: "Name", modeApps: "Turns on in (fragments of app names or tab titles, comma separated)",
  formality: "Tone", formal: "Formal", informal: "Casual", keep: "As spoken", shorten: "Shorten text",
  modePrompt: "Your rules for this mode", save: "Save", saved: "Saved", deleteMode: "Delete mode",
  modesNeedLlm: "Mode styles apply when the rewrite model is on in Settings. Without it, fast offline clean-up runs.",
  settingsTitle: "Settings",
  sGeneral: "General", uiLang: "App language", dictLang: "Dictation language",
  sShortcuts: "Shortcuts", scDictate: "Dictate (hold)", scCommand: "Command on selected text (hold)", scCompare: "Show what Głos changed",
  record: "Record shortcut", pressKeys: "Press a combination…", scError: "Couldn't set the shortcut: ",
  sSpeech: "Speech model", download: "Download", downloading: "Downloading…", use: "Use", active: "In use", mb: "MB",
  needModel: "Download a speech model first. It's one-time; after that Głos works offline.",
  sRewrite: "Text rewrite (AI)",
  rewriteLead: "A language model tidies the text, matches each mode's style and runs commands.",
  rewriteOn: "Use the rewrite model", endpoint: "Address (OpenAI-compatible)", model: "Model", apiKey: "API key (cloud only)",
  test: "Test", testing: "Testing…", testOk: "Works. Test result:", testFail: "Not working: ",
  ollamaTip: "Example for Ollama: ollama pull SpeakLeash/bielik-4.5b-v3.0-instruct:Q8_0, address http://127.0.0.1:11434/v1.",
  providerBuiltin: "Built-in (Bielik)", providerCustom: "Your own server",
  builtinLead: "Głos has a built-in AI engine. Download the Polish Bielik model and you're done: nothing to install, everything runs on this computer.",
  customLead: "For advanced users: any OpenAI-compatible server, e.g. Ollama or LM Studio.",
  engineRunning: "Engine running", engineIdle: "The engine starts once a model is downloaded",
  obRewrite: "Rewrite model (recommended)", obRewriteLead: "Fixes punctuation, style and mid-sentence corrections. Download it now or later in Settings.",
  cloudBoost: "Cloud-boost: allow a cloud model",
  cloudBoostHelp: "Off by default. When on and the address is outside this computer, text (never audio) is sent for rewriting. The pill then shows \"Cloud\".",
  sOther: "Other", fillers: "Remove \"um\", \"uh\", \"yyy\" and similar", autostart: "Start Głos at login",
  sPrivacy: "Privacy and data", privacyLead: "Recordings are deleted right after the text is inserted. History, dictionary and settings live only in this folder:",
  openFolder: "Open folder", wipe: "Delete all data", confirmWipe: "Delete history, dictionary, modes and settings? Models stay.",
  sentEver: "Sent to the internet since install:",
  testArea: "Test field: click here, hold the shortcut and speak",
  obWelcome: "Speak. Głos writes.",
  obWelcomeLead: "Hold a shortcut, say what you want to write, and clean text appears in any app: Messages, Messenger, WhatsApp, Slack or email. Everything happens on this computer.",
  obLangQ: "Which languages do you speak?", obBoth: "Polish and English", obPl: "Polski", obEn: "English",
  obModel: "Download the speech model", obModelLead: "One-time, about {mb} MB. After that Głos works offline.",
  obModelDone: "Model ready.",
  obMic: "Let's check the microphone", obMicLead: "Click and say a few words. Głos only listens while you hold the shortcut.",
  obMicBtn: "Check microphone", obMicOk: "I can hear you.", obMicQuiet: "Very quiet. Check that the right microphone is selected.", obMicErr: "No microphone access: ",
  obMacPerms: "On a Mac, also allow Głos in System Settings → Privacy & Security → Accessibility so it can insert text.",
  obTry: "Try it now", obTryLead: "Click the field, hold {key} and say: \"Hi, I'm testing Głos, does it work?\"",
  obPrivacy: "Your words stay with you",
  obP1: "Speech recognition works offline.",
  obP2: "No screenshots. Głos only sees the app name (and the browser tab title) to pick a mode.",
  obP3: "No account. History and dictionary live only on this computer.",
  next: "Next", back: "Back", start: "Let's go", skip: "Skip",
  pillHold: "Hold {key}", pillThinking: "Tidying up", pillLoading: "Loading model…", pillInserted: "Inserted",
  pillCompare: "compare", pillEmpty: "Didn't catch that", pillNoModel: "Download a model in Settings", pillCommand: "Command",
  pillCloud: "Cloud",
};

const tables: Record<Lang, Record<Key, string>> = { pl, en };

let current: Lang = "pl";
export function setLang(l: string) { current = l === "en" ? "en" : "pl"; }
export function lang(): Lang { return current; }
export function t(k: Key, vars: Record<string, string | number> = {}): string {
  let s = tables[current][k] ?? k;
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
