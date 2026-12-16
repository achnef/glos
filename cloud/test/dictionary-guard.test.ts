import { test } from "node:test";
import assert from "node:assert/strict";
import { dictionaryWords, hintWords, restoreUnspoken } from "../lib/dictionary-guard.ts";

const system = "You clean up dictated text.\nWhen the speaker says one of these names or terms, spell it exactly like this (inflect it when grammar needs it). Never put one of them in place of a different word the speaker said, and never add digits or symbols to a spoken word: Achref05, Kowalczyk, S2S.";

test("reads dictionary words from the instructions and the vocab list", () => {
  assert.deepEqual(dictionaryWords(["Bielik"], system), ["Bielik", "Achref05", "Kowalczyk", "S2S"]);
});

test("a spoken first name is not turned into a dictionary username", () => {
  const said = "Cześć, co robić. Jestem Achref Nebzi, pracuję w Atos.";
  assert.equal(restoreUnspoken(said, "Cześć, co robić. Jestem Achref05 Nebzi, pracuję w Atos.", ["Achref05"]),
    "Cześć, co robić. Jestem Achref Nebzi, pracuję w Atos.");
});

test("keeps the entry when it was actually said", () => {
  assert.equal(restoreUnspoken("mój login to achref 05", "Mój login to Achref05.", ["Achref05"]), "Mój login to Achref05.");
});

test("leaves plain-letter entries and other words alone", () => {
  assert.equal(restoreUnspoken("pan kowalczyk", "Pan Kowalczyk.", ["Kowalczyk", "S2S"]), "Pan Kowalczyk.");
});


test("speech hints send letters only, so Achref is not heard as Achref05", () => {
  assert.deepEqual(hintWords(["Achref05", "Kowalczyk", "S2S", "e-mail", "achref", "Bielik"]), ["Achref", "Kowalczyk", "e-mail", "Bielik"]);
});
