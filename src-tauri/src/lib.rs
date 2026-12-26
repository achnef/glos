//! Glosay — hold a shortcut, speak Polish and/or English, clean text lands at your cursor.
//! Everything runs on this computer unless the person turns on Cloud-boost.

mod account;
mod audio;
mod cleanup;
mod cloud;
mod context;
mod engine;
mod insert;
mod languages;
mod spoken_symbols_data;
mod models;
mod realtime;
mod store;
mod stt;

use serde::Serialize;
use serde_json::json;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
use store::{DictEntry, HistoryItem, Mode, Settings, Store};
use tauri::{
    menu::{Menu, MenuItem},
    tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent},
    AppHandle, Emitter, Manager, PhysicalPosition, RunEvent, State, WindowEvent,
};
use tauri_plugin_autostart::ManagerExt;
use tauri_plugin_global_shortcut::{GlobalShortcutExt, Shortcut, ShortcutState};

struct Session {
    command: bool,
    app: Arc<Mutex<context::ActiveApp>>,
    selection: Arc<Mutex<Option<String>>>,
    started: Instant,
    /// Streaming dictation (Glosay Cloud): audio goes to Mistral while the person speaks.
    live: Arc<Mutex<Option<Arc<realtime::Stream>>>>,
}

/// Dictated messages shorter than this skip the AI rewrite and appear at once (same as the phones).
const INSTANT_WORDS: usize = 25;

/// What the speech model is told: a forced language, or "" to let it detect (auto with several languages).
fn speech_language(s: &Settings) -> String {
    languages::for_model(&s.language, &s.spoken_languages)
}

fn escape_key() -> Option<Shortcut> {
    "Escape".parse::<Shortcut>().ok()
}

/// Esc cancels, but only while Glosay is listening, so it never takes Esc from other apps otherwise.
fn set_escape(app: &AppHandle, on: bool) {
    if let Some(esc) = escape_key() {
        let gs = app.global_shortcut();
        if on {
            let _ = gs.register(esc);
        } else {
            let _ = gs.unregister(esc);
        }
    }
}

struct Hotkeys {
    dictate: Option<Shortcut>,
    command: Option<Shortcut>,
    compare: Option<Shortcut>,
}

