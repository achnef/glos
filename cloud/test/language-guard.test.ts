import { test } from "node:test";
import assert from "node:assert/strict";
import { offTarget, parseLanguages, retryLanguage } from "../lib/language-guard.ts";

const plEnFr = ["pl", "en", "fr"];

test("Polish heard as Hindi (Devanagari) is caught", () => {
  assert.equal(offTarget("तो यह पॉल स्के गो", null, plEnFr), true);
});

test("model's own guess outside the person's languages is caught", () => {
  assert.equal(offTarget("Deu vizelinha fincuiar, Baljo.", "pt", plEnFr), true);
  assert.equal(offTarget("Jeshka Pölzer, Vytgos.", "de", plEnFr), true);
  assert.equal(offTarget("anything", "hi", plEnFr), true);
});

test("the person's own languages pass", () => {
  assert.equal(offTarget("Bonjour la famille.", "fr", plEnFr), false);
  assert.equal(offTarget("Hello everyone.", "en", plEnFr), false);
  assert.equal(offTarget("Cześć, co robisz?", "pl", plEnFr), false);
  assert.equal(offTarget("Cześć, co robisz?", null, plEnFr), false);
});

test("Arabic (Tunisian) is left alone until Arabic is a choosable language", () => {
  assert.equal(offTarget("شنوة أحوالك اليوم", "ar", plEnFr), false);
  assert.equal(offTarget("شنوة أحوالك اليوم", null, plEnFr), false);
});

test("Cyrillic only for Ukrainian speakers", () => {
  assert.equal(offTarget("Привіт, як справи?", null, plEnFr), true);
  assert.equal(offTarget("Привіт, як справи?", "uk", ["pl", "uk"]), false);
});

test("a stray foreign letter in a long sentence is fine", () => {
  assert.equal(offTarget("Spotkanie z Ωmega jutro o dziesiątej w biurze", null, plEnFr), false);
});

test("no languages sent (older apps): never a retry", () => {
  assert.equal(offTarget("तो यह पॉल स्के गो", "hi", []), false);
});

test("retry uses the main language, else the first one", () => {
  assert.equal(retryLanguage("pl", plEnFr), "pl");
  assert.equal(retryLanguage("de", plEnFr), "pl");
  assert.equal(retryLanguage("", ["en", "pl"]), "en");
});

test("parseLanguages keeps known codes in order", () => {
  assert.deepEqual(parseLanguages("pl, EN,xx,pl,fr"), ["pl", "en", "fr"]);
  assert.deepEqual(parseLanguages(""), []);
});
