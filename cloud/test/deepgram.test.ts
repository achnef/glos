import { test } from "node:test";
import assert from "node:assert/strict";
import { deepgramForArabic, deepgramUrl, isPlainArabic } from "../lib/deepgram.ts";

test("Deepgram only with a key, and it can be switched off", () => {
  assert.equal(deepgramForArabic({}), false);
  assert.equal(deepgramForArabic({ DEEPGRAM_API_KEY: "k" }), true);
  assert.equal(deepgramForArabic({ DEEPGRAM_API_KEY: "k", GLOS_ARABIC_STT: "voxtral" }), false);
});

test("plain Arabic goes to Deepgram; mixed with French or English, or other languages, does not", () => {
  assert.equal(isPlainArabic("شنوة أحوالك اليوم؟ نجي بعد عشرة دقايق"), true);
  assert.equal(isPlainArabic("إن شاء الله نتقابلو غدوة"), true);
  assert.equal(isPlainArabic("نحب نمشي للـ réunion demain matin avec le client"), false);
  assert.equal(isPlainArabic("Cześć, będę za dziesięć minut"), false);
  assert.equal(isPlainArabic("ok"), false);
});

test("EU endpoint, Arabic Nova-3, opted out of model training, key terms", () => {
  const u = new URL(deepgramUrl(["Achref", "Głos"], "https://api.eu.deepgram.com/"));
  assert.equal(u.origin + u.pathname, "https://api.eu.deepgram.com/v1/listen");
  assert.equal(u.searchParams.get("model"), "nova-3");
  assert.equal(u.searchParams.get("language"), "ar");
  assert.equal(u.searchParams.get("mip_opt_out"), "true");
  assert.deepEqual(u.searchParams.getAll("keyterm"), ["Achref", "Głos"]);
});