pub struct AppState {
    store: Store,
    settings: Mutex<Settings>,
    recorder: audio::Recorder,
    stt: Mutex<Option<stt::Stt>>,
    session: Mutex<Option<Session>>,
    hotkeys: Mutex<Hotkeys>,
    busy: Mutex<bool>,
    engine: engine::LocalEngine,
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

/// Settings with the Glosay Cloud token resolved: the account token when signed in, else the beta code.
fn with_account(store: &Store, mut s: Settings) -> Settings {
    if s.engine == "cloud" {
        s.cloud_code = account::bearer(store, &s);
    }
    s
}

/// Settings with the rewrite endpoint resolved. For the built-in engine this starts
/// llama-server (if needed) and points the rewrite step at it.
fn effective_settings(app: &AppHandle, base: &Settings) -> Settings {
    let mut s = base.clone();
    if s.engine == "cloud" {
        if s.llm_enabled && !s.cloud_code.trim().is_empty() {
            s.llm_endpoint = s.cloud_url.clone();
            s.llm_api_key = s.cloud_code.trim().to_string();
            s.llm_model = "glos-cloud".into();
            s.cloud_boost = true; // the person chose Glosay Cloud
        } else {
            s.llm_enabled = false;
        }
        return s;
    }
    if !s.llm_enabled || s.rewrite_provider != "builtin" {
        return s;
    }
    let st = app.state::<AppState>();
    let dir = st.store.models_dir();
    match models::path_for(&dir, &s.rewrite_model).filter(|p| p.exists()) {
        Some(path) => match st.engine.ensure(&path, &s.rewrite_model) {
            Ok(url) => {
                s.llm_endpoint = url;
                s.llm_model = "local".into();
                s.llm_api_key.clear();
            }
            Err(e) => {
                eprintln!("built-in engine: {e}");
                s.llm_enabled = false;
            }
        },
        None => s.llm_enabled = false,
    }
    s
}

/// Loads the rewrite model in the background so the first dictation is fast.
fn warm_engine(app: &AppHandle) {
    let app = app.clone();
    thread::spawn(move || {
        let s = app.state::<AppState>().settings.lock().unwrap().clone();
        if s.engine == "private" && s.llm_enabled && s.rewrite_provider == "builtin" {
            let _ = effective_settings(&app, &s);
            let _ = app.emit_to("main", "engine-changed", ());
        } else {
            app.state::<AppState>().engine.stop();
        }
    });
}

// ---------- pill ----------

fn pill(app: &AppHandle, state: &str, text: &str, cloud: bool) {
    let _ = app.emit_to(
        "pill",
        "pill-state",
        json!({ "state": state, "text": text, "cloud": cloud }),
    );
}

fn pill_idle_after(app: &AppHandle, ms: u64) {
    let app = app.clone();
    thread::spawn(move || {
        thread::sleep(Duration::from_millis(ms));
        let st = app.state::<AppState>();
        let recording = st.session.lock().unwrap().is_some();
        let busy = *st.busy.lock().unwrap();
        if !recording && !busy {
            pill(&app, "idle", "", false);
        }
    });
}

/// The pill window stays shown and click-through for the whole session; showing and hiding
/// it per dictation would steal keyboard focus from the app the person is typing in.
fn place_pill(app: &AppHandle) {
    let Some(win) = app.get_webview_window("pill") else {
        return;
    };
    if let Ok(Some(monitor)) = win.primary_monitor() {
        let scale = monitor.scale_factor();
        let size = monitor.size();
        let pos = monitor.position();
        let w = (460.0 * scale) as i32;
        let h = (72.0 * scale) as i32;
        let x = pos.x + (size.width as i32 - w) / 2;
        let y = pos.y + size.height as i32 - h - (72.0 * scale) as i32;
        let _ = win.set_position(PhysicalPosition::new(x, y));
    }
    let _ = win.set_ignore_cursor_events(true);
    let _ = win.set_always_on_top(true);
    let _ = win.show();
}

// ---------- dictation flow ----------

fn start_session(app: &AppHandle, command: bool) {
    let st = app.state::<AppState>();
    if st.session.lock().unwrap().is_some() || *st.busy.lock().unwrap() {
        return;
    }
    let settings = st.settings.lock().unwrap().clone();
    if settings.engine == "cloud" && !account::ready(&st.store, &settings) {
        pill(app, "error", "no-code", false);
        show_main(app);
        let _ = app.emit_to("main", "need-code", ());
        pill_idle_after(app, 4000);
        return;
    }
    if settings.engine == "private"
        && !models::is_downloaded(&st.store.models_dir(), &settings.speech_model)
    {
        pill(app, "error", "no-model", false);
        show_main(app);
        let _ = app.emit_to("main", "need-model", ());
        pill_idle_after(app, 4000);
        return;
    }

    let active = Arc::new(Mutex::new(context::ActiveApp::default()));
    let selection = Arc::new(Mutex::new(None));
    {
        // Look up the app (and the selection in command mode) while the person speaks.
        let active = active.clone();
        let selection = selection.clone();
        let app2 = app.clone();
        thread::spawn(move || {
            *active.lock().unwrap() = context::active_app();
            if command {
                if let Ok(sel) = insert::copy_selection(&app2) {
                    *selection.lock().unwrap() = sel;
                }
            }
        });
    }
    st.recorder.start();
    if settings.engine == "cloud" {
        // Refresh the sign-in and warm the connection while the person speaks.
        let app3 = app.clone();
        let base = settings.clone();
        thread::spawn(move || {
            let st = app3.state::<AppState>();
            let s = with_account(&st.store, base);
            cloud::warm(&s);
        });
    }
    let live: Arc<Mutex<Option<Arc<realtime::Stream>>>> = Arc::new(Mutex::new(None));
    if settings.engine == "cloud" && !command {
        // Stream to Mistral while the person speaks; if streaming is off or fails, the one-request
        // dictation at the end is used instead.
        let live = live.clone();
        let app4 = app.clone();
        let base = settings.clone();
        thread::spawn(move || {
            let st = app4.state::<AppState>();
            let s = with_account(&st.store, base);
            let Some(ticket) = cloud::realtime_ticket(&s, false) else { return };
            let vocab = cleanup::vocab(&st.store.dictionary());
            let stream = realtime::Stream::open(ticket, &speech_language(&s), &vocab);
            {
                let st2 = app4.state::<AppState>();
                if st2.session.lock().unwrap().is_none() {
                    stream.cancel();
                    return;
                }
            }
            *live.lock().unwrap() = Some(stream);
            let mut raw_off = 0usize;
            let mut retried = false;
            loop {
                // A failed connection is tried once more, with a new key and the recording from its start.
                let failed = live.lock().unwrap().as_ref().is_some_and(|s| s.failed());
                if failed && !retried {
                    retried = true;
                    let Some(ticket) = cloud::realtime_ticket(&s, true) else { break };
                    let mut guard = live.lock().unwrap();
                    // Taken: the person already finished, and the recording is being uploaded.
                    let Some(old) = guard.as_ref() else { break };
                    old.cancel();
                    *guard = Some(realtime::Stream::open(ticket, &speech_language(&s), &vocab));
                    raw_off = 0;
                }
                {
                    let guard = live.lock().unwrap();
                    let Some(stream) = guard.as_ref() else { break };
                    if stream.failed() {
                        break;
                    }
                    let Some((raw, rate)) = st.recorder.live_since(raw_off) else { break };
                    raw_off += raw.len();
                    stream.append(audio::resample(&raw, rate, 16_000));
                }
                thread::sleep(Duration::from_millis(200));
            }
        });
    }
    *st.session.lock().unwrap() = Some(Session {
        command,
        app: active,
        selection,
        started: Instant::now(),
        live,
    });
    set_escape(app, true);
    pill(
        app,
        if command { "command" } else { "listening" },
        &settings.language,
        settings.engine == "cloud",
    );
}

fn finish_session(app: &AppHandle) {
    let st = app.state::<AppState>();
    let Some(session) = st.session.lock().unwrap().take() else {
        return;
    };
    set_escape(app, false);
    *st.busy.lock().unwrap() = true;
    // Take the stream first so the feeder stops, then stop the microphone.
    let stream = session.live.lock().unwrap().take();
    let rec = st.recorder.stop();
    *session.live.lock().unwrap() = stream;
    let app = app.clone();
    thread::spawn(move || {
        let result = process(&app, session, rec);
        let st = app.state::<AppState>();
        *st.busy.lock().unwrap() = false;
        match result {
            Ok(Some(cloud)) => {
                pill(&app, "inserted", "", cloud);
                pill_idle_after(&app, 2200);
            }
            Ok(None) => {
                pill(&app, "empty", "", false);
                pill_idle_after(&app, 1400);
            }
            Err(e) => {
                pill(&app, "error", &e, false);
                pill_idle_after(&app, 4500);
            }
        }
    });
}

/// Esc (or ✕): stops listening and throws the recording away.
fn cancel_session(app: &AppHandle) {
    let st = app.state::<AppState>();
    let Some(session) = st.session.lock().unwrap().take() else {
        return;
    };
    set_escape(app, false);
    if let Some(stream) = session.live.lock().unwrap().take() {
        stream.cancel();
    }
    let _ = st.recorder.stop();
    pill(app, "cancelled", "", false);
    pill_idle_after(app, 1200);
}

/// Returns Some(cloud_used) when text was inserted, None when nothing was heard.
fn process(
    app: &AppHandle,
    session: Session,
    rec: audio::Recording,
) -> Result<Option<bool>, String> {
    if let Some(e) = rec.error {
        return Err(format!("mic: {e}"));
    }
    let audio_ms = rec.duration_ms();
    if audio_ms < 300 || rec.rms() < 0.002 {
        return Ok(None);
    }
    let st = app.state::<AppState>();
    let settings = with_account(&st.store, st.settings.lock().unwrap().clone());
    let dict = st.store.dictionary();
    pill(app, "thinking", "", false);
    let t0 = Instant::now();

    // Speech-to-text: Glosay Cloud, or on this computer. If the cloud is unreachable and a
    // local model is downloaded, fall back to it so dictation keeps working offline.
    let mut speech_cloud = false;
    let mut cloud_bytes: u64 = 0;
    let local_ready = models::is_downloaded(&st.store.models_dir(), &settings.speech_model);
    let mut raw: Option<String> = None;
    // Set when Glosay Cloud's one-request dictation answered: (rewrite or None, the mode it used).
    let mut fast: Option<(Option<String>, Mode)> = None;
    let vocab = cleanup::vocab(&dict);
    let lang = speech_language(&settings);
    // Streaming: the words are (almost) ready; only the cleanup is left.
    let mut streamed: Option<String> = None;
    if let Some(stream) = session.live.lock().unwrap().take() {
        if !stream.failed() {
            let sent = (*stream.sent.lock().unwrap()).min(rec.samples.len());
            stream.append(rec.samples[sent..].to_vec());
            streamed = stream
                .end()
                .map(|t| t.trim().to_string())
                .filter(|t| !t.is_empty())
                // Automatic language: a stream in a language the person doesn't speak is dropped, and the
                // recording goes to the server, which checks the language and redoes it.
                .filter(|t| !(lang.is_empty() && languages::is_wrong_language(t, &settings.spoken_languages)));
        } else {
            stream.cancel();
        }
    }
    if settings.engine == "cloud" {
        let mut tried = false;
        if let Some(text) = streamed.filter(|_| !session.command) {
            wait_for_app(&session);
            let mode = pick_mode(&st.store.modes(), &session.app.lock().unwrap().clone());
            if !settings.llm_enabled || cleanup::word_count(&text) < INSTANT_WORDS {
                // Short: the safe cleanup here is enough; the server only counts the words, in the background.
                let (t2, l2, s2) = (text.clone(), lang.clone(), settings.clone());
                thread::spawn(move || {
                    let _ = cloud::dictate_text(&t2, &l2, None, &s2);
                });
                raw = Some(text);
                fast = Some((None, mode));
            } else {
                let system = cleanup::rewrite_prompt(&dict, &mode, &settings.spoken_languages);
                match cloud::dictate_text(&text, &lang, Some(&system), &settings) {
                    Ok((t, rewrite)) => {
                        raw = Some(t);
                        fast = Some((rewrite, mode));
                    }
                    Err(e) if e.contains("access code") || e.contains("limit") => return Err(e),
                    Err(_) => {
                        raw = Some(text);
                        fast = Some((None, mode));
                    }
                }
            }
            speech_cloud = true;
            tried = true;
        }
        if !tried && !session.command && settings.llm_enabled {
            // One round trip: wait for the app lookup started at key-down so the style is known,
            // then transcribe and rewrite in a single request.
            wait_for_app(&session);
            let mode = pick_mode(&st.store.modes(), &session.app.lock().unwrap().clone());
            let system = cleanup::rewrite_prompt(&dict, &mode, &settings.spoken_languages);
            match cloud::dictate(&rec.samples, &lang, Some(&system), &vocab, &settings) {
                Ok(Some((text, rewrite, bytes))) => {
                    raw = Some(text);
                    speech_cloud = true;
                    cloud_bytes += bytes;
                    fast = Some((rewrite, mode));
                    tried = true;
                }
                Ok(None) => {} // older server: fall back to two requests below
                Err(e) if local_ready && !e.contains("access code") => {
                    eprintln!("cloud failed, using local: {e}");
                    tried = true;
                }
                Err(e) => return Err(e),
            }
        }
        if !tried {
            match cloud::transcribe(&rec.samples, &lang, &vocab, &settings) {
                Ok((text, bytes)) => {
                    raw = Some(text);
                    speech_cloud = true;
                    cloud_bytes += bytes;
                }
                Err(e) if local_ready && !e.contains("access code") => {
                    eprintln!("cloud failed, using local: {e}")
                }
                Err(e) => return Err(e),
            }
        }
    }
    let raw = match raw {
        Some(r) => r,
        None => {
            {
                let mut guard = st.stt.lock().unwrap();
                let wrong_model = guard
                    .as_ref()
                    .map(|s| s.model_id != settings.speech_model)
                    .unwrap_or(true);
                if wrong_model {
                    pill(app, "loading", "", false);
                    let path = models::path_for(&st.store.models_dir(), &settings.speech_model)
                        .ok_or("unknown model")?;
                    *guard = Some(stt::Stt::load(&path, &settings.speech_model)?);
                    pill(app, "thinking", "", false);
                }
            }
            let guard = st.stt.lock().unwrap();
            let engine = guard.as_ref().ok_or("model not loaded")?;
            engine.transcribe(
                &rec.samples,
                &settings.language,
                &cleanup::whisper_prompt(&dict, &settings.language),
            )?
        }
    };
    drop(rec);
    if raw.trim().is_empty() {
        return Ok(None);
    }

    // Wait briefly for the app lookup / selection copy started at key-down.
    wait_for_app(&session);
    let active = session.app.lock().unwrap().clone();
    let modes = st.store.modes();
    let rw = effective_settings(app, &settings);
    let mode = pick_mode(&modes, &active);

    let (text, llm_used, rewrite_cloud, bytes) = if session.command {
        let selection = session.selection.lock().unwrap().clone();
        match selection {
            Some(sel) => {
                let o = cleanup::command(&sel, &raw, &rw, &dict)?;
                (o.text, o.llm_used, o.cloud_used, o.bytes_sent)
            }
            None => return Err("select text first".into()),
        }
    } else if let Some(snippet) = cleanup::match_snippet(&raw, &dict) {
        (snippet, false, false, 0)
    } else if let Some((rewrite, fast_mode)) = fast {
        // Glosay Cloud already rewrote it in the same request; keep it only if it passes the guard.
        let base = cleanup::rule_based(&raw, &settings, &dict, &fast_mode);
        match rewrite.and_then(|r| cleanup::accept_rewrite(&base, &r, &dict, &fast_mode)) {
            Some(t) => (t, true, true, 0),
            None => (base, false, false, 0),
        }
    } else {
        let o = cleanup::clean(&raw, &rw, &dict, &mode);
        (o.text, o.llm_used, o.cloud_used, o.bytes_sent)
    };
    let text = if session.command { text } else { cleanup::spoken_symbols(&text) };
    if text.trim().is_empty() {
        return Ok(None);
    }
    let cloud_used = speech_cloud || rewrite_cloud;
    let bytes = bytes + cloud_bytes;

    insert::paste_text(app, &text)?;

    if settings.language == "auto" {
        let mut s = st.settings.lock().unwrap();
        let detected = languages::detect(&text, &s.spoken_languages);
        s.recent_languages = languages::record(detected, &s.recent_languages);
        st.store.save_settings(&s);
    }

    let item = HistoryItem {
        id: now_ms(),
        ts: now_ms(),
        app: if active.title.is_empty() {
            active.name.clone()
        } else {
            format!("{} · {}", active.name, active.title)
        },
        mode: mode.id.clone(),
        language: settings.language.clone(),
        raw: raw.clone(),
        cleaned: text.clone(),
        words: cleanup::word_count(&text),
        audio_ms,
        processing_ms: t0.elapsed().as_millis() as u64,
        llm_used,
        cloud_used,
        command: session.command,
    };
    st.store.push_history(item);
    bump_dictionary_uses(&st.store, &text);
    if bytes > 0 {
        let mut s = st.settings.lock().unwrap();
        s.bytes_sent += bytes;
        st.store.save_settings(&s);
    }
    let _ = app.emit_to("main", "history-updated", ());
    Ok(Some(cloud_used))
}

/// Waits briefly for the app lookup (and selection copy) started at key-down.
fn wait_for_app(session: &Session) {
    let deadline = Instant::now() + Duration::from_millis(600);
    while session.started.elapsed() < Duration::from_millis(250) && Instant::now() < deadline {
        thread::sleep(Duration::from_millis(20));
    }
}

fn pick_mode(modes: &[Mode], active: &context::ActiveApp) -> Mode {
    let hay = active.haystack();
    modes
        .iter()
        .find(|m| {
            m.id != "default"
                && m.apps
                    .iter()
                    .any(|a| !a.trim().is_empty() && hay.contains(&a.to_lowercase()))
        })
        .or_else(|| modes.iter().find(|m| m.id == "default"))
        .cloned()
        .unwrap_or_else(|| store::default_modes().remove(0))
}

fn bump_dictionary_uses(store: &Store, text: &str) {
    let lower = text.to_lowercase();
    let mut dict = store.dictionary();
    let mut changed = false;
    for d in dict.iter_mut() {
        let key = if d.kind == "replace" { &d.to } else { &d.from };
        if !key.is_empty() && lower.contains(&key.to_lowercase()) {
            d.uses += 1;
            changed = true;
        }
    }
    if changed {
        store.save_dictionary(&dict);
    }
}

// ---------- shortcuts ----------

fn register_hotkeys(app: &AppHandle, s: &Settings) -> Result<(), String> {
    let gs = app.global_shortcut();
    let _ = gs.unregister_all();
    let parse = |v: &str| -> Option<Shortcut> {
        if v.trim().is_empty() {
            None
        } else {
            v.parse::<Shortcut>().ok()
        }
    };
    let hk = Hotkeys {
        dictate: parse(&s.hotkey),
        command: parse(&s.command_hotkey),
        compare: parse(&s.compare_hotkey),
    };
    let mut errors = vec![];
    for (name, sc) in [
        ("dictate", &hk.dictate),
        ("command", &hk.command),
        ("compare", &hk.compare),
    ] {
        if let Some(sc) = sc {
            if let Err(e) = gs.register(sc.clone()) {
                errors.push(format!("{name}: {e}"));
            }
        }
    }
    *app.state::<AppState>().hotkeys.lock().unwrap() = hk;
    if errors.is_empty() {
        Ok(())
    } else {
        Err(errors.join("; "))
    }
}

fn on_shortcut(app: &AppHandle, shortcut: &Shortcut, pressed: bool) {
    let st = app.state::<AppState>();
    let (is_dictate, is_command, is_compare) = {
        let hk = st.hotkeys.lock().unwrap();
        (
            hk.dictate.as_ref() == Some(shortcut),
            hk.command.as_ref() == Some(shortcut),
            hk.compare.as_ref() == Some(shortcut),
        )
    };
    if escape_key().as_ref() == Some(shortcut) {
        if pressed {
            cancel_session(app);
        }
        return;
    }
    if is_dictate || is_command {
        if pressed {
            start_session(app, is_command);
        } else {
            finish_session(app);
        }
    } else if is_compare && pressed {
        show_main(app);
        let _ = app.emit_to("main", "open-compare", ());
    }
}

fn show_main(app: &AppHandle) {
    if let Some(w) = app.get_webview_window("main") {
        let _ = w.unminimize();
        let _ = w.show();
        let _ = w.set_focus();
    }
}

// ---------- commands for the UI ----------

#[derive(Serialize)]
struct ModelStatus {
    #[serde(flatten)]
    info: models::ModelInfo,
    downloaded: bool,
}

#[derive(Serialize)]
struct Snapshot {
    settings: Settings,
    modes: Vec<Mode>,
    dictionary: Vec<DictEntry>,
    models: Vec<ModelStatus>,
    platform: &'static str,
    data_dir: String,
    engine_running: bool,
}

#[tauri::command]
fn get_state(state: State<AppState>) -> Snapshot {
    let dir = state.store.models_dir();
    Snapshot {
        settings: state.settings.lock().unwrap().clone(),
        modes: state.store.modes(),
        dictionary: state.store.dictionary(),
        models: models::MODELS
            .iter()
            .map(|m| ModelStatus {
                info: m.clone(),
                downloaded: dir.join(m.file).exists(),
            })
            .collect(),
        platform: std::env::consts::OS,
        data_dir: state.store.dir().to_string_lossy().to_string(),
        engine_running: state.engine.is_running(),
    }
}

#[tauri::command]
fn save_settings(app: AppHandle, state: State<AppState>, settings: Settings) -> Result<(), String> {
    let old = state.settings.lock().unwrap().clone();
    let mut new = settings;
    new.bytes_sent = old.bytes_sent; // the counter is only ever written by the app
    state.store.save_settings(&new);
    *state.settings.lock().unwrap() = new.clone();
    if old.autostart != new.autostart {
        let al = app.autolaunch();
        let _ = if new.autostart {
            al.enable()
        } else {
            al.disable()
        };
    }
    if old.engine != new.engine
        || old.llm_enabled != new.llm_enabled
        || old.rewrite_provider != new.rewrite_provider
        || old.rewrite_model != new.rewrite_model
    {
        warm_engine(&app);
    }
    if old.hotkey != new.hotkey
        || old.command_hotkey != new.command_hotkey
        || old.compare_hotkey != new.compare_hotkey
    {
        register_hotkeys(&app, &new)?;
    }
    Ok(())
}

#[tauri::command]
fn save_modes(state: State<AppState>, modes: Vec<Mode>) {
    state.store.save_modes(&modes);
}

#[tauri::command]
fn reset_modes(state: State<AppState>) -> Vec<Mode> {
    let m = store::default_modes();
    state.store.save_modes(&m);
    m
}

#[tauri::command]
fn save_dictionary(app: AppHandle, state: State<AppState>, dictionary: Vec<DictEntry>) {
    let old = state.store.dictionary();
    let removed: Vec<(String, String)> = old
        .iter()
        .filter(|o| {
            !dictionary
                .iter()
                .any(|n| n.kind == o.kind && n.from.eq_ignore_ascii_case(&o.from))
        })
        .map(|o| (o.kind.clone(), o.from.clone()))
        .collect();
    let settings = state.settings.lock().unwrap().clone();
    save_dictionary_now(&state, dictionary);
    let app2 = app.clone();
    thread::spawn(move || {
        let st = app2.state::<AppState>();
        for (k, f) in &removed {
            account::delete_remote(&st.store, &settings, k, f);
        }
        if account::sync(&st.store, &settings).is_ok() {
            let _ = app2.emit_to("main", "account-changed", ());
        }
    });
}

fn save_dictionary_now(state: &State<AppState>, dictionary: Vec<DictEntry>) {
    state.store.save_dictionary(&dictionary);
}

#[tauri::command]
fn get_history(state: State<AppState>) -> Vec<HistoryItem> {
    state.store.history()
}

#[tauri::command]
fn delete_history_item(state: State<AppState>, id: u64) {
    let mut h = state.store.history();
    h.retain(|i| i.id != id);
    state.store.save_history(&h);
}

#[tauri::command]
fn clear_history(state: State<AppState>) {
    state.store.save_history(&[]);
}

#[tauri::command]
fn wipe_all(app: AppHandle, state: State<AppState>) {
    state.store.wipe();
    let fresh = Settings::default();
    *state.settings.lock().unwrap() = fresh.clone();
    let _ = register_hotkeys(&app, &fresh);
}

#[tauri::command]
fn download_model(app: AppHandle, state: State<AppState>, id: String) {
    let dir = state.store.models_dir();
    thread::spawn(move || {
        let app2 = app.clone();
        let id2 = id.clone();
        let res = models::download(&dir, &id, move |p| {
            let _ = app2.emit_to(
                "main",
                "model-progress",
                json!({ "id": id2, "progress": p }),
            );
        });
        match res {
            Ok(_) => {
                let _ = app.emit_to("main", "model-done", json!({ "id": id }));
                if models::find(&id)
                    .map(|m| m.kind == "rewrite")
                    .unwrap_or(false)
                {
                    warm_engine(&app);
                }
            }
            Err(e) => {
                let _ = app.emit_to("main", "model-error", json!({ "id": id, "error": e }));
            }
        }
    });
}

#[tauri::command]
async fn test_llm(app: AppHandle, settings: Settings) -> Result<String, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let mut s = settings;
        s.llm_enabled = true;
        let eff = effective_settings(&app, &s);
        if !eff.llm_enabled {
            return Err("rewrite model not downloaded or engine failed to start".to_string());
        }
        cleanup::test_llm(&eff)
    })
    .await
    .map_err(|e| e.to_string())?
}

