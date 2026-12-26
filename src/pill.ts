import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { t, setLang, keyParts } from "./i18n";
import "./tokens.css";

// The pill window is always on screen and click-through; when idle it draws nothing.
type PillState = { state: string; text: string; cloud: boolean };

const root = document.getElementById("pill")!;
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

const CHECK = `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M5 12l5 5 9-10"/></svg>`;

/** The Glosay G: its dot swells with the voice, and the G spins while Glosay writes.
 *  Esc cancels, releasing the shortcut inserts (the window itself is click-through). */
function voiceG(working: boolean, tag: string) {
  const esc = working ? "" : `<span class="badge">${t("pillEsc")}</span>`;
  return `${esc}<span class="g${working ? " working" : ""}" title="${working ? "" : t("pillDone")}"><svg viewBox="0 0 100 100" aria-hidden="true"><path d="M68.4 31.6A26 26 0 1 0 76 50"/><circle cx="50" cy="50" r="8"/></svg></span>${tag}`;
}

function render() {
  const s = current;
  let inner = "";
  let msg = true;
  switch (s.state) {
    case "listening":
    case "command": {
      const tag = s.state === "command" ? `<span class="badge">${t("pillCommand")}</span>` : sessionCloud ? "" : badge(false);
      msg = false;
      inner = voiceG(false, tag);
      break;
    }
    case "thinking":
    case "loading":
      msg = false;
      inner = voiceG(true, s.state === "loading" ? `<span class="badge">${t("pillLoading")}</span>` : "");
      break;
    case "inserted":
      inner = `<span class="strong" aria-hidden="true">${CHECK}</span><span class="label strong">${t("pillInserted")}</span><span class="label">${keyParts("Alt+Shift+Space", platform).join(" ")} ${t("pillCompare")}</span>${badge(s.cloud)}`;
      break;
    case "cancelled":
      inner = `<span class="label">${t("pillCancelled")}</span>`;
      break;
    case "empty":
      inner = `<span class="dot" style="background:var(--night-ink-faint)"></span><span class="label">${t("pillEmpty")}</span>`;
      break;
    case "error":
      inner = `<span class="dot" style="background:var(--night-record)"></span><span class="label strong">${s.text === "no-model" ? t("pillNoModel") : s.text === "no-code" ? t("pillNoCode") : escapeHtml(s.text).slice(0, 80)}</span>`;
      break;
    default:
      root.className = "pill hidden";
      root.innerHTML = "";
      return;
  }
  root.className = msg ? "pill" : "pill bare";
  root.innerHTML = inner;
}

function escapeHtml(s: string) {
  return s.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]!));
}

listen<PillState>("pill-state", async (e) => {
  if (e.payload.state === "listening" || e.payload.state === "command") {
    sessionCloud = e.payload.cloud;
    await loadSettings();
  }
  current = e.payload;
  render();
});

listen<number>("pill-level", (e) => {
  if (current.state !== "listening" && current.state !== "command") return;
  // Speech RMS is small; scale it up so normal speaking fills the G.
  const dot = root.querySelector<SVGCircleElement>(".g circle");
  if (dot) dot.style.transform = `scale(${(1 + Math.min(1, e.payload * 9) * 1.05).toFixed(2)})`;
});

loadSettings();
void hotkey;
render();
