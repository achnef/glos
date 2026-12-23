//! Local persistence. Everything lives in the app data folder as JSON.
//! Nothing here ever leaves the computer.

use serde::{de::DeserializeOwned, Deserialize, Serialize};
use std::fs;
use std::path::{Path, PathBuf};

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(default)]
pub struct Settings {
    /// UI language: "pl", "en", "uk", "cs", "sk", "de", "es", "fr", "it", "pt" or "nl".
    pub ui_language: String,
    /// Dictation language: "auto" (learns the main language) or one language code to force it.
    pub language: String,
    /// The languages the person speaks, in order of preference.
    pub spoken_languages: Vec<String>,
    /// Languages of the last dictations, so "auto" learns the main one.
    pub recent_languages: Vec<String>,
    /// Hold to dictate.
    pub hotkey: String,
    /// Hold, speak an instruction, release: rewrites the selected text.
    pub command_hotkey: String,
    /// Opens the compare view for the last dictation.
    pub compare_hotkey: String,
    /// "cloud": Glosay Cloud (EU, Mistral), nothing to download. "private": everything on this computer.
    pub engine: String,
    /// Glosay Cloud address, e.g. https://glosay.app/v1
    pub cloud_url: String,
    /// Access code for Glosay Cloud (beta). Later replaced by a signed-in account.
    pub cloud_code: String,
    /// Speech model id for private mode (see models.rs).
    pub speech_model: String,
    /// Use an AI model for the rewrite step (punctuation, styles, command mode).
    pub llm_enabled: bool,
    /// "builtin": the engine shipped inside Glosay (no install). "custom": an OpenAI-compatible server
    /// such as Ollama or LM Studio, configured below.
    pub rewrite_provider: String,
    /// Built-in rewrite model id (see models.rs).
    pub rewrite_model: String,
    /// OpenAI-compatible base URL, e.g. http://127.0.0.1:11434/v1 (Ollama).
    pub llm_endpoint: String,
    pub llm_model: String,
    pub llm_api_key: String,
    /// Allow a non-local LLM endpoint. Off by default: nothing leaves the device.
    pub cloud_boost: bool,
    pub remove_fillers: bool,
    pub autostart: bool,
    pub play_sounds: bool,
    pub onboarded: bool,
    /// Bytes sent to non-local endpoints, ever. Shown on the privacy card.
    pub bytes_sent: u64,
}

/// Default server until 23 Dec 2026. Computers that saved it move to the new one.
const OLD_CLOUD_URL: &str = "https://glos-topaz.vercel.app/v1";
const CLOUD_URL: &str = "https://glosay.app/v1";