#[tauri::command]
async fn test_cloud(app: AppHandle, settings: Settings) -> Result<String, String> {
    let settings = tauri::async_runtime::spawn_blocking(move || {
        let st = app.state::<AppState>();
        with_account(&st.store, settings)
    })
    .await
    .map_err(|e| e.to_string())?;
    tauri::async_runtime::spawn_blocking(move || cloud::check(&settings))
        .await
        .map_err(|e| e.to_string())?
}

/// Records for `ms` milliseconds and returns the loudness (0..1), for the onboarding mic check.
#[tauri::command]
async fn mic_check(app: AppHandle, ms: u64) -> Result<f32, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let st = app.state::<AppState>();
        if st.session.lock().unwrap().is_some() {
            return Err("busy".to_string());
        }
        st.recorder.start();
        thread::sleep(Duration::from_millis(ms.min(5000)));
        let rec = st.recorder.stop();
        match rec.error {
            Some(e) => Err(e),
            None => Ok(rec.rms()),
        }
    })
    .await
    .map_err(|e| e.to_string())?
}

#[tauri::command]
fn open_data_folder(state: State<AppState>) {
    let dir = state.store.dir().to_path_buf();
    #[cfg(target_os = "macos")]
    let _ = std::process::Command::new("open").arg(dir).spawn();
    #[cfg(target_os = "windows")]
    let _ = std::process::Command::new("explorer").arg(dir).spawn();
    #[cfg(not(any(target_os = "macos", target_os = "windows")))]
    let _ = std::process::Command::new("xdg-open").arg(dir).spawn();
}

