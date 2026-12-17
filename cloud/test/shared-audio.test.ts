import { test } from "node:test";
import assert from "node:assert/strict";
import { audioFileName, chunkText, translatePrompt, wordCount } from "../lib/shared-audio.ts";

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
