import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { t, setLang, keyParts } from "./i18n";

// The pill window is always on screen and click-through; when idle it draws nothing.
type PillState = { state: string; text: string; cloud: boolean };

const root = document.getElementById("pill")!;
const BARS = 9;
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

function wave() {
  return `<span class="wave" aria-hidden="true">${levels.map((l) => `<i style="height:${Math.round(4 + Math.min(1, l) * 22)}px"></i>`).join("")}</span>`;
}

function render() {
  const s = current;
  let inner = "";
  switch (s.state) {
    case "listening":
    case "command":
      inner = `${wave()}<span class="tag">${s.state === "command" ? t("pillCommand") : s.text === "auto" ? "PL+EN" : (s.text || "").toUpperCase()}</span>${badge(sessionCloud)}`;
      break;
    case "thinking":
    case "loading":
      inner = `<span class="dots3" aria-hidden="true"><i></i><i></i><i></i></span><span class="label">${s.state === "loading" ? t("pillLoading") : t("pillThinking")}</span>${badge(sessionCloud)}`;
      break;
    case "inserted":
      inner = `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="#5cc27f" stroke-width="2.25" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M5 12l5 5 9-10"/></svg>
        <span class="label strong">${t("pillInserted")}</span><span class="label">${keyParts("Alt+Shift+Space", platform).join(" ")} ${t("pillCompare")}</span>${badge(s.cloud)}`;
      break;
    case "empty":
      inner = `<span class="dot" style="background:#a3a9b0"></span><span class="label">${t("pillEmpty")}</span>`;
      break;
    case "error":
      inner = `<span class="dot" style="background:#f06a6a"></span><span class="label strong">${s.text === "no-model" ? t("pillNoModel") : s.text === "no-code" ? t("pillNoCode") : escapeHtml(s.text).slice(0, 80)}</span>`;
      break;
    default:
      root.className = "pill hidden";
      root.innerHTML = "";
      return;
  }
  root.className = "pill";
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
