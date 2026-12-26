import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { t, setLang, keyParts, lang, locale, UI_LANGS, type Key } from "./i18n";
import { diffWords } from "./diff";
import "./styles.css";

// ---------- types (mirror src-tauri/src/store.rs) ----------
type Settings = {
  ui_language: string; language: string; spoken_languages: string[]; recent_languages: string[]; hotkey: string; command_hotkey: string; compare_hotkey: string;
  engine: string; cloud_url: string; cloud_code: string; speech_model: string; llm_enabled: boolean; rewrite_provider: string; rewrite_model: string; llm_endpoint: string; llm_model: string; llm_api_key: string;
  cloud_boost: boolean; remove_fillers: boolean; autostart: boolean; play_sounds: boolean; onboarded: boolean; bytes_sent: number;
};
type Mode = { id: string; name: string; apps: string[]; prompt: string; formality: string; shorten: boolean; builtin: boolean };
type DictEntry = { kind: "word" | "replace" | "snippet"; from: string; to: string; uses: number };
type ModelStatus = { kind: "speech" | "rewrite"; id: string; name: string; file: string; url: string; size_mb: number; note: string; downloaded: boolean };
type Snapshot = { settings: Settings; modes: Mode[]; dictionary: DictEntry[]; models: ModelStatus[]; platform: string; data_dir: string; engine_running: boolean };
type HistoryItem = {
  id: number; ts: number; app: string; mode: string; language: string; raw: string; cleaned: string; words: number;
  audio_ms: number; processing_ms: number; llm_used: boolean; cloud_used: boolean; command: boolean;
};
type Page = "start" | "notes" | "history" | "dictionary" | "modes" | "settings";
type Note = { id: string; text: string; updated: number; deleted: boolean };

// ---------- state ----------
let snap: Snapshot;
let history: HistoryItem[] = [];
let page: Page = "start";
const openCompare = new Set<number>();
let query = "";
let notes: Note[] = [];
let openNote: string | null = null;
let noteBusy = false;
let noteUndo: string | null = null;
let noteMsg = "";
let noteSave: number | undefined;
let selectedMode = "email";
let downloads: Record<string, number> = {};
let recordingField: string | null = null;
let flash: { kind: "ok" | "err" | "warn"; text: string } | null = null;
let obStep = 0;
let obMic: { level?: number; error?: string } = {};
let llmTest: { busy?: boolean; ok?: string; err?: string } = {};
let cloudTest: { busy?: boolean; ok?: string; err?: string } = {};
let account: { email?: string | null; busy?: boolean; msg?: string; ok?: boolean; codeSent?: boolean; admin?: boolean; details?: boolean; name?: string; profile?: Profile } = {};
type Profile = { firstName: string; lastName: string; birthday: string };
const signedIn = () => !!account.email;

const app = document.getElementById("app")!;

// ---------- helpers ----------
const esc = (s: string) => s.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]!));
const keys = (accel: string) => keyParts(accel, snap.platform).map((k) => `<kbd>${esc(k)}</kbd>`).join(" ");
const fmt = (n: number) => n.toLocaleString(locale());
const weekAgo = () => Date.now() - 7 * 24 * 3600 * 1000;

function ago(ts: number) {
  const s = Math.max(0, (Date.now() - ts) / 1000);
  if (s < 60) return t("now");
  if (lang() !== "pl" && lang() !== "en") {
    const rel = new Intl.RelativeTimeFormat(locale(), { numeric: "auto", style: "short" });
    if (s < 3600) return rel.format(-Math.floor(s / 60), "minute");
    if (s < 86400) return rel.format(-Math.floor(s / 3600), "hour");
    return rel.format(-Math.floor(s / 86400), "day");
  }
  if (s < 3600) return `${Math.floor(s / 60)} ${t("min")} ${t("ago")}`;
  if (s < 86400) return `${Math.floor(s / 3600)} ${t("h")} ${t("ago")}`;
  return `${Math.floor(s / 86400)} ${t("d")} ${t("ago")}`;
}

function initials(appName: string) {
  const n = appName.split("·")[0].trim();
  if (!n) return "•";
  const parts = n.split(/\s+/);
  return (parts.length > 1 ? parts[0][0] + parts[1][0] : n.slice(0, 2)).toUpperCase();
}

function modeName(id: string) {
  return snap.modes.find((m) => m.id === id)?.name ?? id;
}

async function refresh() {
  snap = await invoke<Snapshot>("get_state");
  history = await invoke<HistoryItem[]>("get_history");
  account.email = (await invoke<{ email: string | null }>("account_status")).email;
  if (signedIn() && !account.profile) void loadAccount();
  setLang(snap.settings.ui_language);
  document.documentElement.lang = lang();
  render();
}

const fullName = (p?: Profile) => [p?.firstName, p?.lastName].map((s) => (s ?? "").trim()).filter(Boolean).join(" ");

/** Your details and the admin button, from the server. Each quietly stays away when offline. */
async function loadAccount() {
  const who = account.email;
  const [profile, admin] = await Promise.all([
    invoke<Profile>("account_profile").catch(() => undefined),
    invoke<boolean>("account_is_admin").catch(() => false),
  ]);
  if (account.email !== who) return; // signed out or switched while loading
  if (profile) account.profile = { firstName: profile.firstName ?? "", lastName: profile.lastName ?? "", birthday: profile.birthday ?? "" };
  if (profile) account.name = fullName(account.profile);
  account.admin = admin;
  if (page === "settings" && !(document.activeElement instanceof HTMLInputElement)) render();
}

async function saveSettings(patch: Partial<Settings>) {
  const next = { ...snap.settings, ...patch };
  try {
    await invoke("save_settings", { settings: next });
    snap.settings = next;
    setLang(next.ui_language);
  } catch (e) {
    flash = { kind: "err", text: t("scError") + String(e) };
    snap.settings = next;
  }
  render();
}