impl Default for Settings {
    fn default() -> Self {
        Self {
            ui_language: "pl".into(),
            language: "auto".into(),
            spoken_languages: vec!["pl".into(), "en".into()],
            recent_languages: vec![],
            hotkey: "CommandOrControl+Shift+Space".into(),
            command_hotkey: "CommandOrControl+Shift+K".into(),
            compare_hotkey: "Alt+Shift+Space".into(),
            engine: "cloud".into(),
            cloud_url: CLOUD_URL.into(),
            cloud_code: String::new(),
            speech_model: "large-v3-turbo-q5".into(),
            llm_enabled: true,
            rewrite_provider: "builtin".into(),
            rewrite_model: "bielik-1.5b".into(),
            llm_endpoint: "http://127.0.0.1:11434/v1".into(),
            llm_model: "SpeakLeash/bielik-4.5b-v3.0-instruct:Q8_0".into(),
            llm_api_key: String::new(),
            cloud_boost: false,
            remove_fillers: true,
            autostart: false,
            play_sounds: false,
            onboarded: false,
            bytes_sent: 0,
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Mode {
    pub id: String,
    pub name: String,
    /// Lower-case fragments of app names that switch this mode on.
    pub apps: Vec<String>,
    /// Extra instructions for the rewrite model.
    pub prompt: String,
    /// "formal", "informal" or "keep".
    pub formality: String,
    pub shorten: bool,
    pub builtin: bool,
}

pub fn default_modes() -> Vec<Mode> {
    let m = |id: &str, name: &str, apps: &[&str], prompt: &str, formality: &str| Mode {
        id: id.into(),
        name: name.into(),
        apps: apps.iter().map(|s| s.to_string()).collect(),
        prompt: prompt.into(),
        formality: formality.into(),
        shorten: false,
        builtin: true,
    };
    vec![
        m("default", "Domyślny / Default", &[], "Fix punctuation and remove fillers. Change nothing else.", "keep"),
        m("email", "E-mail", &["mail", "outlook", "gmail", "thunderbird", "spark"],
          "Format as an email: greeting on its own line, short paragraphs, sign-off on its own line if spoken. Polish: use 'Dzień dobry' rather than 'Witam'.", "formal"),
        m("chat", "Czat / Chat", &["messages", "wiadomości", "messenger", "whatsapp", "telegram", "signal", "viber", "slack", "teams", "discord", "instagram"],
          "Casual chat message. Short. No greeting or sign-off unless spoken. No trailing period on one-line messages.", "informal"),
        m("notes", "Notatki / Notes", &["notion", "obsidian", "notes", "notatki", "onenote", "bear", "evernote"],
          "Turn into tidy notes: bullet points for lists, short headings if the speaker names sections.", "keep"),
        m("code", "Kod / Code", &["code", "cursor", "windsurf", "xcode", "intellij", "pycharm", "webstorm", "terminal", "iterm", "warp", "powershell"],
          "Developer context. Keep identifiers, file names, CLI commands and English technical terms exact. Spoken 'camel case X Y' becomes camelCase, 'snake case' becomes snake_case.", "keep"),
        m("prompt", "Prompt dla AI / AI prompt", &["claude", "chatgpt", "gemini", "perplexity"],
          "This is a prompt for an AI assistant. Make it clear and well structured, but keep every detail; do not shorten.", "keep"),
    ]
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct DictEntry {
    /// "word": a name or term to recognise; "replace": from -> to; "snippet": trigger -> text block.
    pub kind: String,
    pub from: String,
    pub to: String,
    #[serde(default)]
    pub uses: u32,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct HistoryItem {
    pub id: u64,
    pub ts: u64,
    pub app: String,
    pub mode: String,
    pub language: String,
    pub raw: String,
    pub cleaned: String,
    pub words: usize,
    pub audio_ms: u64,
    pub processing_ms: u64,
    pub llm_used: bool,
    pub cloud_used: bool,
    pub command: bool,
}

/// A Scratchpad note. `updated` is seconds since 1970 (same as the phones); deleted notes stay as
/// markers so a deletion reaches every device.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
#[serde(default)]
pub struct Note {
    pub id: String,
    pub text: String,
    pub updated: f64,
    pub deleted: bool,
}

impl Default for Note {
    fn default() -> Self {
        Self { id: String::new(), text: String::new(), updated: 0.0, deleted: false }
    }
}

/// For each note the latest edit wins. Returns (all notes newest first, local notes the other side lacks or has older).
pub fn merge_notes(local: &[Note], remote: &[Note]) -> (Vec<Note>, Vec<Note>) {
    let mut by_id: std::collections::HashMap<String, Note> = std::collections::HashMap::new();
    for n in remote {
        if by_id.get(&n.id).map(|o| o.updated >= n.updated).unwrap_or(false) {
            continue;
        }
        by_id.insert(n.id.clone(), n.clone());
    }
    let remote_by_id = by_id.clone();
    let mut push = Vec::new();
    for n in local {
        if remote_by_id.get(&n.id).map(|r| r.updated >= n.updated).unwrap_or(false) {
            continue;
        }
        by_id.insert(n.id.clone(), n.clone());
        push.push(n.clone());
    }
    let mut all: Vec<Note> = by_id.into_values().collect();
    all.sort_by(|a, b| b.updated.partial_cmp(&a.updated).unwrap_or(std::cmp::Ordering::Equal));
    (all, push)
}

pub struct Store {
    dir: PathBuf,
}

impl Store {
    pub fn new(dir: PathBuf) -> Self {
        let _ = fs::create_dir_all(&dir);
        let _ = fs::create_dir_all(dir.join("models"));
        Self { dir }
    }

    pub fn dir(&self) -> &Path {
        &self.dir
    }

    pub fn models_dir(&self) -> PathBuf {
        self.dir.join("models")
    }

    pub fn load<T: DeserializeOwned>(&self, name: &str) -> Option<T> {
        let text = fs::read_to_string(self.dir.join(name)).ok()?;
        serde_json::from_str(&text).ok()
    }

    pub fn save<T: Serialize>(&self, name: &str, value: &T) {
        let path = self.dir.join(name);
        let tmp = self.dir.join(format!("{name}.tmp"));
        if let Ok(text) = serde_json::to_string_pretty(value) {
            if fs::write(&tmp, text).is_ok() {
                let _ = fs::rename(&tmp, &path);
            }
        }
    }

    pub fn settings(&self) -> Settings {
        let mut s: Settings = self.load("settings.json").unwrap_or_default();
        if s.cloud_url.trim().trim_end_matches('/') == OLD_CLOUD_URL {
            s.cloud_url = CLOUD_URL.into();
        }
        s
    }
    pub fn save_settings(&self, s: &Settings) {
        self.save("settings.json", s)
    }

    pub fn modes(&self) -> Vec<Mode> {
        self.load("modes.json").unwrap_or_else(default_modes)
    }
    pub fn save_modes(&self, m: &[Mode]) {
        self.save("modes.json", &m)
    }

    pub fn dictionary(&self) -> Vec<DictEntry> {
        self.load("dictionary.json").unwrap_or_default()
    }
    pub fn save_dictionary(&self, d: &[DictEntry]) {
        self.save("dictionary.json", &d)
    }

    pub fn history(&self) -> Vec<HistoryItem> {
        self.load("history.json").unwrap_or_default()
    }
    pub fn push_history(&self, item: HistoryItem) {
        let mut h = self.history();
        h.insert(0, item);
        h.truncate(2000);
        self.save("history.json", &h);
    }
    pub fn save_history(&self, h: &[HistoryItem]) {
        self.save("history.json", &h)
    }

    /// Deletes history, dictionary, modes and settings. Models stay.
    /// Every note including deletion markers (for sync).
    pub fn all_notes(&self) -> Vec<Note> {
        self.load("notes.json").unwrap_or_default()
    }

    pub fn save_notes(&self, notes: &[Note]) {
        self.save("notes.json", &notes.to_vec());
    }

    pub fn wipe(&self) {
        for f in [
            "history.json",
            "dictionary.json",
            "modes.json",
            "settings.json",
        ] {
            let _ = fs::remove_file(self.dir.join(f));
        }
    }
}

#[cfg(test)]
mod address_tests {
    use super::*;

    #[test]
    fn old_default_address_moves_and_own_server_stays() {
        let dir = std::env::temp_dir().join(format!("glos-address-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let store = Store { dir: dir.clone() };
        for (saved, used) in [(OLD_CLOUD_URL, CLOUD_URL), ("https://my.server/v1", "https://my.server/v1")] {
            store.save_settings(&Settings { cloud_url: saved.into(), ..Default::default() });
            assert_eq!(store.settings().cloud_url, used);
        }
        let _ = fs::remove_dir_all(dir);
    }
}

#[cfg(test)]
mod note_tests {
    use super::*;

    fn n(id: &str, text: &str, updated: f64, deleted: bool) -> Note {
        Note { id: id.into(), text: text.into(), updated, deleted }
    }

    #[test]
    fn latest_edit_wins() {
        let local = vec![n("a", "new", 20.0, false), n("b", "only here", 5.0, false)];
        let remote = vec![n("a", "old", 10.0, false), n("c", "from phone", 7.0, false)];
        let (all, push) = merge_notes(&local, &remote);
        assert_eq!(all.len(), 3);
        assert_eq!(all.iter().find(|x| x.id == "a").unwrap().text, "new");
        let mut ids: Vec<_> = push.iter().map(|x| x.id.as_str()).collect();
        ids.sort();
        assert_eq!(ids, vec!["a", "b"]);
    }

    #[test]
    fn remote_deletion_wins() {
        let (all, push) = merge_notes(&[n("a", "x", 10.0, false)], &[n("a", "", 30.0, true)]);
        assert!(all[0].deleted);
        assert!(push.is_empty());
    }
}
