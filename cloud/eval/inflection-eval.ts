/**
 * Inflection trial check: runs each case in inflection-cases.json through the real clean-up model
 * twice, with today's instructions and with GLOS_INFLECT on, and prints how many come out right.
 *
 *   MISTRAL_API_KEY=... node --experimental-strip-types --no-warnings cloud/eval/inflection-eval.ts
 *   add --dry to print the prompts without calling Mistral.
 *
 * Go / stop rule from the council (council/COMPETITORS-RECOMMENDATION.md):
 *   turn GLOS_INFLECT on for testers only if it fixes at least 30% of the cases today's
 *   instructions get wrong, and breaks no more than 2% of the cases they get right.
 * Sends only the test sentences below; no user data.
 */
import { readFileSync } from "node:fs";
import { inflectionRules, keepSpokenEndings } from "../lib/inflection.ts";
import { restoreUnspoken } from "../lib/dictionary-guard.ts";

type Case = { said: string; words: string[]; expect: string[]; avoid: string[] };
const cases: Case[] = JSON.parse(readFileSync(new URL("./inflection-cases.json", import.meta.url), "utf8"));
const dry = process.argv.includes("--dry");
const model = process.env.MISTRAL_REWRITE_MODEL || process.env.MISTRAL_CHAT_MODEL || "mistral-small-latest";

// Same wording the apps send today (TextRules.swift / TextRules.kt / cleanup.rs), shortened to the dictionary part.
function appSystem(words: string[]): string {
  let s = "You clean up dictated Polish text. Remove filler words, fix punctuation and capital letters, keep the speaker's words and meaning. Reply with the cleaned text only.";
  if (words.length) s += `\nWhen the speaker says one of these names or terms, spell it exactly like this (inflect it when grammar needs it). Never put one of them in place of a different word the speaker said, and never add digits or symbols to a spoken word: ${words.join(", ")}.`;
  return s;
}

async function clean(system: string, said: string): Promise<string> {
  if (dry) return said;
  const r = await fetch("https://api.mistral.ai/v1/chat/completions", {
    method: "POST",
    headers: { authorization: `Bearer ${process.env.MISTRAL_API_KEY}`, "content-type": "application/json" },
    body: JSON.stringify({ model, temperature: 0.1, max_tokens: 400, messages: [{ role: "system", content: system }, { role: "user", content: said }] }),
  });
  if (!r.ok) throw new Error(`Mistral ${r.status}: ${(await r.text()).slice(0, 200)}`);
  const data = (await r.json()) as { choices?: { message?: { content?: string } }[] };
  return data.choices?.[0]?.message?.content?.trim() ?? "";
}

const pass = (c: Case, out: string) => {
  const padded = ` ${out} `;
  return c.expect.every((e) => padded.includes(e)) && c.avoid.every((a) => !padded.includes(a));
};

if (!dry && !process.env.MISTRAL_API_KEY) {
  console.error("Set MISTRAL_API_KEY (or add --dry).");
  process.exit(1);
}

let wrongBefore = 0, fixed = 0, rightBefore = 0, broken = 0;
for (const c of cases) {
  const sys = appSystem(c.words);
  const before = restoreUnspoken(c.said, await clean(sys, c.said), c.words);
  const onSys = inflectionRules(sys, c.words, { GLOS_INFLECT: "1" });
  const after = keepSpokenEndings(c.said, restoreUnspoken(c.said, await clean(onSys, c.said), c.words), c.words);
  const b = pass(c, before), a = pass(c, after);
  if (b) { rightBefore++; if (!a) broken++; } else { wrongBefore++; if (a) fixed++; }
  console.log(`${b ? "ok " : "BAD"} → ${a ? "ok " : "BAD"}  ${c.said}\n      before: ${before}\n      after:  ${after}`);
  if (dry) console.log(`      prompt adds ${onSys.length - sys.length} characters`);
}

const fixRate = wrongBefore ? fixed / wrongBefore : 1;
const breakRate = rightBefore ? broken / rightBefore : 0;
console.log(`\n${cases.length} cases. Today: ${rightBefore} right, ${wrongBefore} wrong.`);
console.log(`With GLOS_INFLECT: fixed ${fixed} of ${wrongBefore} (${Math.round(fixRate * 100)}%), broke ${broken} of ${rightBefore} (${Math.round(breakRate * 100)}%).`);
if (wrongBefore === 0) console.log("Verdict: today's instructions already get every case right. Nothing to switch on; add harder cases.");
else console.log(`Verdict: ${fixRate >= 0.3 && breakRate <= 0.02 ? "GO: switch GLOS_INFLECT on for testers." : "STOP: leave GLOS_INFLECT off."}`);
