// Run: node --experimental-strip-types --test cloud/test/
import { test } from "node:test";
import assert from "node:assert/strict";
import { adminEmails, checkAction, checkAdminChange, costPln, isAdmin, platformOf, summarize } from "../lib/admin-rules.ts";

test("platform from the apps' default User-Agents", () => {
  assert.equal(platformOf("Dalvik/2.1.0 (Linux; U; Android 14; Pixel 8)"), "android");
  assert.equal(platformOf("okhttp/4.12.0"), "android");
  assert.equal(platformOf("Glos/1 CFNetwork/1568.100.1 Darwin/24.0.0"), "ios");
  assert.equal(platformOf("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15"), "web");
  assert.equal(platformOf(""), "desktop");
  assert.equal(platformOf(null), "desktop");
  assert.equal(platformOf("curl/8.4.0"), "other");
});

test("admin emails: trimmed, any case, verified only", () => {
  const list = adminEmails({ GLOS_ADMIN_EMAILS: " Achref.YE@gmail.com, b@x.pl ,," });
  assert.deepEqual(list, ["achref.ye@gmail.com", "b@x.pl"]);
  assert.equal(isAdmin("ACHREF.ye@gmail.com", true, list), true);
  assert.equal(isAdmin("achref.ye@gmail.com", false, list), false);
  assert.equal(isAdmin("someone@else.com", true, list), false);
  assert.equal(isAdmin("", true, list), false);
  assert.deepEqual(adminEmails({}), []);
});

test("actions are checked", () => {
  const now = Date.parse("2026-12-21T12:00:00Z");
  const uid = "abcDEF123_-";
  assert.equal(checkAction({ action: "block", uid: "x" }, now), "bad uid");
  assert.equal(checkAction({ action: "nuke", uid }, now), "unknown action");
  assert.equal(checkAction({ action: "plan", uid, plan: "gold" }, now), "plan must be plus, team or none");
  assert.equal(checkAction({ action: "plan", uid, plan: "plus", until: "2026-01-01" }, now), "until must be a future date");
  assert.deepEqual(checkAction({ action: "plan", uid, plan: "plus", until: "2027-03-01" }, now), { kind: "plan", uid, plan: "plus", untilMs: Date.parse("2027-03-01") });
  assert.deepEqual(checkAction({ action: "plan", uid, plan: "team" }, now), { kind: "plan", uid, plan: "team", untilMs: null });
  assert.deepEqual(checkAction({ action: "plan", uid, plan: "none", until: "2020-01-01" }, now), { kind: "plan", uid, plan: "none", untilMs: null });
  assert.deepEqual(checkAction({ action: "wipe", uid }, now), { kind: "wipe", uid });
});

test("overview summary", () => {
  const now = new Date("2026-12-21T12:00:00Z");
  const day = 86_400_000;
  const rows = [
    { created: now.getTime() - 1000, plan: "trial", phase: "full", blocked: false },
    { created: now.getTime() - 3 * day, plan: "plus", phase: "slow", blocked: false },
    { created: now.getTime() - 20 * day, plan: "free", phase: "paused", blocked: true },
    { created: null, plan: "free", phase: "full", blocked: false },
  ];
  const s = summarize(rows, now);
  assert.equal(s.accounts, 4);
  assert.equal(s.newToday, 1);
  assert.equal(s.new7, 2);
  assert.equal(s.new30, 3);
  assert.deepEqual(s.plans, { trial: 1, plus: 1, free: 2 });
  assert.equal(s.blocked, 1);
  assert.equal(s.paused, 1);
  assert.equal(s.slow, 1);
});

test("cost estimate", () => {
  assert.equal(costPln(100_000), 14);
  assert.equal(costPln(0), 0);
  assert.equal(costPln(12_345, 1.13), 1.39);
});

test("admin list: full emails only, owners stay in Vercel", () => {
  const owners = ["boss@x.pl"];
  assert.deepEqual(checkAdminChange({ action: "admin-add", email: " Ola@X.pl " }, owners), { kind: "admin-add", email: "ola@x.pl" });
  assert.deepEqual(checkAdminChange({ action: "admin-remove", email: "ola@x.pl" }, owners), { kind: "admin-remove", email: "ola@x.pl" });
  assert.match(String(checkAdminChange({ action: "admin-remove", email: "BOSS@x.pl" }, owners)), /owner/);
  for (const email of ["", "ola", "ola@x", "a@b.c, d@e.f", "<a@b.c>", null]) assert.equal(checkAdminChange({ action: "admin-add", email }, owners), "enter a full email address");
  assert.equal(checkAdminChange({ action: "plan", email: "ola@x.pl" }, owners), "unknown action");
});
