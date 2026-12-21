import { test } from "node:test";
import assert from "node:assert/strict";
import { audioFileName, chunkText, estimateSeconds, estimateWords, firstWords, formatOfType, linkTarget, translatePrompt, wordCount } from "../lib/shared-audio.ts";
import { decide, wordsLeft } from "../lib/plans.ts";

test("WhatsApp and Telegram voice messages are sent as Ogg", () => {
  assert.equal(audioFileName("PTT-20261217-WA0003.opus", ""), "audio.ogg");
  assert.equal(audioFileName("voice.oga", ""), "audio.ogg");
  assert.equal(audioFileName("", "audio/ogg; codecs=opus"), "audio.ogg");
});

test("common recordings keep their format", () => {
  assert.equal(audioFileName("Nowe nagranie 12.m4a", ""), "audio.m4a");
  assert.equal(audioFileName("x.MP3", ""), "audio.mp3");
  assert.equal(audioFileName("", "audio/mpeg"), "audio.mp3");
  assert.equal(audioFileName("", "audio/x-wav"), "audio.wav");
  assert.equal(audioFileName("rec.flac", "application/octet-stream"), "audio.flac");
});

test("the name wins over a vague type; unknown formats are refused", () => {
  assert.equal(audioFileName("a.opus", "application/octet-stream"), "audio.ogg");
  assert.equal(audioFileName("notes.pdf", "application/pdf"), null);
  assert.equal(audioFileName("", ""), null);
  assert.equal(audioFileName("song.amr", "audio/amr"), null);
});

test("translation only into known languages", () => {
  assert.match(translatePrompt("de") ?? "", /German/);
  assert.match(translatePrompt("ar") ?? "", /Arabic/);
  assert.equal(translatePrompt("xx"), null);
  assert.equal(translatePrompt(""), null);
});

test("short text stays in one piece", () => {
  assert.deepEqual(chunkText("Cześć. Będę za 10 minut!"), ["Cześć. Będę za 10 minut!"]);
});

test("long text splits at sentence ends, keeping every word", () => {
  const sentence = "To jest zdanie testowe numer jeden dwa trzy.";
  const text = Array(300).fill(sentence).join(" ");
  const pieces = chunkText(text, 600);
  assert.ok(pieces.length > 1);
  for (const p of pieces.slice(0, -1)) assert.ok(wordCount(p) <= 600);
  for (const p of pieces) assert.ok(p.endsWith("."));
  assert.equal(pieces.reduce((n, p) => n + wordCount(p), 0), wordCount(text));
});

test("never more than the piece limit", () => {
  const text = Array(2000).fill("Słowo słowo słowo słowo.").join(" ");
  const pieces = chunkText(text, 100, 8);
  assert.equal(pieces.length, 8);
  assert.equal(pieces.reduce((n, p) => n + wordCount(p), 0), wordCount(text));
});

test("direct file links pass through as https", () => {
  assert.deepEqual(linkTarget("https://example.com/podcast/ep1.mp3"), { url: "https://example.com/podcast/ep1.mp3" });
  assert.deepEqual(linkTarget("http://example.com/a.mp4"), { url: "https://example.com/a.mp4" });
  assert.deepEqual(linkTarget("Posłuchaj: https://example.com/x.m4a."), { url: "https://example.com/x.m4a" });
});

test("Dropbox and Google Drive share links become direct downloads", () => {
  assert.deepEqual(linkTarget("https://www.dropbox.com/scl/fi/abc/talk.mp3?rlkey=k&dl=0"), { url: "https://www.dropbox.com/scl/fi/abc/talk.mp3?rlkey=k&dl=1" });
  assert.deepEqual(linkTarget("https://drive.google.com/file/d/1AbC-d_9/view?usp=sharing"),
    { url: "https://drive.usercontent.google.com/download?id=1AbC-d_9&export=download&confirm=t" });
});

test("video platforms are refused", () => {
  for (const l of ["https://www.youtube.com/watch?v=x", "https://youtu.be/x", "https://m.youtube.com/shorts/x", "https://vm.tiktok.com/x",
    "https://www.instagram.com/reel/x", "https://fb.watch/x", "https://open.spotify.com/episode/x"]) {
    assert.deepEqual(linkTarget(l), { error: "platform" }, l);
  }
});

test("local, odd or missing links are refused", () => {
  for (const l of ["", "no link here", "ftp://example.com/a.mp3", "https://localhost/a.mp3", "https://192.168.1.5/a.mp3",
    "https://user:pw@example.com/a.mp3", "https://intranet/a.mp3", "https://[::1]/a.mp3", "https://x.local/a.mp3"]) {
    assert.deepEqual(linkTarget(l), { error: "invalid" }, l);
  }
});

test("length estimates lean long", () => {
  // 1 MB of WhatsApp Opus ≈ 5.5 min; 1 hour of 64 kbps mp3 ≈ 28.8 MB.
  assert.equal(estimateSeconds(1_000_000, "ogg"), 334);
  assert.equal(estimateSeconds(28_800_000, "mp3"), 3600);
  assert.equal(estimateWords(3600), 9000);
  assert.equal(estimateWords(60), 150);
});

test("download types map to a format", () => {
  assert.equal(formatOfType("audio/mpeg"), "mp3");
  assert.equal(formatOfType("video/mp4"), "video");
  assert.equal(formatOfType("application/ogg"), "ogg");
  assert.equal(formatOfType("audio/x-something"), "m4a");
  assert.equal(formatOfType("text/html; charset=utf-8"), null);
});

test("text stops after n words, keeping spacing", () => {
  assert.equal(firstWords("Raz, dwa.\n\nTrzy cztery pięć", 3), "Raz, dwa.\n\nTrzy");
  assert.equal(firstWords("a b", 5), "a b");
  assert.equal(firstWords("a b", 0), "");
});

test("words left per plan", () => {
  const now = new Date("2026-12-15T12:00:00Z");
  const base = { kind: "user" as const, billing: true, now, since: now.getTime(), trialWords: 0, weekWords: 0, monthWords: 0 };
  assert.equal(wordsLeft(decide({ ...base, plan: "free", since: now.getTime() - 30 * 86_400_000, weekWords: 400 }, {}), {}), 600);
  assert.equal(wordsLeft(decide({ ...base, plan: "plus", monthWords: 120_000 }, {}), {}), 50_000); // slow mode still counts
  assert.equal(wordsLeft(decide({ ...base, plan: "plus", monthWords: 170_000 }, {}), {}), 0);
  assert.equal(wordsLeft(decide({ ...base, plan: "free", billing: false }, {}), {}), Infinity);
});
