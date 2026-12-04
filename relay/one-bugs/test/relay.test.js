// The bug relay's own tests: `node --test relay/one-bugs/test/relay.test.js` (tools/preflight.sh, CI).
// GitHub is a stand-in here (a recorded fetch); nothing reaches the real one.
import { test } from "node:test";
import assert from "node:assert/strict";
import worker, { LIMITS } from "../src/index.js";

// A stand-in for the Worker's KV namespace: get/put with the same shapes.
function kv() {
  const m = new Map();
  return { m, get: async (k) => (m.has(k) ? m.get(k) : null), put: async (k, v) => void m.set(k, String(v)) };
}

// A stand-in for GitHub's issues API: records every call, answers like GitHub does.
function github(status = 201) {
  const calls = [];
  let n = 41;
  const fetch = async (url, init) => {
    calls.push({ url: String(url), init, body: JSON.parse(init.body) });
    n += 1;
    const body = status === 201 ? { number: n, html_url: `https://github.com/Donnadieu/one/issues/${n}` } : { message: "Bad credentials" };
    return new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
  };
  return { calls, fetch };
}

const INSTALL = "3f2b9c1e-7a4d-4e8b-9c0d-112233445566";
function report(over = {}) {
  return {
    install: INSTALL,
    version: "0.9.161",
    title: "The orb froze after I tapped Routines",
    report: "What happened\nThe orb froze after I tapped Routines.\n\nAbout this Mac\nOne 0.9.161 · macOS 26.6.2",
    ...over,
  };
}
function post(body, { ip = "203.0.113.7", headers = {}, raw } = {}) {
  const text = raw ?? JSON.stringify(body);
  return new Request("https://one-bugs.example.workers.dev/report", {
    method: "POST",
    headers: { "content-type": "application/json", "cf-connecting-ip": ip, ...headers },
    body: text,
  });
}
function env(gh, store = kv()) {
  return { BUGS: store, GITHUB_TOKEN: "test-token-not-real", REPO: "Donnadieu/one", fetchGitHub: gh.fetch };
}

test("files one issue with the from-user and needs-triage labels, in Donnadieu/one", async () => {
  const gh = github();
  const res = await worker.fetch(post(report()), env(gh));
  assert.equal(res.status, 201);
  const out = await res.json();
  assert.equal(out.ok, true);
  assert.match(out.url, /^https:\/\/github\.com\/Donnadieu\/one\/issues\/\d+$/);
  assert.equal(gh.calls.length, 1);
  const c = gh.calls[0];
  assert.equal(c.url, "https://api.github.com/repos/Donnadieu/one/issues");
  assert.equal(c.init.method, "POST");
  assert.deepEqual(c.body.labels.sort(), ["from-user", "needs-triage"]);
  assert.equal(c.init.headers.Authorization, "Bearer test-token-not-real");
  assert.match(c.init.headers["User-Agent"], /one-bugs/);
  assert.match(c.body.title, /The orb froze after I tapped Routines/);
  assert.ok(c.body.body.includes("The orb froze after I tapped Routines."), "the report text is in the issue");
  assert.ok(c.body.body.includes("0.9.161"), "the version is in the issue");
  assert.ok(!c.body.body.includes(INSTALL), "the install id itself never goes into a public issue");
});

