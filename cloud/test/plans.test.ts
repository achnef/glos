// Run: node --experimental-strip-types --test cloud/test/
import { test } from "node:test";
import assert from "node:assert/strict";
import { decide, grossPln, planChanges, quarterKey, type Facts } from "../lib/plans.ts";

const now = new Date("2026-12-15T12:00:00Z");
const day = 86_400_000;
const base: Facts = { kind: "user", plan: "free", billing: true, now, since: now.getTime(), trialWords: 0, weekWords: 0, monthWords: 0 };
const env = {};

test("beta: nobody limited when billing is off", () => {
  const s = decide({ ...base, billing: false, weekWords: 999_999 }, env);
  assert.equal(s.plan, "beta");
  assert.equal(s.phase, "full");
  assert.equal(s.limit, null);
});

test("beta codes stay capped", () => {
  assert.equal(decide({ ...base, kind: "code", billing: false, weekWords: 20_000 }, env).phase, "paused");
});

test("trial: 7 days and 10,000 words", () => {
  assert.equal(decide({ ...base, trialWords: 9_999 }, env).plan, "trial");
  assert.equal(decide({ ...base, trialWords: 10_000 }, env).plan, "free");
  assert.equal(decide({ ...base, since: now.getTime() - 7 * day - 1 }, env).plan, "free");
  assert.equal(decide({ ...base, trialWords: 8_000 }, env).warn, true);
});

test("free after trial: 1,000 words a week, then paused", () => {
  const old = { ...base, since: now.getTime() - 30 * day };
  assert.equal(decide({ ...old, weekWords: 999 }, env).phase, "full");
  const s = decide({ ...old, weekWords: 1_000 }, env);
  assert.equal(s.phase, "paused");
  assert.equal(s.resets, "2026-12-21T00:00:00.000Z");
});

test("plus: full to 100k, slow to 170k, then paused until next month", () => {
  const p = { ...base, plan: "plus" };
  assert.equal(decide({ ...p, monthWords: 79_999 }, env).warn, false);
  assert.equal(decide({ ...p, monthWords: 80_000 }, env).warn, true);
  assert.equal(decide({ ...p, monthWords: 99_999 }, env).phase, "full");
  assert.equal(decide({ ...p, monthWords: 100_000 }, env).phase, "slow");
  assert.equal(decide({ ...p, monthWords: 169_999 }, env).phase, "slow");
  const s = decide({ ...p, monthWords: 170_000 }, env);
  assert.equal(s.phase, "paused");
  assert.equal(s.resets, "2027-01-01T00:00:00.000Z");
});

test("limits can be changed in Vercel", () => {
  assert.equal(decide({ ...base, plan: "plus", monthWords: 120_000 }, { GLOS_PLUS_FULL_WORDS: "150000" }).phase, "full");
});

test("RevenueCat: purchase grants until expiry plus 3 days", () => {
  const exp = now.getTime() + 30 * day;
  const c = planChanges({ type: "INITIAL_PURCHASE", app_user_id: "abcDEF123456", expiration_at_ms: exp, entitlement_ids: ["plus"] }, now.getTime());
  assert.deepEqual(c, [{ uid: "abcDEF123456", action: "grant", untilMs: exp + 3 * day }]);
});

test("RevenueCat: cancellation keeps access, expiration removes it, anonymous ignored", () => {
  assert.deepEqual(planChanges({ type: "CANCELLATION", app_user_id: "abcDEF123456" }), []);
  assert.deepEqual(planChanges({ type: "EXPIRATION", app_user_id: "abcDEF123456" }), [{ uid: "abcDEF123456", action: "revoke" }]);
  assert.deepEqual(planChanges({ type: "INITIAL_PURCHASE", app_user_id: "$RCAnonymousID:x1y2z3" }), []);
  assert.deepEqual(planChanges({ type: "RENEWAL", app_user_id: "abcDEF123456", entitlement_ids: ["other"] }), []);
});

test("RevenueCat: transfer moves Plus", () => {
  const c = planChanges({ type: "TRANSFER", transferred_from: ["oldUSER1234"], transferred_to: ["newUSER1234"] }, now.getTime());
  assert.equal(c[0].action, "revoke");
  assert.equal(c[1].uid, "newUSER1234");
});

test("revenue in złoty and quarter key", () => {
  assert.equal(grossPln({ currency: "PLN", price_in_purchased_currency: 39, price: 9.4 }), 39);
  assert.equal(Math.round(grossPln({ currency: "EUR", price_in_purchased_currency: 9, price: 10 }, 4.16)), 42);
  assert.equal(quarterKey(now), "2026Q4");
});