// ---------- icons ----------
const icon = (d: string) => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${d}</svg>`;
const ICONS: Record<Page, string> = {
  start: icon('<path d="M3 11l9-7 9 7v9a1 1 0 0 1-1 1h-5v-6h-6v6H4a1 1 0 0 1-1-1z"/>'),
  notes: icon('<path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8z"/><path d="M14 3v5h5"/><path d="M9 13h6M9 17h4"/>'),
  history: icon('<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>'),
  dictionary: icon('<path d="M5 4h11a3 3 0 0 1 3 3v13H8a3 3 0 0 1-3-3z"/><path d="M5 17a3 3 0 0 1 3-3h11"/>'),
  modes: icon('<rect x="3" y="4" width="18" height="6" rx="3"/><rect x="3" y="14" width="18" height="6" rx="3"/><circle cx="16" cy="7" r="1.5"/><circle cx="8" cy="17" r="1.5"/>'),
  settings: icon('<circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z"/>'),
};
const NAV: [Page, Key][] = [["start", "navStart"], ["notes", "navNotes"], ["history", "navHistory"], ["dictionary", "navDictionary"], ["modes", "navModes"], ["settings", "navSettings"]];

// ---------- render ----------
function render() {
  if (!snap) return;
  const s = snap.settings;
  const model = snap.models.find((m) => m.id === s.speech_model);
  const cloud = s.engine === "cloud" || (s.cloud_boost && s.llm_enabled);
  app.innerHTML = `
  <div class="app">
    <nav class="nav" aria-label="Główne">
      <div class="brand"><span class="mark" aria-hidden="true"><svg viewBox="8 8 84 84"><path d="M66.3 33.7A23 23 0 1 0 73 50"/><circle cx="50" cy="50" r="9"/></svg></span>${t("appName")}</div>
      <div class="navlist">
        ${NAV.map(([p, k]) => `<button data-nav="${p}" ${page === p ? 'aria-current="page"' : ""}>${ICONS[p]}${t(k)}</button>`).join("")}
      </div>
      <div class="status">
        <div class="ok"><span class="dot ${cloud ? "cloud" : ""}"></span>${cloud ? t("cloudOn") : t("onDevice")}</div>
        <div class="small muted">${s.engine === "cloud" ? `${t("engineCloud")} · Mistral (UE)<br>` : `${t("speech")}: ${esc(model?.name ?? "—")}${model && !model.downloaded ? " ⚠" : ""}<br>
        ${t("rewrite")}: ${s.llm_enabled ? esc(s.rewrite_provider === "builtin" ? (snap.models.find((m) => m.id === s.rewrite_model)?.name ?? s.rewrite_model) : s.llm_model) : t("rewriteOff")}<br>`}
        ${t("sentToday")}: ${fmt(s.bytes_sent)} ${t("bytes")}</div>
      </div>
    </nav>
    <main>${flash ? `<div class="banner ${flash.kind}" role="status">${esc(flash.text)}</div>` : ""}${renderPage()}</main>
  </div>
  ${s.onboarded ? "" : renderOnboarding()}`;
}

function renderPage(): string {
  switch (page) {
    case "start": return renderStart();
    case "notes": return renderNotes();
    case "history": return renderHistory();
    case "dictionary": return renderDictionary();
    case "modes": return renderModes();
    case "settings": return renderSettings();
  }
}

/** Languages the speech side understands (same list as src-tauri/src/languages.rs). */
const SPEECH_LANGS = ["pl", "en", "uk", "cs", "sk", "de", "es", "fr", "it", "pt", "nl", "ar"];

/** A language's name in the app's language ("Ukrainian", "Ukraiński", "Ukrainisch"…). */
function langName(code: string) {
  try {
    const n = new Intl.DisplayNames([locale()], { type: "language" }).of(code) ?? code;
    return n.charAt(0).toLocaleUpperCase(locale()) + n.slice(1);
  } catch { return code.toUpperCase(); }
}

/** The languages the person speaks (toggles) and what the speech model is told (automatic or one language). */
function langSwitch() {
  const s = snap.settings;
  const toggles = SPEECH_LANGS.map((c) => `<button class="choice" data-spoken="${c}" aria-pressed="${s.spoken_languages.includes(c)}">${esc(langName(c))}</button>`).join("");
  const rec = [`<option value="auto"${s.language === "auto" ? " selected" : ""}>${t("recAuto")}</option>`]
    .concat(s.spoken_languages.map((c) => `<option value="${c}"${s.language === c ? " selected" : ""}>${esc(langName(c))}</option>`)).join("");
  return `<div class="stack" style="gap:10px">
    <div class="row" style="flex-wrap:wrap;gap:8px" role="group" aria-label="${t("spokenLangs")}">${toggles}</div>
    <label class="field"><span>${t("recognition")}</span><select id="speech-lang">${rec}</select></label></div>`;
}

/** Turns one spoken language on or off (at least one stays on); a forced language that is turned off goes back to automatic. */
async function toggleSpoken(code: string) {
  const s = snap.settings;
  const on = !s.spoken_languages.includes(code);
  const next = SPEECH_LANGS.filter((c) => (c === code ? on : s.spoken_languages.includes(c)));
  if (!next.length) return;
  await saveSettings({ spoken_languages: next, language: next.includes(s.language) || s.language === "auto" ? s.language : "auto" });
}

const uiLangOptions = (current: string) => UI_LANGS.map(([c, n]) => `<option value="${c}"${c === current ? " selected" : ""}>${n}</option>`).join("");

function renderStart() {
  const s = snap.settings;
  const week = history.filter((h) => h.ts > weekAgo());
  const words = week.reduce((a, h) => a + h.words, 0);
  const audioMin = week.reduce((a, h) => a + h.audio_ms, 0) / 60000;
  const savedMin = Math.max(0, Math.round(words / 40 - audioMin));
  const saved = savedMin >= 60 ? `${Math.floor(savedMin / 60)} h ${savedMin % 60} min` : `${savedMin} min`;
  const model = snap.models.find((m) => m.id === s.speech_model);
  return `
  <div class="head"><div class="stack" style="gap:4px">
    <h1>${t("hello")}</h1>
    <p class="muted">${t("holdHint", { key: keys(s.hotkey) })}</p>
    <p class="muted small">${t("commandHint", { key: keys(s.command_hotkey) })}</p>
  </div>${langSwitch()}</div>
  ${s.engine === "cloud" && !s.cloud_code.trim() && !signedIn() ? `<div class="banner warn row spread"><span>${t("needAccount")}</span><button class="btn primary" data-nav="settings">${t("navSettings")}</button></div>` : ""}
  ${s.engine === "private" && model && !model.downloaded ? `<div class="banner warn row spread"><span>${t("needModel")}</span><button class="btn primary" data-nav="settings">${t("download")}</button></div>` : ""}
  <section class="grid" aria-label="${t("statWordsSub")}">
    <div class="card"><div class="small muted">${t("statWords")}</div><div class="stat">${fmt(words)}</div><div class="small muted">${t("statWordsSub")}</div></div>
    <div class="card"><div class="small muted">${t("statSaved")}</div><div class="stat">${saved}</div><div class="small muted">${t("statSavedSub")}</div></div>
    <div class="card"><div class="small muted">${t("statCount")}</div><div class="stat">${fmt(week.length)}</div><div class="small muted">${t("statCountSub")}</div></div>
    <div class="card brandy"><div class="small" style="color:var(--brand);font-weight:600">${t("statPrivacy")}</div><div class="stat" style="color:var(--brand)">${fmt(s.bytes_sent)} ${t("bytes")}</div><div class="small">${t("statPrivacySub")}</div></div>
  </section>
  <section class="card list" aria-labelledby="recent">
    <div class="item" style="align-items:center"><h2 id="recent" style="flex:1">${t("recent")}</h2><button class="btn ghost" data-nav="history">${t("seeAll")}</button></div>
    ${history.length ? history.slice(0, 5).map(itemHtml).join("") : `<div class="empty">${t("emptyHistory")}</div>`}
  </section>
  <label class="field"><span class="small muted" style="font-weight:400">${t("testArea")}</span><textarea rows="3"></textarea></label>`;
}

function itemHtml(h: HistoryItem) {
  const open = openCompare.has(h.id);
  let compare = "";
  if (open) {
    const d = diffWords(h.raw, h.cleaned);
    const left = d.left.map((p) => (p.kind === "removed" ? `<del>${esc(p.text)}</del>` : esc(p.text))).join(" ");
    const right = d.right.map((p) => (p.kind === "added" ? `<ins>${esc(p.text)}</ins>` : esc(p.text))).join(" ");
    compare = `<div class="compare"><div class="caption muted">${t("youSaid").toUpperCase()}</div><div class="raw">${left}</div>
      <div class="caption muted">${t("inserted").toUpperCase()}</div><div class="clean text">${right}</div></div>`;
  }
  return `<div class="item">
    <div class="appicon" aria-hidden="true">${esc(initials(h.app))}</div>
    <div class="body">
      <div class="meta"><strong>${esc(h.app || "—")}</strong>
        <span class="chip brand">${h.command ? t("commandTag") : esc(modeName(h.mode))}</span>
        <span class="chip">${h.language === "auto" ? "Auto" : h.language.toUpperCase()}</span>
        ${h.cloud_used ? `<span class="chip cloud">${t("pillCloud")}</span>` : ""}
        <span>${ago(h.ts)} · ${h.words} ${t("words")} · ${(h.processing_ms / 1000).toFixed(1)} s</span></div>
      ${open ? compare : `<div class="text">${esc(h.cleaned)}</div>`}
    </div>
    <div class="row" style="flex:0 0 auto">
      <button class="btn" data-compare="${h.id}">${open ? t("hide") : t("compare")}</button>
      <button class="btn ghost" data-copy="${h.id}">${t("copy")}</button>
    </div>
  </div>`;
}

// ---------- Scratchpad ----------

const NOTE_RULES = " Keep the original language unless asked to translate. Keep every fact, name and number. Reply with the result only, no comments.";
const NOTE_AI: Record<string, [Key, string]> = {
  tidy: ["notesTidy", "Clean up this note: fix grammar, punctuation and paragraphs, remove repetition and filler." + NOTE_RULES],
  bullets: ["notesBullets", "Turn this note into a clear bullet list (use '• '), grouping related points." + NOTE_RULES],
  summary: ["notesSummary", "Summarize this note in a few short sentences." + NOTE_RULES],
  translate: ["notesTranslate", "If the text is Polish, translate it to natural English; otherwise translate it to natural Polish. Keep the formatting. Reply with the translation only."],
  email: ["notesEmail", "Rewrite this note as a short, friendly, well-structured email with a greeting and sign-off." + NOTE_RULES],
};

async function loadNotes(sync = false) {
  notes = await invoke<Note[]>("get_notes");
  if (page === "notes" && !openNote) render();
  if (sync && signedIn()) {
    try { await invoke("sync_notes"); } catch { /* offline: local notes still work */ }
    notes = await invoke<Note[]>("get_notes");
    if (page === "notes" && !openNote) render();
  }
}

const currentNote = () => notes.find((n) => n.id === openNote);

function setNoteText(text: string) {
  if (!openNote) return;
  const id = openNote;
  const n = currentNote();
  if (n) { n.text = text; n.updated = Date.now() / 1000; }
  else notes.unshift({ id, text, updated: Date.now() / 1000, deleted: false });
  const box = document.getElementById("note-text") as HTMLTextAreaElement | null;
  if (box && box.value !== text) box.value = text;
  window.clearTimeout(noteSave);
  noteSave = window.setTimeout(() => { if (text.trim()) invoke("save_note", { id, text }); }, 300);
}

function focusNote() {
  const box = document.getElementById("note-text") as HTMLTextAreaElement | null;
  if (box) { box.focus(); box.setSelectionRange(box.value.length, box.value.length); }
}

async function closeNote() {
  const n = currentNote();
  window.clearTimeout(noteSave);
  if (n && n.text.trim()) await invoke("save_note", { id: n.id, text: n.text });
  else if (n) await invoke("delete_note", { id: n.id });
  openNote = null;
  await loadNotes(true);
}

async function noteAi(kind: string) {
  const n = currentNote();
  const spec = NOTE_AI[kind];
  if (!n || !spec || !n.text.trim() || noteBusy) return;
  noteBusy = true; noteMsg = ""; render();
  const before = n.text;
  try {
    const out = await invoke<string>("note_ai", { text: before, prompt: spec[1] });
    if (out.trim() && currentNote()?.text === before) { noteUndo = before; setNoteText(out.trim()); }
  } catch {
    noteMsg = t("notesFail");
  }
  noteBusy = false;
  render();
  focusNote();
}

function renderNotes(): string {
  if (openNote) {
    const n = currentNote();
    return `
    <div class="note-editor">
      <div class="row spread">
        <button class="btn ghost" data-note-back>‹ ${t("notesBack")}</button>
        <div class="row">
          <button class="btn ghost" data-note-copy>${t("notesCopy")}</button>
          <button class="btn ghost danger" data-note-del>${t("notesDelete")}</button>
        </div>
      </div>
      <div class="row ai-row">
        ${Object.entries(NOTE_AI).map(([k, [label]]) => `<button class="chip" data-note-ai="${k}" ${noteBusy ? "disabled" : ""}>✦ ${t(label)}</button>`).join("")}
        ${noteBusy ? `<span class="muted small">${t("notesWorking")}</span>` : ""}
        ${noteUndo !== null && !noteBusy ? `<button class="chip" data-note-undo>↶ ${t("notesUndo")}</button>` : ""}
        ${noteMsg ? `<span class="small" style="color:var(--record)">${esc(noteMsg)}</span>` : ""}
      </div>
      <textarea id="note-text" class="note-text" placeholder="${esc(t("notesPlaceholder"))}">${esc(n?.text ?? "")}</textarea>
      <p class="muted small">${t("notesHint", { key: keys(snap.settings.hotkey) })}</p>
    </div>`;
  }
  return `
  <div class="head"><h1>${t("notesTitle")}</h1><button class="btn primary" data-note-new>+ ${t("notesNew")}</button></div>
  ${notes.length === 0 ? `<div class="empty"><div class="empty-title">${t("notesEmpty")}</div><p class="muted">${t("notesEmptyLead")}</p></div>` : `
  <div class="notes-grid">
    ${notes.map((n) => {
      const lines = n.text.split("\n");
      const title = lines[0].trim() || t("notesNew");
      const rest = lines.slice(1).join(" ").trim();
      return `<button class="note-card" data-note-open="${esc(n.id)}">
        <span class="note-title">${esc(title)}</span>
        ${rest ? `<span class="note-body muted">${esc(rest.slice(0, 220))}</span>` : ""}
        <span class="caption muted">${ago(n.updated * 1000)}</span>
      </button>`;
    }).join("")}
  </div>`}`;
}

function renderHistory() {
  const q = query.toLowerCase();
  const items = q ? history.filter((h) => (h.cleaned + " " + h.raw + " " + h.app).toLowerCase().includes(q)) : history;
  return `
  <div class="head"><h1>${t("navHistory")}</h1>
    <div class="row"><input type="search" id="search" placeholder="${t("search")}" aria-label="${t("search")}" value="${esc(query)}" style="width:260px">
    <button class="btn danger" data-action="clear-history">${t("clearAll")}</button></div></div>
  <section class="card list">${items.length ? items.map((h) => itemHtml(h).replace(`data-copy="${h.id}">${t("copy")}</button>`, `data-copy="${h.id}">${t("copy")}</button><button class="btn ghost danger" data-del="${h.id}">${t("del")}</button>`)).join("") : `<div class="empty">${t("emptyHistory")}</div>`}</section>`;
}

let dictKind: DictEntry["kind"] = "word";
function renderDictionary() {
  const d = snap.dictionary;
  const help = dictKind === "word" ? t("kindWordHelp") : dictKind === "replace" ? t("kindReplaceHelp") : t("kindSnippetHelp");
  const kindLabel = (k: string) => (k === "word" ? t("kindWord") : k === "replace" ? t("kindReplace") : t("kindSnippet"));
  return `
  <div class="head"><div class="stack" style="gap:4px"><h1>${t("dictTitle")}</h1><p class="muted" style="max-width:640px">${t("dictLead")}</p></div></div>
  <form class="card stack" id="dict-form">
    <div class="row">
      <div class="seg" role="group" aria-label="${t("type")}">
        ${(["word", "replace", "snippet"] as const).map((k) => `<button type="button" data-kind="${k}" aria-pressed="${dictKind === k}">${kindLabel(k)}</button>`).join("")}
      </div>
      <span class="small muted">${help}</span>
    </div>
    <div class="row">
      <input type="text" name="from" placeholder="${t("from")}" aria-label="${t("from")}" style="flex:1 1 200px" required>
      ${dictKind === "word" ? "" : dictKind === "snippet"
        ? `<textarea name="to" rows="2" placeholder="${t("to")}" aria-label="${t("to")}" style="flex:2 1 300px" required></textarea>`
        : `<input type="text" name="to" placeholder="${t("to")}" aria-label="${t("to")}" style="flex:1 1 200px" required>`}
      <button class="btn primary" type="submit">${t("add")}</button>
    </div>
  </form>
  ${d.length ? `<table class="t"><thead><tr><th style="width:30%">${t("from")}</th><th style="width:40%">${t("to")}</th><th style="width:12%">${t("type")}</th><th style="width:10%">${t("uses")}</th><th style="width:8%"></th></tr></thead><tbody>
    ${d.map((e, i) => `<tr><th scope="row">${esc(e.from)}</th><td class="muted" style="white-space:pre-wrap">${esc(e.to || "—")}</td><td><span class="chip">${kindLabel(e.kind)}</span></td><td>${e.uses}</td><td><button class="btn ghost danger" data-dict-del="${i}">${t("del")}</button></td></tr>`).join("")}
  </tbody></table>` : `<div class="card empty">${t("dictEmpty")}</div>`}`;
}

function renderModes() {
  const m = snap.modes.find((x) => x.id === selectedMode) ?? snap.modes[0];
  if (m) selectedMode = m.id;
  return `
  <div class="head"><div class="stack" style="gap:4px"><h1>${t("modesTitle")}</h1><p class="muted" style="max-width:640px">${t("modesLead")}</p></div>
    <div class="row"><button class="btn" data-action="reset-modes">${t("resetModes")}</button><button class="btn" data-action="new-mode">${t("newMode")}</button></div></div>
  ${snap.settings.llm_enabled ? "" : `<div class="banner warn">${t("modesNeedLlm")}</div>`}
  <div class="modes">
    <div class="modelist">${snap.modes.map((x) => `<button data-mode="${esc(x.id)}" aria-current="${x.id === selectedMode}"><strong>${esc(x.name)}</strong><div class="small muted">${esc(x.apps.slice(0, 5).join(", ") || "—")}</div></button>`).join("")}</div>
    ${m ? `<form class="card editor stack" id="mode-form" style="padding:20px 24px;gap:16px">
      <label class="field"><span>${t("modeName")}</span><input type="text" name="name" value="${esc(m.name)}"></label>
      <label class="field"><span>${t("modeApps")}</span><input type="text" name="apps" value="${esc(m.apps.join(", "))}"></label>
      <div class="row" style="gap:24px">
        <div class="stack" style="gap:6px"><strong>${t("formality")}</strong>
          <div class="seg" role="radiogroup" aria-label="${t("formality")}">
            ${(["formal", "informal", "keep"] as const).map((f) => `<button type="button" role="radio" data-formality="${f}" aria-pressed="${m.formality === f}" aria-checked="${m.formality === f}">${t(f)}</button>`).join("")}
          </div></div>
        <label class="toggle" style="align-self:flex-end"><input type="checkbox" name="shorten" ${m.shorten ? "checked" : ""}>${t("shorten")}</label>
      </div>
      <label class="field"><span>${t("modePrompt")}</span><textarea class="mono" name="prompt" rows="4">${esc(m.prompt)}</textarea></label>
      <div class="row spread">${m.builtin ? "<span></span>" : `<button type="button" class="btn danger" data-action="delete-mode">${t("deleteMode")}</button>`}
        <button class="btn primary" type="submit">${t("save")}</button></div>
    </form>` : ""}
  </div>`;
}

function shortcutRow(field: "hotkey" | "command_hotkey" | "compare_hotkey", label: Key) {
  const v = snap.settings[field];
  const rec = recordingField === field;
  return `<div class="row spread" style="padding:8px 0;border-bottom:1px solid var(--line)"><span>${t(label)}</span>
    <span class="row">${rec ? `<span class="muted">${t("pressKeys")}</span>` : keys(v)}
    <button class="btn" data-record="${field}">${t("record")}</button></span></div>`;
}

function modelRows(kind: "speech" | "rewrite") {
  const s = snap.settings;
  const current = kind === "speech" ? s.speech_model : s.rewrite_model;
  return snap.models.filter((m) => m.kind === kind).map((m) => {
    const prog = downloads[m.id];
    const inUse = current === m.id;
    const size = m.size_mb >= 1000 ? `${(m.size_mb / 1000).toFixed(1)} GB` : `${m.size_mb} ${t("mb")}`;
    return `<div class="stack" style="gap:6px;padding:8px 0;border-bottom:1px solid var(--line)">
      <div class="row spread"><div><strong>${esc(m.name)}</strong> <span class="muted small">· ${size}</span><div class="small muted">${esc(m.note)}</div></div>
      <div class="row">${prog !== undefined ? `<span class="small muted">${t("downloading")} ${Math.round(prog * 100)}%</span>`
        : m.downloaded ? (inUse ? `<span class="chip brand">${t("active")}</span>` : `<button class="btn" data-use-model="${m.id}" data-model-kind="${kind}">${t("use")}</button>`)
        : `<button class="btn ${inUse ? "primary" : ""}" data-download="${m.id}">${t("download")}</button>`}</div></div>
      ${prog !== undefined ? `<div class="progress"><i style="width:${Math.round(prog * 100)}%"></i></div>` : ""}
    </div>`;
  }).join("");
}

function engineSection() {
  const s = snap.settings;
  return `<section class="card stack"><h2>${t("engineTitle")}</h2>
    <div class="row" style="align-items:stretch">
      <button class="choice big" data-engine="cloud" aria-pressed="${s.engine === "cloud"}"><div>${t("engineCloud")}</div><div class="small muted" style="font-weight:400">${t("engineCloudDesc")}</div></button>
      <button class="choice big" data-engine="private" aria-pressed="${s.engine === "private"}"><div>${t("enginePrivate")}</div><div class="small muted" style="font-weight:400">${t("enginePrivateDesc")}</div></button>
    </div>
    ${s.engine === "cloud" ? `
      <div class="row">
        <label class="field" style="flex:2 1 260px"><span>${t("cloudAddress")}</span><input type="text" id="cloud-url" value="${esc(s.cloud_url)}"></label>
        <label class="field" style="flex:1 1 180px"><span>${t("cloudCode")}</span><input type="password" id="cloud-code" value="${esc(s.cloud_code)}" autocomplete="off"></label>
      </div>
      <div class="row"><button class="btn" data-action="test-cloud" ${cloudTest.busy ? "disabled" : ""}>${cloudTest.busy ? t("testing") : t("test")}</button>
        ${cloudTest.ok ? `<span class="small" style="color:var(--success)">${t("cloudTestOk")} ${esc(cloudTest.ok)}</span>` : ""}
        ${cloudTest.err ? `<span class="small" style="color:var(--record)">${t("testFail")}${esc(cloudTest.err)}</span>` : ""}</div>
      <label class="toggle"><input type="checkbox" id="llm-enabled" ${s.llm_enabled ? "checked" : ""}><span>${t("cloudRewrite")}</span></label>
      <p class="small muted">${t("offlineNote")}</p>` : ""}
  </section>`;
}

function accountBlock() {
  const msg = account.msg ? `<div class="banner ${account.ok ? "ok" : "err"}">${esc(account.msg)}</div>` : "";
  if (signedIn()) {
    const item = (action: string, label: Key, cls = "") => `<button type="button" class="${cls}" data-action="${action}">${t(label)}</button>`;
    return `<div class="row spread"><div><div class="small muted">${account.busy ? t("accSyncing") : t("accSignedIn")}</div><strong>${esc(account.name || account.email || "")}</strong></div>
      <details class="menu"><summary aria-label="${t("accMenu")}" title="${t("accMenu")}"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><path d="M4 7h16M4 12h16M4 17h16"/></svg></summary><div class="menu-list">
        ${account.profile ? item("acc-details", "accDetails") : ""}
        <button type="button" data-action="acc-sync" ${account.busy ? "disabled" : ""}>${t("accSync")}</button>
        ${item("acc-manage", "accManage")}<hr>
        ${item("acc-contact", "accContact")}${item("acc-export", "accExport")}
        ${account.admin ? `<hr>${item("acc-admin", "accAdmin")}` : ""}<hr>
        ${item("acc-out", "accOut")}${item("acc-delete", "accDelete", "red")}
      </div></details></div>${msg}
      ${account.profile && account.details ? `<strong>${t("accDetails")}</strong><p class="small muted">${t("accOptional")}</p>
      <div class="row">
        <label class="field" style="flex:1 1 160px"><span>${t("accFirst")}</span><input type="text" data-profile="firstName" maxlength="80" autocomplete="given-name" value="${esc(account.profile.firstName)}"></label>
        <label class="field" style="flex:1 1 160px"><span>${t("accLast")}</span><input type="text" data-profile="lastName" maxlength="80" autocomplete="family-name" value="${esc(account.profile.lastName)}"></label>
        <label class="field" style="flex:1 1 160px"><span>${t("accBirthday")}</span><input type="date" data-profile="birthday" min="1900-01-01" value="${esc(account.profile.birthday)}"></label>
      </div>
      <div class="row"><button class="btn" data-action="acc-save" ${account.busy ? "disabled" : ""}>${t("accSave")}</button></div>` : ""}`;
  }
  return `<p class="small muted">${t("accLead")}</p>
    <div class="row"><button class="btn primary" data-action="acc-web" ${account.busy ? "disabled" : ""}>${account.busy ? t("accWaiting") : t("accWeb")}</button>
      <button class="btn" data-action="acc-web" data-acc-provider="google" ${account.busy ? "disabled" : ""}>${t("accGoogle")}</button>
      <button class="btn" data-action="acc-web" data-acc-provider="apple" ${account.busy ? "disabled" : ""}>${t("accApple")}</button></div>
    <div class="small muted">${t("accOr")}</div>
    <div class="row">
      <label class="field" style="flex:1 1 200px"><span>${t("accEmail")}</span><input type="email" id="acc-email" autocomplete="email"></label>
      ${account.codeSent ? "" : `<label class="field" style="flex:1 1 180px"><span>${t("accPassword")}</span><input type="password" id="acc-secret" autocomplete="off"></label>`}
    </div>
    <div class="row">${account.codeSent
      ? `<button class="btn" data-action="acc-send-code">${t("accSendCode")}</button>`
      : `<button class="btn primary" data-action="acc-signin">${t("accSignIn")}</button><button class="btn" data-action="acc-signup">${t("accSignUp")}</button><button class="btn" data-action="acc-send-code">${t("accSendCode")}</button>`}</div>
    ${msg}`;
}

function accountError(err: unknown): string {
  const e = String(err);
  if (e.includes("bad birthday")) return t("accBadDate");
  if (e.includes("too young")) return t("accTooYoung");
  if (e.includes("wrong-login")) return t("accWrong");
  if (e.includes("exists")) return t("accExists");
  if (e.includes("confirm-email")) return t("accConfirm");
  if (e.includes("bad-code")) return t("accBadCode");
  if (e.includes("accounts-off")) return t("accOff");
  if (e.includes("timeout")) return t("accTimeout");
  return t("accFail");
}

async function accountAction(kind: string, el: HTMLElement) {
  const email = (document.getElementById("acc-email") as HTMLInputElement | null)?.value.trim() ?? "";
  const secret = (document.getElementById("acc-secret") as HTMLInputElement | null)?.value ?? "";
  const keepEmail = email;
  const run = async (work: () => Promise<unknown>, okMsg?: string) => {
    account = { ...account, busy: true, msg: undefined }; render();
    try { await work(); account = { ...account, busy: false, ok: true, msg: okMsg }; await refresh(); }
    catch (err) { account = { ...account, busy: false, ok: String(err).includes("confirm-email"), msg: accountError(err) }; render(); }
    const box = document.getElementById("acc-email") as HTMLInputElement | null;
    if (box && keepEmail) box.value = keepEmail;
  };
  switch (kind) {
    case "acc-web": return run(() => invoke("account_web_login", { provider: el.dataset.accProvider ?? null }));
    case "acc-signin": return run(() => invoke("account_sign_in", { email, password: secret }));
    case "acc-signup": return run(() => invoke("account_sign_up", { email, password: secret }));
    case "acc-send-code": return run(async () => {
      await invoke("account_send_code", { email });
      account = { ...account, codeSent: true, ok: true, msg: t("accCodeSent") }; render();
      const box = document.getElementById("acc-email") as HTMLInputElement | null;
      if (box) box.value = keepEmail;
      // Waits until the link in the email is tapped (on any device).
      try { await invoke("account_verify", { email, code: "" }); } finally { account.codeSent = false; }
    });
    case "acc-sync": return run(() => invoke("account_sync"), t("accSynced"));
    case "acc-out": await invoke("account_sign_out"); account = {}; return refresh();
    case "acc-save": return run(async () => { await invoke("account_save_profile", { profile: account.profile }); account.name = fullName(account.profile); }, t("accSaved"));
    case "acc-details": account.details = !account.details; account.msg = undefined; return render();
    case "acc-manage": case "acc-admin": case "acc-contact": case "acc-export": case "acc-delete": {
      const pages: Record<string, string> = { "acc-admin": "/admin.html", "acc-contact": "/account.html#contact", "acc-export": "/account.html#account", "acc-delete": "/account.html#delete" };
      return invoke("open_url", { url: snap.settings.cloud_url.replace(/\/v1\/?$/, "") + (pages[kind] ?? "/account.html") });
    }
  }
}

function renderSettings() {
  const s = snap.settings;
  return `
  <div class="head"><h1>${t("settingsTitle")}</h1></div>
  <section class="card stack"><h2>${t("accTitle")}</h2>${accountBlock()}</section>
  ${engineSection()}

  <section class="card stack"><h2>${t("sGeneral")}</h2>
    <div class="row" style="gap:24px">
      <label class="field"><span>${t("uiLang")}</span><select id="ui-lang">${uiLangOptions(s.ui_language)}</select></label>
      <div class="field"><span style="font-weight:600">${t("dictLang")}</span>${langSwitch()}</div>
    </div>
  </section>

  <section class="card stack" style="gap:4px"><h2>${t("sShortcuts")}</h2>
    ${shortcutRow("hotkey", "scDictate")}${shortcutRow("command_hotkey", "scCommand")}${shortcutRow("compare_hotkey", "scCompare")}
  </section>

  ${s.engine === "private" ? `
  <section class="card stack" id="models"><h2>${t("sSpeech")}</h2>
    ${modelRows("speech")}
  </section>

  <section class="card stack"><h2>${t("sRewrite")}</h2>
    <p class="muted small">${t("rewriteLead")}</p>
    <label class="toggle"><input type="checkbox" id="llm-enabled" ${s.llm_enabled ? "checked" : ""}><span>${t("rewriteOn")}</span></label>
    <div class="seg" role="group" aria-label="${t("sRewrite")}" style="align-self:flex-start">
      <button data-provider="builtin" aria-pressed="${s.rewrite_provider === "builtin"}">${t("providerBuiltin")}</button>
      <button data-provider="custom" aria-pressed="${s.rewrite_provider === "custom"}">${t("providerCustom")}</button>
    </div>
    ${s.rewrite_provider === "builtin" ? `
      <p class="small">${t("builtinLead")}</p>
      ${modelRows("rewrite")}
      <div class="row small"><span class="dot ${snap.engine_running ? "" : "cloud"}"></span>${snap.engine_running ? t("engineRunning") : t("engineIdle")}</div>
    ` : `
      <p class="small">${t("customLead")}</p>
      <div class="row">
        <label class="field" style="flex:2 1 260px"><span>${t("endpoint")}</span><input type="text" id="llm-endpoint" value="${esc(s.llm_endpoint)}"></label>
        <label class="field" style="flex:1 1 160px"><span>${t("model")}</span><input type="text" id="llm-model" value="${esc(s.llm_model)}"></label>
      </div>
      <label class="field"><span>${t("apiKey")}</span><input type="password" id="llm-key" value="${esc(s.llm_api_key)}"></label>
      <p class="small muted">${t("ollamaTip")}</p>
      <label class="toggle"><input type="checkbox" id="cloud-boost" ${s.cloud_boost ? "checked" : ""}><span><strong>${t("cloudBoost")}</strong><br><span class="small muted">${t("cloudBoostHelp")}</span></span></label>
    `}
    <div class="row"><button class="btn" data-action="test-llm" ${llmTest.busy ? "disabled" : ""}>${llmTest.busy ? t("testing") : t("test")}</button>
      ${llmTest.ok ? `<span class="small" style="color:var(--success)">${t("testOk")} ${esc(llmTest.ok)}</span>` : ""}
      ${llmTest.err ? `<span class="small" style="color:var(--record)">${t("testFail")}${esc(llmTest.err)}</span>` : ""}</div>
  </section>

` : ""}
  <section class="card stack"><h2>${t("sOther")}</h2>
    <label class="toggle"><input type="checkbox" id="fillers" ${s.remove_fillers ? "checked" : ""}><span>${t("fillers")}</span></label>
    <label class="toggle"><input type="checkbox" id="autostart" ${s.autostart ? "checked" : ""}><span>${t("autostart")}</span></label>
  </section>

  <section class="card stack"><h2>${t("sPrivacy")}</h2>
    <p class="small muted">${t("privacyLead")}</p>
    <code class="small" style="font-family:var(--font-mono);word-break:break-all">${esc(snap.data_dir)}</code>
    <p class="small">${t("sentEver")} <strong>${fmt(s.bytes_sent)} ${t("bytes")}</strong></p>
    <div class="row"><button class="btn" data-action="open-folder">${t("openFolder")}</button><button class="btn danger" data-action="wipe">${t("wipe")}</button></div>
  </section>`;
}

// ---------- onboarding ----------
function renderOnboarding() {
  const s = snap.settings;
  const model = snap.models.find((m) => m.id === s.speech_model)!;
  const prog = downloads[model.id];
  const stepReady = s.engine === "cloud" ? (s.cloud_code.trim() !== "" || signedIn()) : model.downloaded;
  const dots = [0, 1, 2, 3, 4].map((i) => `<i class="${i === obStep ? "on" : ""}"></i>`).join("");
  let body = "";
  if (obStep === 0) {
    body = `<h1 class="display">${t("obWelcome")}</h1><p class="muted" style="font-size:15px;line-height:22px">${t("obWelcomeLead")}</p>
      <strong>${t("obLangQ")}</strong>
      ${langSwitch()}
      <label class="row"><span class="small muted">${t("uiLang")}:</span><select id="ui-lang">${uiLangOptions(s.ui_language)}</select></label>`;
  } else if (obStep === 1) {
    const rewrite = snap.models.filter((m) => m.kind === "rewrite");
    const rw = rewrite.find((m) => m.id === s.rewrite_model) ?? rewrite[0];
    const rwProg = rw ? downloads[rw.id] : undefined;
    const privateBlock = `
      <div class="card stack" style="gap:8px"><strong>${esc(model.name)}</strong><div class="small muted">${esc(model.note)}</div>
      ${model.downloaded ? `<div class="banner ok">${t("obModelDone")}</div>`
        : prog !== undefined ? `<div class="progress"><i style="width:${Math.round(prog * 100)}%"></i></div><span class="small muted">${t("downloading")} ${Math.round(prog * 100)}%</span>`
        : `<button class="btn primary" data-download="${model.id}" style="align-self:flex-start;height:40px">${t("download")} · ${model.size_mb} MB</button>`}</div>
      ${rw ? `<div class="card stack" style="gap:8px"><strong>${t("obRewrite")}: ${esc(rw.name)}</strong><div class="small muted">${t("obRewriteLead")}</div>
        ${rw.downloaded ? `<div class="banner ok">${t("obModelDone")}</div>`
          : rwProg !== undefined ? `<div class="progress"><i style="width:${Math.round(rwProg * 100)}%"></i></div><span class="small muted">${t("downloading")} ${Math.round(rwProg * 100)}%</span>`
          : `<button class="btn" data-download="${rw.id}" style="align-self:flex-start;height:40px">${t("download")} · ${(rw.size_mb / 1000).toFixed(1)} GB</button>`}</div>` : ""}`;
    const cloudBlock = `${accountBlock()}
      <p class="small muted">${t("accBeta")}</p>
      <div class="row">
        <label class="field" style="flex:1 1 200px"><span>${t("cloudCode")}</span><input type="password" id="cloud-code" value="${esc(s.cloud_code)}" autocomplete="off"></label>
        <button class="btn" data-action="test-cloud" style="align-self:flex-end;height:34px">${cloudTest.busy ? t("testing") : t("test")}</button>
      </div>
      ${cloudTest.ok ? `<div class="banner ok">${t("cloudTestOk")} ${esc(cloudTest.ok)}</div>` : ""}
      ${cloudTest.err ? `<div class="banner err">${t("testFail")}${esc(cloudTest.err)}</div>` : ""}`;
    body = `<h1 class="title">${t("obEngine")}</h1><p class="muted">${t("obEngineLead")}</p>
      <div class="row" style="align-items:stretch">
        <button class="choice big" data-engine="cloud" aria-pressed="${s.engine === "cloud"}"><div>${t("engineCloud")}</div><div class="small muted" style="font-weight:400">${t("engineCloudDesc")}</div></button>
        <button class="choice big" data-engine="private" aria-pressed="${s.engine === "private"}"><div>${t("enginePrivate")}</div><div class="small muted" style="font-weight:400">${t("enginePrivateDesc")}</div></button>
      </div>
      ${s.engine === "cloud" ? cloudBlock : privateBlock}`;
  } else if (obStep === 2) {
    body = `<h1 class="title">${t("obMic")}</h1><p class="muted">${t("obMicLead")}</p>
      <button class="btn" data-action="mic-check" style="align-self:flex-start;height:40px">${t("obMicBtn")}</button>
      ${obMic.error ? `<div class="banner err">${t("obMicErr")}${esc(obMic.error)}</div>`
        : obMic.level !== undefined ? `<div class="banner ${obMic.level > 0.01 ? "ok" : "warn"}">${obMic.level > 0.01 ? t("obMicOk") : t("obMicQuiet")}</div>` : ""}
      ${snap.platform === "macos" ? `<p class="small muted">${t("obMacPerms")}</p>` : ""}`;
  } else if (obStep === 3) {
    body = `<h1 class="title">${t("obTry")}</h1><p class="muted">${t("obTryLead", { key: keys(s.hotkey) })}</p>
      <textarea rows="3" aria-label="${t("obTry")}"></textarea>`;
  } else {
    body = `<h1 class="title">${t("obPrivacy")}</h1>
      <div class="checks"><div><b>✓</b><span>${t("obP1")}</span></div><div><b>✓</b><span>${t("obP2")}</span></div><div><b>✓</b><span>${t("obP3")}</span></div></div>`;
  }
  return `<div class="ob-wrap"><div class="ob">
    <div class="row spread"><div class="brand"><span class="mark" aria-hidden="true"><svg viewBox="8 8 84 84"><path d="M66.3 33.7A23 23 0 1 0 73 50"/><circle cx="50" cy="50" r="9"/></svg></span>${t("appName")}</div>
      <div class="dots" aria-label="${obStep + 1}/5">${dots}</div></div>
    ${body}
    <div class="row spread"><button class="btn" data-ob="back" ${obStep === 0 ? "disabled" : ""} style="height:40px">${t("back")}</button>
      <div class="row">${obStep === 1 && !stepReady ? `<button class="btn ghost" data-ob="next">${t("skip")}</button>` : ""}
      <button class="btn primary" data-ob="${obStep === 4 ? "finish" : "next"}" style="height:40px" ${obStep === 1 && !stepReady ? "disabled" : ""}>${obStep === 4 ? t("start") : t("next")}</button></div></div>
  </div></div>`;
}

// ---------- events ----------
// The account menu closes after a choice, a click outside, or Escape.
document.addEventListener("click", (e) => {
  const el = e.target as HTMLElement;
  document.querySelectorAll<HTMLDetailsElement>("details.menu[open]").forEach((m) => { if (!m.contains(el) || el.closest(".menu-list button")) m.open = false; });
}, true);
document.addEventListener("keydown", (e) => {
  const m = document.querySelector<HTMLDetailsElement>("details.menu[open]");
  if (e.key === "Escape" && m) { m.open = false; m.querySelector("summary")?.focus(); }
});
app.addEventListener("click", async (e) => {
  const el = (e.target as HTMLElement).closest("button") as HTMLButtonElement | null;
  if (!el) return;
  const d = el.dataset;
  if (d.nav) {
    page = d.nav as Page; flash = null; openNote = null; render();
    if (page === "settings" && signedIn()) void loadAccount();
    if (page === "notes") loadNotes(true);
    return;
  }
  if (d.noteOpen) { openNote = d.noteOpen; noteUndo = null; noteMsg = ""; render(); focusNote(); return; }
  if (d.noteNew !== undefined) { openNote = crypto.randomUUID(); noteUndo = null; noteMsg = ""; render(); focusNote(); return; }
  if (d.noteBack !== undefined) { await closeNote(); return; }
  if (d.noteDel !== undefined && openNote) {
    await invoke("delete_note", { id: openNote }); openNote = null; await loadNotes(true); return;
  }
  if (d.noteCopy !== undefined) { await navigator.clipboard.writeText(currentNote()?.text ?? ""); el.textContent = t("copied"); return; }
  if (d.noteUndo !== undefined && openNote && noteUndo !== null) { setNoteText(noteUndo); noteUndo = null; render(); return; }
  if (d.noteAi && openNote) { await noteAi(d.noteAi); return; }
  if (d.spoken) { await toggleSpoken(d.spoken); return; }
  if (d.uiLang) { await saveSettings({ ui_language: d.uiLang }); return; }
  if (d.compare) { const id = Number(d.compare); openCompare.has(id) ? openCompare.delete(id) : openCompare.add(id); render(); return; }
  if (d.copy) {
    const h = history.find((x) => x.id === Number(d.copy));
    if (h) { await navigator.clipboard.writeText(h.cleaned); el.textContent = t("copied"); }
    return;
  }
  if (d.del) { await invoke("delete_history_item", { id: Number(d.del) }); history = history.filter((h) => h.id !== Number(d.del)); render(); return; }
  if (d.kind) { dictKind = d.kind as DictEntry["kind"]; render(); return; }
  if (d.dictDel) { snap.dictionary.splice(Number(d.dictDel), 1); await invoke("save_dictionary", { dictionary: snap.dictionary }); render(); return; }
  if (d.mode) { selectedMode = d.mode; render(); return; }
  if (d.formality) {
    const m = snap.modes.find((x) => x.id === selectedMode);
    if (m) { m.formality = d.formality; await invoke("save_modes", { modes: snap.modes }); render(); }
    return;
  }
  if (d.record) { recordingField = d.record; render(); return; }
  if (d.download) { downloads[d.download] = 0; render(); await invoke("download_model", { id: d.download }); return; }
  if (d.useModel) { await saveSettings(d.modelKind === "rewrite" ? { rewrite_model: d.useModel } : { speech_model: d.useModel }); return; }
  if (d.engine) { cloudTest = {}; await saveSettings({ engine: d.engine }); return; }
  if (d.provider) { llmTest = {}; await saveSettings({ rewrite_provider: d.provider }); return; }
  if (d.ob) {
    if (d.ob === "back") obStep = Math.max(0, obStep - 1);
    else if (d.ob === "next") obStep = Math.min(4, obStep + 1);
    else { await saveSettings({ onboarded: true }); return; }
    render();
    return;
  }
  switch (d.action) {
    case "clear-history":
      if (confirm(t("confirmClear"))) { await invoke("clear_history"); history = []; render(); }
      break;
    case "reset-modes":
      snap.modes = await invoke<Mode[]>("reset_modes"); render();
      break;
    case "new-mode": {
      const id = "custom-" + Date.now();
      snap.modes.push({ id, name: t("newMode"), apps: [], prompt: "", formality: "keep", shorten: false, builtin: false });
      selectedMode = id;
      await invoke("save_modes", { modes: snap.modes }); render();
      break;
    }
    case "delete-mode":
      snap.modes = snap.modes.filter((m) => m.id !== selectedMode);
      selectedMode = snap.modes[0]?.id ?? "";
      await invoke("save_modes", { modes: snap.modes }); render();
      break;
    case "test-llm":
      llmTest = { busy: true }; render();
      try { llmTest = { ok: await invoke<string>("test_llm", { settings: readLlmFields() }) }; }
      catch (err) { llmTest = { err: String(err) }; }
      render();
      break;
    case "test-cloud": {
      const url = (document.getElementById("cloud-url") as HTMLInputElement | null)?.value.trim() ?? snap.settings.cloud_url;
      const code = (document.getElementById("cloud-code") as HTMLInputElement | null)?.value.trim() ?? snap.settings.cloud_code;
      await saveSettings({ cloud_url: url, cloud_code: code });
      cloudTest = { busy: true }; render();
      try { cloudTest = { ok: await invoke<string>("test_cloud", { settings: { ...snap.settings, cloud_url: url, cloud_code: code } }) }; }
      catch (err) { cloudTest = { err: String(err) }; }
      render();
      break;
    }
    case "open-folder":
      await invoke("open_data_folder");
      break;
    case "acc-web": case "acc-signin": case "acc-signup": case "acc-send-code": case "acc-sync": case "acc-out": case "acc-manage": case "acc-save": case "acc-admin": case "acc-details": case "acc-contact": case "acc-export": case "acc-delete":
      await accountAction(d.action!, el);
      break;
    case "wipe":
      if (confirm(t("confirmWipe"))) { await invoke("wipe_all"); await refresh(); }
      break;
    case "mic-check":
      obMic = {}; el.disabled = true;
      try { obMic = { level: await invoke<number>("mic_check", { ms: 1500 }) }; }
      catch (err) { obMic = { error: String(err) }; }
      render();
      break;
  }
});

function readLlmFields(): Settings {
  const v = (id: string) => (document.getElementById(id) as HTMLInputElement | null)?.value ?? "";
  const c = (id: string) => (document.getElementById(id) as HTMLInputElement | null)?.checked ?? false;
  const has = (id: string) => document.getElementById(id) !== null;
  const s = snap.settings;
  return {
    ...s,
    llm_enabled: has("llm-enabled") ? c("llm-enabled") : s.llm_enabled,
    llm_endpoint: has("llm-endpoint") ? v("llm-endpoint").trim() : s.llm_endpoint,
    llm_model: has("llm-model") ? v("llm-model").trim() : s.llm_model,
    llm_api_key: has("llm-key") ? v("llm-key") : s.llm_api_key,
    cloud_boost: has("cloud-boost") ? c("cloud-boost") : s.cloud_boost,
  };
}

app.addEventListener("change", async (e) => {
  const el = e.target as HTMLInputElement;
  if (el.id === "ui-lang") return saveSettings({ ui_language: el.value });
  if (el.id === "speech-lang") return saveSettings({ language: el.value });
  if (["llm-enabled", "llm-endpoint", "llm-model", "llm-key", "cloud-boost"].includes(el.id)) {
    const f = readLlmFields();
    return saveSettings({ llm_enabled: f.llm_enabled, llm_endpoint: f.llm_endpoint, llm_model: f.llm_model, llm_api_key: f.llm_api_key, cloud_boost: f.cloud_boost });
  }
  if (el.id === "cloud-url") return saveSettings({ cloud_url: el.value.trim() });
  if (el.id === "cloud-code") { cloudTest = {}; return saveSettings({ cloud_code: el.value.trim() }); }
  if (el.id === "fillers") return saveSettings({ remove_fillers: el.checked });
  if (el.id === "autostart") return saveSettings({ autostart: el.checked });
});

app.addEventListener("input", (e) => {
  const el = e.target as HTMLInputElement;
  if (el.id === "note-text") { setNoteText(el.value); return; }
  if (el.dataset.profile && account.profile) { account.profile[el.dataset.profile as keyof Profile] = el.value; return; }
  if (el.id === "cloud-code") {
    // Enable "Next" in onboarding while typing; the value is saved on change.
    snap.settings.cloud_code = el.value.trim();
    const next = document.querySelector<HTMLButtonElement>('button[data-ob="next"].primary');
    if (next) next.disabled = snap.settings.cloud_code === "";
    return;
  }
  if (el.id === "search") {
    query = el.value;
    const pos = el.selectionStart;
    render();
    const again = document.getElementById("search") as HTMLInputElement;
    again.focus();
    if (pos !== null) again.setSelectionRange(pos, pos);
  }
});

app.addEventListener("submit", async (e) => {
  e.preventDefault();
  const form = e.target as HTMLFormElement;
  const data = new FormData(form);
  if (form.id === "dict-form") {
    const from = String(data.get("from") ?? "").trim();
    const to = String(data.get("to") ?? "").trim();
    if (!from || (dictKind !== "word" && !to)) return;
    snap.dictionary.unshift({ kind: dictKind, from, to: dictKind === "word" ? "" : to, uses: 0 });
    await invoke("save_dictionary", { dictionary: snap.dictionary });
    render();
  }
  if (form.id === "mode-form") {
    const m = snap.modes.find((x) => x.id === selectedMode);
    if (!m) return;
    m.name = String(data.get("name") ?? m.name).trim() || m.name;
    m.apps = String(data.get("apps") ?? "").split(",").map((a) => a.trim().toLowerCase()).filter(Boolean);
    m.prompt = String(data.get("prompt") ?? "");
    m.shorten = data.get("shorten") === "on";
    await invoke("save_modes", { modes: snap.modes });
    flash = { kind: "ok", text: t("saved") };
    render();
    setTimeout(() => { flash = null; render(); }, 1500);
  }
});

// Shortcut recorder: turns a key press into "CommandOrControl+Shift+Space".
window.addEventListener("keydown", async (e) => {
  if (!recordingField) return;
  e.preventDefault();
  if (["Shift", "Control", "Alt", "Meta"].includes(e.key)) return;
  if (e.key === "Escape") { recordingField = null; render(); return; }
  const mac = snap.platform === "macos";
  const parts: string[] = [];
  if ((mac && e.metaKey) || (!mac && e.ctrlKey)) parts.push("CommandOrControl");
  if (mac && e.ctrlKey) parts.push("Control");
  if (!mac && e.metaKey) parts.push("Super");
  if (e.altKey) parts.push("Alt");
  if (e.shiftKey) parts.push("Shift");
  if (parts.length === 0) return; // a global shortcut needs at least one modifier
  parts.push(e.code);
  const field = recordingField as "hotkey" | "command_hotkey" | "compare_hotkey";
  recordingField = null;
  await saveSettings({ [field]: parts.join("+") } as Partial<Settings>);
});

// ---------- backend events ----------
listen<{ id: string; progress: number }>("model-progress", (e) => { downloads[e.payload.id] = e.payload.progress; render(); });
listen<{ id: string }>("model-done", async (e) => {
  delete downloads[e.payload.id];
  const m = snap.models.find((x) => x.id === e.payload.id);
  await saveSettings(m?.kind === "rewrite" ? { rewrite_model: e.payload.id } : { speech_model: e.payload.id });
  await refresh();
});
listen("engine-changed", () => refresh());
listen<{ id: string; error: string }>("model-error", (e) => { delete downloads[e.payload.id]; flash = { kind: "err", text: e.payload.error }; render(); });
listen("history-updated", async () => {
  history = await invoke<HistoryItem[]>("get_history");
  // Don't redraw an open note: the text was just dictated into it.
  if (!(page === "notes" && openNote)) render();
});
listen("open-compare", async () => {
  history = await invoke<HistoryItem[]>("get_history");
  if (history[0]) openCompare.add(history[0].id);
  page = "history"; render();
});
listen("need-code", () => { page = "settings"; flash = { kind: "warn", text: t("needAccount") }; render(); });
listen("account-changed", () => refresh());
listen("need-model", () => { page = "settings"; flash = { kind: "warn", text: t("needModel") }; render(); });

refresh();