test("the report goes in a code block, so it can't @mention anyone or close a fence early", async () => {
  const gh = github();
  const text = "It pinged @someone and printed ```\n```js\nbad()\n``` here";
  await worker.fetch(post(report({ report: text })), env(gh));
  const body = gh.calls[0].body.body;
  const fence = body.match(/^(`{4,})$/m);
  assert.ok(fence, "a fence longer than any run of backticks in the report");
  const inside = body.split(fence[1])[1];
  assert.ok(inside.includes("@someone"), "the mention is inside the block");
  assert.equal(gh.calls[0].body.title.includes("@"), false, "no @ in the title");
});

test("rejects a report that's too big, by its header and by its real size, without filing", async () => {
  const gh = github();
  const big = "x".repeat(LIMITS.maxBytes + 1);
  const r1 = await worker.fetch(post(report(), { headers: { "content-length": String(LIMITS.maxBytes + 1) }, raw: JSON.stringify(report()) }), env(gh));
  assert.equal(r1.status, 413);
  const r2 = await worker.fetch(post(report({ report: big })), env(gh));
  assert.equal(r2.status, 413);
  assert.equal(gh.calls.length, 0);
});

test("rejects what isn't a report: bad JSON, missing fields, a bad install id, GET and other paths", async () => {
  const gh = github();
  const e = env(gh);
  assert.equal((await worker.fetch(post(null, { raw: "{not json" }), e)).status, 400);
  assert.equal((await worker.fetch(post(report({ title: "" })), e)).status, 400);
  assert.equal((await worker.fetch(post(report({ report: "" })), e)).status, 400);
  assert.equal((await worker.fetch(post(report({ install: "omar" })), e)).status, 400);
  assert.equal((await worker.fetch(post(report({ title: "x".repeat(200) })), e)).status, 400);
  assert.equal((await worker.fetch(new Request("https://one-bugs.example.workers.dev/report"), e)).status, 405);
  assert.equal((await worker.fetch(new Request("https://one-bugs.example.workers.dev/other", { method: "POST", body: "{}" }), e)).status, 404);
  assert.equal(gh.calls.length, 0);
});

test(`rate limit: ${LIMITS.perInstallPerDay} a day per install, the next one refused and not filed`, async () => {
  const gh = github();
  const e = env(gh);
  for (let i = 0; i < LIMITS.perInstallPerDay; i++) {
    const r = await worker.fetch(post(report(), { ip: `198.51.100.${i}` }), e);
    assert.equal(r.status, 201, `report ${i + 1} is filed`);
  }
  const over = await worker.fetch(post(report(), { ip: "198.51.100.99" }), e);
  assert.equal(over.status, 429);
  assert.equal((await over.json()).error, "rate_limited");
  assert.equal(gh.calls.length, LIMITS.perInstallPerDay);
  // Another install still gets through.
  const other = await worker.fetch(post(report({ install: "9a8b7c6d-1111-2222-3333-444455556666" }), { ip: "198.51.100.100" }), e);
  assert.equal(other.status, 201);
});

test("rate limit: one address making many install ids is held too", async () => {
  const gh = github();
  const e = env(gh);
  let filed = 0;
  for (let i = 0; i < LIMITS.perIpPerDay + 3; i++) {
    const id = `00000000-0000-4000-8000-${String(i).padStart(12, "0")}`;
    const r = await worker.fetch(post(report({ install: id }), { ip: "192.0.2.50" }), e);
    if (r.status === 201) filed += 1;
    else assert.equal(r.status, 429);
  }
  assert.equal(filed, LIMITS.perIpPerDay);
});

test("the next day the limit starts again", async () => {
  const gh = github();
  const store = kv();
  const day1 = Date.UTC(2026, 11, 2, 12);
  const e = { ...env(gh, store), now: () => day1 };
  for (let i = 0; i < LIMITS.perInstallPerDay; i++) await worker.fetch(post(report(), { ip: `198.51.100.${i}` }), e);
  assert.equal((await worker.fetch(post(report(), { ip: "198.51.100.200" }), e)).status, 429);
  const e2 = { ...e, now: () => day1 + 24 * 3600 * 1000 };
  assert.equal((await worker.fetch(post(report(), { ip: "198.51.100.201" }), e2)).status, 201);
});

test("GitHub saying no is a plain error and costs no report from the day's limit", async () => {
  const bad = github(401);
  const store = kv();
  const r = await worker.fetch(post(report()), env(bad, store));
  assert.equal(r.status, 502);
  assert.equal((await r.json()).error, "not_filed");
  const good = github();
  for (let i = 0; i < LIMITS.perInstallPerDay; i++) {
    assert.equal((await worker.fetch(post(report(), { ip: `198.51.100.${i}` }), env(good, store))).status, 201);
  }
});

test("the relay never answers with GitHub's own words or its token", async () => {
  const bad = github(401);
  const r = await worker.fetch(post(report()), env(bad));
  const text = await r.text();
  assert.ok(!text.includes("test-token-not-real"));
  assert.ok(!text.includes("Bad credentials"));
});
