import { test } from "node:test";
import assert from "node:assert/strict";
import { inflectionRules, keepSpokenEndings } from "../lib/inflection.ts";

const ON = { GLOS_INFLECT: "1" };
const OFF = {};
const system = "You clean up dictated text.\nWhen the speaker says one of these names or terms, spell it exactly like this (inflect it when grammar needs it). Never put one of them in place of a different word the speaker said, and never add digits or symbols to a spoken word: Kowalczyk, Agnieszka, S2S.";

test("off by default: the instructions are unchanged", () => {
  assert.equal(inflectionRules(system, ["Kowalczyk"], OFF), system);
});

test("on: the rules are added once, only when there are dictionary words", () => {
  const once = inflectionRules(system, ["Kowalczyk"], ON);
  assert.ok(once.startsWith(system) && once.includes("Keep the case, number and ending the speaker used"));
  assert.equal(inflectionRules(once, ["Kowalczyk"], ON), once);
  assert.equal(inflectionRules("You clean up dictated text.", [], ON), "You clean up dictated text.");
});

test("puts back a spoken ending the clean-up dropped", () => {
  assert.equal(keepSpokenEndings("spotkanie z kowalczykiem jutro", "Spotkanie z Kowalczyk jutro.", ["Kowalczyk"]), "Spotkanie z Kowalczykiem jutro.");
  assert.equal(keepSpokenEndings("wyślij to do agnieszki", "Wyślij to do Agnieszka.", ["Agnieszka"]), "Wyślij to do Agnieszki.");
  assert.equal(keepSpokenEndings("daj znać agnieszce", "Daj znać Agnieszka.", ["Agnieszka"]), "Daj znać Agnieszce.");
});

test("keeps the dictionary's spelling for the stem", () => {
  assert.equal(keepSpokenEndings("dzwoniłem do kowalczyka", "Dzwoniłem do Kowalczyk.", ["Kowalczyk"]), "Dzwoniłem do Kowalczyka.");
});

test("leaves correct output alone", () => {
  assert.equal(keepSpokenEndings("z kowalczykiem", "Z Kowalczykiem.", ["Kowalczyk"]), "Z Kowalczykiem.");
  assert.equal(keepSpokenEndings("pan kowalczyk dzwonił", "Pan Kowalczyk dzwonił.", ["Kowalczyk"]), "Pan Kowalczyk dzwonił.");
});

test("does nothing when it can't be sure", () => {
  // Two different spoken forms.
  assert.equal(keepSpokenEndings("kowalczyka i kowalczykowi", "Kowalczyk i Kowalczykowi.", ["Kowalczyk"]), "Kowalczyk i Kowalczykowi.");
  // The bare entry appears twice in the clean-up.
  assert.equal(keepSpokenEndings("z kowalczykiem", "Kowalczyk, z Kowalczyk.", ["Kowalczyk"]), "Kowalczyk, z Kowalczyk.");
  // Entries with digits, acronyms and short names are skipped.
  assert.equal(keepSpokenEndings("z s2s", "Z S2S.", ["S2S"]), "Z S2S.");
  assert.equal(keepSpokenEndings("z ibmem", "Z IBM.", ["IBM"]), "Z IBM.");
  assert.equal(keepSpokenEndings("z olą", "Z Ola.", ["Ola"]), "Z Ola.");
});

test("an unrelated longer word is not taken as an ending", () => {
  assert.equal(keepSpokenEndings("bielikowskiego projektu", "Projekt Bielik.", ["Bielik"]), "Projekt Bielik.");
});
