import { afterEach, test } from "node:test";
import assert from "node:assert/strict";
import * as nodeModule from "node:module";

// The server files import each other as ".js" (Vercel compiles them); here they are still ".ts".
(nodeModule as any).registerHooks({
  resolve: (spec: string, ctx: unknown, next: (s: string, c: unknown) => unknown) =>
    next(spec.startsWith(".") && spec.endsWith(".js") ? spec.replace(/\.js$/, ".ts") : spec, ctx),
});
const { speechToTextGuarded } = await import("../lib/stt.ts");

process.env.MISTRAL_API_KEY ||= "test";
const real = globalThis.fetch;
afterEach(() => { globalThis.fetch = real; });

/** Fakes Mistral: the answer depends on the model and the forced language. Returns the calls made. */
function fake(answer: (model: string, language: string) => { text: string; language?: string } | number) {
  const calls: string[] = [];
  globalThis.fetch = (async (_url: unknown, init: { body: FormData }) => {
    const model = String(init.body.get("model")), language = String(init.body.get("language") ?? "");
    calls.push(`${model.includes("small") ? "small" : "mini"}:${language || "auto"}`);
    const a = answer(model, language);
    return typeof a === "number" ? new Response("no", { status: a }) : Response.json(a);
  }) as typeof fetch;
  return calls;
}
const audio = new Blob(["x"]);
const run = () => speechToTextGuarded(audio, "", [], ["pl", "en"], "pl");

test("English misheard as something else is not forced into Polish", async () => {
  fake((model, language) => language === "pl" ? { text: "Spotkanie jest jutro." }
    : model.includes("small") ? { text: "The meeting is tomorrow.", language: "en" } : { text: "De miting", language: "nl" });
  const r = await run();
  assert.ok("text" in r);
  assert.equal(r.text, "The meeting is tomorrow.");
});

test("Polish misheard as German is still redone in Polish", async () => {
  fake((model, language) => language === "pl" ? { text: "Cześć, co robisz?" }
    : model.includes("small") ? { text: "Cześć, co robisz", language: "pl" } : { text: "Jeshka Pölzer", language: "de" });
  const r = await run();
  assert.ok("text" in r);
  assert.equal(r.text, "Cześć, co robisz?");
});

test("a failed second opinion keeps the old behaviour", async () => {
  fake((model, language) => language === "pl" ? { text: "Cześć" } : model.includes("small") ? 500 : { text: "Jeshka", language: "de" });
  const r = await run();
  assert.ok("text" in r);
  assert.equal(r.text, "Cześć");
});

test("good English needs one call only", async () => {
  const calls = fake(() => ({ text: "The meeting is tomorrow.", language: "en" }));
  await run();
  assert.deepEqual(calls, ["mini:auto"]);
});
