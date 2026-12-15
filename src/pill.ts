import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { t, setLang, keyParts } from "./i18n";
import "./tokens.css";

// The pill window is always on screen and click-through; when idle it draws nothing.
type PillState = { state: string; text: string; cloud: boolean };

const root = document.getElementById("pill")!;
const BARS = 15;
let levels: number[] = new Array(BARS).fill(0.05);
let current: PillState = { state: "idle", text: "", cloud: false };
let hotkey = "CommandOrControl+Shift+Space";
let platform = "macos";
let sessionCloud = false;

async function loadSettings() {
  try {
    const s = await invoke<{ settings: { ui_language: string; hotkey: string }; platform: string }>("get_state");
    setLang(s.settings.ui_language);
    hotkey = s.settings.hotkey;
    platform = s.platform;
  } catch { /* keep defaults */ }
}

const badge = (cloud: boolean) =>
  `<span class="badge ${cloud ? "cloud" : ""}">${cloud ? t("pillCloud") : t("onDevice")}</span>`;

function wave(working = false) {
  return `<span class="wave${working ? " working" : ""}" aria-hidden="true">${levels
    .map((l, i) => `<i style="height:${working ? 6 : Math.round(4 + Math.min(1, l) * 22)}px;${working ? `animation-delay:${(i * 0.07).toFixed(2)}s` : ""}"></i>`)
    .join("")}</span>`;
}

const X = `<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg>`;
const CHECK = `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M5 12l5 5 9-10"/></svg>`;

/** ✕ · wave · ✓. Esc cancels, releasing the shortcut inserts (the pill itself is click-through). */
function listeningPill(working: boolean, tag: string) {
  const x = `<span class="x${working ? " dim" : ""}" title="Esc">${X}</span>`;
  const ok = `<span class="ok${working ? " dim" : ""}" title="${t("pillDone")}">${CHECK}</span>`;
  return `${x}${wave(working)}${tag}${ok}`;
}

function render() {
  const s = current;
  let inner = "";
  let msg = false;
  switch (s.state) {
    case "listening":
    case "command": {
      const tag = s.state === "command" ? `<span class="label">${t("pillCommand")}</span>` : sessionCloud ? "" : badge(false);
      inner = listeningPill(false, tag);
      break;
    }
    case "thinking":
    case "loading":
      inner = listeningPill(true, s.state === "loading" ? `<span class="label">${t("pillLoading")}</span>` : "");
      break;
    case "inserted":
      msg = true;
      inner = `<span class="strong" aria-hidden="true">${CHECK}</span><span class="label strong">${t("pillInserted")}</span><span class="label">${keyParts("Alt+Shift+Space", platform).join(" ")} ${t("pillCompare")}</span>${badge(s.cloud)}`;
      break;
    case "cancelled":
      msg = true;
      inner = `<span class="label">${t("pillCancelled")}</span>`;
      break;
    case "empty":
      msg = true;
      inner = `<span class="dot" style="background:var(--night-ink-faint)"></span><span class="label">${t("pillEmpty")}</span>`;
      break;
    case "error":
      msg = true;
      inner = `<span class="dot" style="background:var(--night-record)"></span><span class="label strong">${s.text === "no-model" ? t("pillNoModel") : s.text === "no-code" ? t("pillNoCode") : escapeHtml(s.text).slice(0, 80)}</span>`;
      break;
    default:
      root.className = "pill hidden";
      root.innerHTML = "";
      return;
  }
  root.className = msg ? "pill msg" : "pill";
  root.innerHTML = inner;
}

function escapeHtml(s: string) {
  return s.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]!));
}

listen<PillState>("pill-state", async (e) => {
  if (e.payload.state === "listening" || e.payload.state === "command") {
    levels = new Array(BARS).fill(0.05);
    sessionCloud = e.payload.cloud;
    await loadSettings();
  }
  current = e.payload;
  render();
});

listen<number>("pill-level", (e) => {
  if (current.state !== "listening" && current.state !== "command") return;
  // Speech RMS is small; scale it up so normal speaking fills the bars.
  levels = [...levels.slice(1), Math.min(1, e.payload * 9)];
  render();
});

loadSettings();
void hotkey;
render();