#[tauri::command]
fn hotkey_status(app: AppHandle, state: State<AppState>) -> Result<(), String> {
    let s = state.settings.lock().unwrap().clone();
    register_hotkeys(&app, &s)
}

// ---------- app ----------

// ---------- account ----------

#[derive(Serialize)]
struct AccountInfo {
    email: Option<String>,
}

fn blocking<T: Send + 'static>(
    app: AppHandle,
    f: impl FnOnce(&Store, &Settings) -> Result<T, String> + Send + 'static,
) -> impl std::future::Future<Output = Result<T, String>> {
    async move {
        tauri::async_runtime::spawn_blocking(move || {
            let st = app.state::<AppState>();
            let settings = st.settings.lock().unwrap().clone();
            f(&st.store, &settings)
        })
        .await
        .map_err(|e| e.to_string())?
    }
}

#[tauri::command]
fn account_status(state: State<AppState>) -> AccountInfo {
    AccountInfo {
        email: account::load(&state.store).map(|a| a.email),
    }
}

#[tauri::command]
async fn account_sign_in(
    app: AppHandle,
    email: String,
    password: String,
) -> Result<String, String> {
    blocking(app, move |store, s| {
        let e = account::sign_in(store, s, &email, &password)?;
        let _ = account::sync(store, s);
        Ok(e)
    })
    .await
}

