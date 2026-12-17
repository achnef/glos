import { test } from "node:test";
import assert from "node:assert/strict";
import { spokenSymbols } from "../lib/spoken-symbols.ts";

test("hashtag becomes #", () => {
  assert.equal(spokenSymbols("Piękny dzień nad morzem hashtag wakacje hashtag Gdańsk"), "Piękny dzień nad morzem #wakacje #Gdańsk");
  assert.equal(spokenSymbols("Nowy film, hasztag TikTok."), "Nowy film, #TikTok.");
  assert.equal(spokenSymbols("Great day Hashtag summer vibes"), "Great day #summer vibes");
  assert.equal(spokenSymbols("Sunset # beach"), "Sunset #beach");
  assert.equal(spokenSymbols("Hashtag. Vacation."), "#Vacation.");
});

test("leaves other text alone", () => {
  assert.equal(spokenSymbols("Już jest #wakacje i 3 # 4"), "Już jest #wakacje i 3 # 4");
  assert.equal(spokenSymbols("Co to jest hashtag?"), "Co to jest hashtag?");
});

import { SYMBOL_TESTS } from "./spoken-symbols-cases.ts";

test("spoken symbols in every language (shared cases, i18n/spoken-symbols.json)", () => {
  for (const [input, expected] of SYMBOL_TESTS) assert.equal(spokenSymbols(input), expected, input);
});
