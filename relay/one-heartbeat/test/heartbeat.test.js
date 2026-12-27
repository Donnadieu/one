// Tests for One's heartbeat watcher (relay/one-heartbeat). Run: node --test relay/one-heartbeat/test/heartbeat.test.js
// Omar, Dec 26 2026: if One or the Mac goes quiet, he gets a Telegram message, checked from outside the Mac.
// A stand-in Telegram (env.sendTelegram) and clock (env.now); a Map stands in for KV. Nothing is sent anywhere.
import { test } from "node:test";
import assert from "node:assert/strict";
import worker, { QUIET_AFTER, ROUTINES_QUIET_AFTER } from "../src/index.js";

function world(t0 = Date.UTC(2026, 11, 26, 22, 0)) {
  const kv = new Map();
  const sent = [];
  const env = {
    BEAT_KEY: "k".repeat(40),
    BEATS: {
      get: async (k) => (kv.has(k) ? kv.get(k) : null),
      put: async (k, v) => void kv.set(k, v),
    },
    clock: t0,
    now() { return this.clock; },
    sendTelegram: async (text) => void sent.push(text),
    TZ: "America/New_York",
  };
  return { env, kv, sent };
}
const beat = (env, body = {}, key = env.BEAT_KEY) =>
  worker.fetch(
    new Request("https://beat.example/beat", {
      method: "POST",
      headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
      body: JSON.stringify({ version: "0.9.200", engine: true, routinesAge: 60, ...body }),
    }),
    env,
  );
const tick = (env) => worker.scheduled({ cron: "*/5 * * * *" }, env, { waitUntil() {} });
const min = 60 * 1000;

test("a beat with the wrong key is refused and changes nothing", async () => {
  const { env, kv } = world();
  const r = await beat(env, {}, "nope".repeat(10));
  assert.equal(r.status, 401);
  assert.equal(kv.size, 0);
});

test("while One checks in, nothing is sent", async () => {
  const { env, sent } = world();
  for (let i = 0; i < 12; i++) {
    assert.equal((await beat(env)).status, 200);
    env.clock += 5 * min;
    await tick(env);
  }
  assert.deepEqual(sent, []);
});

test("One goes quiet: one message, once, then one when it's back", async () => {
  const { env, sent } = world();
  await beat(env);
  env.clock += QUIET_AFTER - min;
  await tick(env);
  assert.equal(sent.length, 0, "not before the quiet time");
  env.clock += 2 * min;
  await tick(env);
  assert.equal(sent.length, 1);
  assert.match(sent[0], /hasn't checked in since/);
  assert.match(sent[0], /asleep, off or offline/);
  env.clock += 60 * min;
  await tick(env);
  await tick(env);
  assert.equal(sent.length, 1, "told once per quiet spell");
  await beat(env);
  assert.equal(sent.length, 2);
  assert.match(sent[1], /One is back/);
  assert.match(sent[1], /quiet for 1 h/);
});

test("One is on but its routines stopped: told once, and when they run again", async () => {
  const { env, sent } = world();
  await beat(env, { routinesAge: ROUTINES_QUIET_AFTER / 1000 + 60 });
  await tick(env);
  assert.equal(sent.length, 1);
  assert.match(sent[0], /routines haven't run/);
  await beat(env, { routinesAge: ROUTINES_QUIET_AFTER / 1000 + 400 });
  await tick(env);
  assert.equal(sent.length, 1, "once");
  await beat(env, { routinesAge: 30 });
  assert.equal(sent.length, 2);
  assert.match(sent[1], /routines are running again/);
});

test("the engine down for a while on a live One is told once", async () => {
  const { env, sent } = world();
  await beat(env, { engine: false });
  env.clock += 5 * min;
  await beat(env, { engine: false });
  assert.equal(sent.length, 0, "a short restart is not news");
  env.clock += 20 * min;
  await beat(env, { engine: false });
  assert.equal(sent.length, 1);
  assert.match(sent[0], /can't think/);
  await beat(env, { engine: false });
  assert.equal(sent.length, 1);
});

test("never set up (no beat yet): nothing is sent", async () => {
  const { env, sent } = world();
  await tick(env);
  assert.deepEqual(sent, []);
});

test("a beat that isn't JSON or is too big is refused", async () => {
  const { env } = world();
  const bad = await worker.fetch(
    new Request("https://beat.example/beat", { method: "POST", headers: { authorization: `Bearer ${env.BEAT_KEY}` }, body: "x".repeat(5000) }),
    env,
  );
  assert.equal(bad.status, 400);
});

test("a failed Telegram send is tried again on the next check", async () => {
  const { env, sent } = world();
  await beat(env);
  env.clock += QUIET_AFTER + min;
  let fail = true;
  env.sendTelegram = async (t) => { if (fail) throw new Error("telegram down"); sent.push(t); };
  await tick(env);
  assert.equal(sent.length, 0);
  fail = false;
  env.clock += 5 * min;
  await tick(env);
  assert.equal(sent.length, 1);
});

test("a safety part that stops working is told once, by name, and once when it's fixed", async () => {
  // The design review's gap 10: Dec 15, a safety hook was off for 3 releases and nobody heard.
  const { env, sent } = world();
  await beat(env);
  await beat(env, { guards: ["goals overlay"] });
  assert.equal(sent.length, 1);
  assert.match(sent[0], /goals overlay/);
  assert.match(sent[0], /safety/);
  await beat(env, { guards: ["goals overlay"] });
  env.clock += 5 * min;
  await tick(env);
  assert.equal(sent.length, 1, "not again while it stays broken");
  await beat(env, { guards: ["goals overlay", "the send and post checkpoint"] });
  assert.equal(sent.length, 2, "a second part breaking is news");
  assert.match(sent[1], /checkpoint/);
  await beat(env, { guards: [] });
  assert.equal(sent.length, 3);
  assert.match(sent[2], /working again/);
  await beat(env, { guards: [] });
  assert.equal(sent.length, 3);
});

test("guards from an older One (no field) are never read as broken", async () => {
  const { env, sent } = world();
  await beat(env, { guards: undefined });
  await beat(env, { guards: "nope" });
  assert.deepEqual(sent, []);
});