#[tauri::command]
async fn account_sign_up(
    app: AppHandle,
    email: String,
    password: String,
) -> Result<String, String> {
    blocking(app, move |store, s| {
        account::sign_up(store, s, &email, &password)
    })
    .await
}

#[tauri::command]
async fn account_send_code(app: AppHandle, email: String) -> Result<(), String> {
    blocking(app, move |_, s| account::send_code(s, &email)).await
}

#[tauri::command]
async fn account_verify(app: AppHandle, email: String, code: String) -> Result<String, String> {
    blocking(app, move |store, s| {
        let e = account::verify_code(store, s, &email, &code)?;
        let _ = account::sync(store, s);
        Ok(e)
    })
    .await
}

#[tauri::command]
async fn account_web_login(app: AppHandle, provider: Option<String>) -> Result<String, String> {
    let main = app.clone();
    let r = blocking(app, move |store, s| {
        let e = account::web_login(store, s, provider.as_deref())?;
        let _ = account::sync(store, s);
        Ok(e)
    })
    .await;
    show_main(&main);
    r
}

#[tauri::command]
async fn account_sync(app: AppHandle) -> Result<usize, String> {
    blocking(app, |store, s| account::sync(store, s)).await
}

// ---------- Scratchpad ----------

#[tauri::command]
fn get_notes(state: State<AppState>) -> Vec<store::Note> {
    let mut notes: Vec<store::Note> = state.store.all_notes().into_iter().filter(|n| !n.deleted).collect();
    notes.sort_by(|a, b| b.updated.partial_cmp(&a.updated).unwrap_or(std::cmp::Ordering::Equal));
    notes
}

