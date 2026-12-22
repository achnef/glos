import { test } from "node:test";
import assert from "node:assert/strict";
import { foreignByWords, languageByWords, offTarget, parseLanguages, retryLanguage, translated } from "../lib/language-guard.ts";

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

test("Arabic heard as Arabic is always fine, chosen or not", () => {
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
  // A Polish speaker's wrong guess is retried in Polish, not Arabic.
  assert.equal(retryLanguage("pl", plEnFr, { text: "Deu vizelinha", language: "pt" }), "pl");
});

test("parseLanguages keeps known codes in order", () => {
  assert.deepEqual(parseLanguages("pl, EN,xx,pl,fr"), ["pl", "en", "fr"]);
  assert.deepEqual(parseLanguages("ar,fr"), ["ar", "fr"]);
  assert.deepEqual(parseLanguages(""), []);
});

const arFr = ["ar", "fr"];

test("Arabic misheard as Persian, Urdu, Hebrew or Maltese is caught and retried in Arabic", () => {
  for (const code of ["fa", "ur", "he", "mt"]) {
    assert.equal(offTarget("some text", code, arFr), true, code);
    assert.equal(retryLanguage("fr", arFr, { text: "some text", language: code }), "ar", code);
  }
});

test("Arabic written down as Maltese without a guess is caught and retried in Arabic", () => {
  const maltese = "jien u inti ħafna grazzi kif il li ta";
  assert.equal(offTarget(maltese, null, arFr), true);
  assert.equal(retryLanguage("fr", arFr, { text: maltese, language: null }), "ar");
});

test("Arabic script with a wrong guess retries in Arabic for Arabic speakers", () => {
  assert.equal(retryLanguage("fr", arFr, { text: "شنوة أحوالك اليوم", language: "fa" }), "ar");
});

test("French from an Arabic and French speaker passes; Arabic is a valid main language", () => {
  assert.equal(offTarget("Bonjour, je suis en retard, désolé.", "fr", arFr), false);
  // Main language Arabic, but the speech was misheard as German (Latin script): retry in English, not Arabic.
  assert.equal(retryLanguage("ar", ["ar", "en"], { text: "hallo und danke", language: "de" }), "en");
  assert.equal(retryLanguage("ar", ["ar", "en"], { text: "شنوة", language: "fa" }), "ar");
});

test("Polish written down as Portuguese without a guess is caught", () => {
  const pt = "eu não sei mas você está muito bem obrigado";
  assert.equal(foreignByWords(pt, ["pl", "en"]), "pt");
  assert.equal(offTarget(pt, null, ["pl", "en"]), true);
  assert.equal(retryLanguage("pl", ["pl", "en"], { text: pt, language: null }), "pl");
});

test("real Polish or English with no guess is not flagged", () => {
  assert.equal(offTarget("Cześć, będę za dziesięć minut, ale jeszcze muszę coś zrobić", null, ["pl", "en"]), false);
  assert.equal(offTarget("Hi, I will be there in ten minutes, thanks for waiting", null, ["pl", "en"]), false);
  // A mixed Polish-English sentence is not foreign.
  assert.equal(offTarget("Wyślij mi ten deck, please, i the numbers na jutro", null, ["pl", "en"]), false);
});

test("English with a wrong label is kept, not redone in Polish", () => {
  const en = "Hi, I will be there in ten minutes, thanks for waiting for me";
  for (const code of ["nl", "de", "cy"]) assert.equal(offTarget(en, code, ["pl", "en"]), false, code);
  assert.equal(offTarget("Cześć, jestem w domu i nie mam czasu", "cs", ["pl", "en"]), false);
});

test("English words in a wrong first try beat Polish as the main language", () => {
  assert.equal(retryLanguage("pl", ["pl", "en"], { text: "please send the vergadering", language: "nl" }), "en");
  assert.equal(retryLanguage("pl", ["pl", "en"], { text: "Jeshka Pölzer, Vytgos.", language: "de" }), "pl");
});

test("a clean-up that translated is caught", () => {
  const en = "um so I think we should move the meeting to Friday because the client is not ready";
  assert.equal(translated(en, "Myślę, że powinniśmy przenieść spotkanie na piątek, bo klient nie jest gotowy."), true);
  assert.equal(translated("can you send me the report for this week", "Wyślij mi raport z tego tygodnia."), true);
  assert.equal(translated("nie mam teraz czasu ale jutro jestem w biurze", "I don't have time now, but I will be in the office tomorrow."), true);
});

test("a normal clean-up passes, mixed speech too", () => {
  const en = "um so I think we should move the meeting to Friday because the client is not ready";
  assert.equal(translated(en, "I think we should move the meeting to Friday because the client is not ready."), false);
  assert.equal(translated(en, "We should move the meeting to Friday; the client is not ready."), false);
  assert.equal(translated("yyy nie mam teraz czasu ale jutro jestem w biurze", "Nie mam teraz czasu, ale jutro jestem w biurze."), false);
  assert.equal(translated("wyślij mi ten deck please i the numbers na jutro", "Wyślij mi ten deck, please, i the numbers na jutro."), false);
  assert.equal(languageByWords("ok"), null);
});
