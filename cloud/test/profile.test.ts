// Run: node --experimental-strip-types --test cloud/test/
import { test } from "node:test";
import assert from "node:assert/strict";
import { ageOn, blockedUntil, checkMessage, checkProfile, mergeSettings } from "../lib/profile.ts";
import { checkAction } from "../lib/admin-rules.ts";

const now = new Date("2026-12-23T12:00:00Z");

test("profile: trims, allows empty, keeps accents", () => {
  assert.deepEqual(checkProfile({ firstName: "  Zażółć ", lastName: "de  la\nCruz", birthday: "" }, now), { firstName: "Zażółć", lastName: "de la Cruz", birthday: "" });
  assert.deepEqual(checkProfile({}, now), { firstName: "", lastName: "", birthday: "" });
  assert.equal(checkProfile(null, now), "bad profile");
  assert.equal(checkProfile({ firstName: "a".repeat(81) }, now), "bad name");
});

test("birthday: real past dates, 16 and over", () => {
  assert.equal(ageOn("2010-12-23", now), 16);
  assert.equal(ageOn("2010-12-24", now), 15);
  for (const b of ["2001-02-29", "2027-01-01", "1899-01-01", "23.12.1990"]) assert.equal(checkProfile({ birthday: b }, now), "bad birthday");
  assert.equal(checkProfile({ birthday: "2010-12-24" }, now), "too young");
});

test("settings: an older app can't erase what it doesn't know", () => {
  const old = { language: "auto", spoken: ["pl", "ar"], tones: { chat: "casual", email: "formal" } };
  assert.deepEqual(mergeSettings(old, { language: "pl", tones: { chat: "formal" } }), { language: "pl", spoken: ["pl", "ar"], tones: { chat: "formal", email: "formal" } });
  assert.deepEqual(mergeSettings(null, { rewrite: false }), { rewrite: false });
});

test("messages: not empty, at most 2,000 characters", () => {
  assert.equal(checkMessage("  hi\r\nthere "), "hi\nthere");
  assert.equal(checkMessage("   "), null);
  assert.equal(checkMessage("a".repeat(2001)), null);
});

test("suspend: needs a future end; a plain block has none", () => {
  const t = now.getTime();
  assert.deepEqual(checkAction({ action: "suspend", uid: "abcdef", until: "2026-12-30T00:00:00Z" }, t), { kind: "suspend", uid: "abcdef", untilMs: Date.parse("2026-12-30T00:00:00Z") });
  assert.equal(checkAction({ action: "suspend", uid: "abcdef", until: "2026-12-01" }, t), "until must be a future date");
  assert.equal(checkAction({ action: "suspend", uid: "abcdef" }, t), "until must be a future date");
  assert.equal(blockedUntil("1"), null);
  assert.equal(blockedUntil("2026-12-30T00:00:00.000Z"), "2026-12-30T00:00:00.000Z");
});