fn now_secs() -> f64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs_f64()).unwrap_or(0.0)
}

#[tauri::command]
fn save_note(state: State<AppState>, id: String, text: String) {
    let mut all: Vec<store::Note> = state.store.all_notes().into_iter().filter(|n| n.id != id).collect();
    all.insert(0, store::Note { id, text, updated: now_secs(), deleted: false });
    state.store.save_notes(&all);
}

#[tauri::command]
fn delete_note(state: State<AppState>, id: String) {
    let mut all: Vec<store::Note> = state.store.all_notes().into_iter().filter(|n| n.id != id).collect();
    all.insert(0, store::Note { id, text: String::new(), updated: now_secs(), deleted: true });
    state.store.save_notes(&all);
}

#[tauri::command]
async fn sync_notes(app: AppHandle) -> Result<(), String> {
    blocking(app, |store, s| account::sync_notes(store, s)).await
}

/// AI action on a note (tidy up, bullet points, summary, translate, email) through Glosay Cloud.
#[tauri::command]
async fn note_ai(app: AppHandle, text: String, prompt: String) -> Result<String, String> {
    blocking(app, move |store, s| {
        let s = with_account(store, Settings { engine: "cloud".into(), ..s.clone() });
        cloud::chat(&prompt, &text, &s)
    })
    .await
}

#[tauri::command]
async fn account_profile(app: AppHandle) -> Result<serde_json::Value, String> {
    blocking(app, |store, s| account::profile(store, s)).await
}

#[tauri::command]
async fn account_save_profile(app: AppHandle, profile: serde_json::Value) -> Result<(), String> {
    blocking(app, move |store, s| account::save_profile(store, s, profile)).await
}

#[tauri::command]
async fn account_is_admin(app: AppHandle) -> Result<bool, String> {
    blocking(app, |store, s| Ok(account::is_admin(store, s))).await
}

#[tauri::command]
fn account_sign_out(state: State<AppState>) {
    account::sign_out(&state.store);
}

#[tauri::command]
fn open_url(url: String) {
    if url.starts_with("https://") {
        let _ = open::that(url);
    }
}

/// The app was called "Głos" before. "Start at login" is registered under the app's name, so once after
/// the rename: drop the old Mac entry (it opens the old app) and register the new name if it was on.
fn move_autostart(app: &AppHandle, dir: &std::path::Path, on: bool) {
    let done = dir.join("renamed-to-glosay");
    if done.exists() {
        return;
    }
    #[cfg(target_os = "macos")]
    if let Ok(home) = app.path().home_dir() {
        let _ = std::fs::remove_file(home.join("Library/LaunchAgents/Głos.plist"));
    }
    if on {
        let _ = app.autolaunch().enable();
    }
    let _ = std::fs::write(done, "");
}

pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_autostart::init(
            tauri_plugin_autostart::MacosLauncher::LaunchAgent,
            None,
        ))
        .plugin(
            tauri_plugin_global_shortcut::Builder::new()
                .with_handler(|app, shortcut, event| {
                    on_shortcut(
                        app,
                        shortcut,
                        matches!(event.state(), ShortcutState::Pressed),
                    );
                })
                .build(),
        )
        .setup(|app| {
            let handle = app.handle().clone();
            let dir = app.path().app_data_dir().expect("app data dir");
            let store = Store::new(dir);
            let settings = store.settings();
            move_autostart(&handle, store.dir(), settings.autostart);

            // Audio level -> pill waveform, at most ~25 updates per second.
            let last = Arc::new(AtomicU64::new(0));
            let level_handle = handle.clone();
            let level: audio::LevelFn = Arc::new(move |rms: f32| {
                let t = now_ms();
                if t.saturating_sub(last.load(Ordering::Relaxed)) >= 40 {
                    last.store(t, Ordering::Relaxed);
                    let _ = level_handle.emit_to("pill", "pill-level", rms);
                }
            });

            app.manage(AppState {
                store,
                settings: Mutex::new(settings.clone()),
                recorder: audio::Recorder::spawn(level),
                stt: Mutex::new(None),
                session: Mutex::new(None),
                hotkeys: Mutex::new(Hotkeys {
                    dictate: None,
                    command: None,
                    compare: None,
                }),
                busy: Mutex::new(false),
                engine: engine::LocalEngine::default(),
            });

            if let Err(e) = register_hotkeys(&handle, &settings) {
                eprintln!("shortcut registration: {e}");
            }
            place_pill(&handle);

            // Tray / menu bar icon.
            let open_i =
                MenuItem::with_id(app, "open", "Otwórz Głosay / Open Glosay", true, None::<&str>)?;
            let quit_i = MenuItem::with_id(app, "quit", "Zakończ / Quit", true, None::<&str>)?;
            let menu = Menu::with_items(app, &[&open_i, &quit_i])?;
            let mut tray = TrayIconBuilder::with_id("glos-tray")
                .tooltip("Glosay")
                .menu(&menu)
                .on_menu_event(|app, event| match event.id.as_ref() {
                    "open" => show_main(app),
                    "quit" => app.exit(0),
                    _ => {}
                })
                .on_tray_icon_event(|tray, event| {
                    if let TrayIconEvent::Click {
                        button: MouseButton::Left,
                        button_state: MouseButtonState::Up,
                        ..
                    } = event
                    {
                        show_main(tray.app_handle());
                    }
                });
            if let Some(icon) = app.default_window_icon() {
                tray = tray.icon(icon.clone());
            }
            tray.build(app)?;
            warm_engine(&handle);
            Ok(())
        })
        .on_window_event(|window, event| {
            // Closing the main window keeps Glosay running in the tray / menu bar.
            if window.label() == "main" {
                if let WindowEvent::CloseRequested { api, .. } = event {
                    api.prevent_close();
                    let _ = window.hide();
                }
            }
        })
        .invoke_handler(tauri::generate_handler![
            get_state,
            save_settings,
            save_modes,
            reset_modes,
            save_dictionary,
            get_history,
            delete_history_item,
            clear_history,
            wipe_all,
            download_model,
            test_llm,
            test_cloud,
            mic_check,
            open_data_folder,
            hotkey_status,
            account_status,
            account_sign_in,
            account_sign_up,
            account_send_code,
            account_verify,
            account_web_login,
            account_sync,
            account_sign_out,
            account_profile,
            account_save_profile,
            account_is_admin,
            open_url,
            get_notes,
            save_note,
            delete_note,
            sync_notes,
            note_ai
        ])
        .build(tauri::generate_context!())
        .expect("error while building Glosay")
        .run(|app, event| {
            if let RunEvent::Exit = event {
                app.state::<AppState>().engine.stop();
            }
        });
}
