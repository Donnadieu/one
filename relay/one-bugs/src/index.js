// One's bug relay: a Cloudflare Worker (account "Donnadieu.86@gmail.com's Account", same as vcfg-funnel).
// One's bug button shows the person their report; only after they tap Send does One POST it here as JSON:
//   { install, title, report, version }
// The relay checks its size and a per-install / per-address / per-day limit, then files it as an issue in
// Donnadieu/one labelled from-user and needs-triage. The GitHub key is the Worker secret GITHUB_TOKEN
// (fine-grained, Issues on Donnadieu/one only); it is never in the app or this repo.
// Tests: `node --test relay/one-bugs/test/relay.test.js` (a stand-in GitHub; tools/preflight.sh runs them in CI).

export const LIMITS = { maxBytes: 16384, perInstallPerDay: 5, perIpPerDay: 10, allPerDay: 200 };
const LABELS = ["from-user", "needs-triage"];
const DAY_TTL = 2 * 24 * 3600; // a day's counts are kept two days, then dropped

const json = (status, body) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json; charset=utf-8" } });

async function sha(text) {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

// What a report must look like. Anything else is refused before it costs anything.
function valid(r) {
  if (!r || typeof r !== "object") return "not_a_report";
  const { install, title, report, version } = r;
  if (typeof install !== "string" || !/^[A-Za-z0-9-]{16,64}$/.test(install)) return "bad_install";
  if (typeof title !== "string" || title.trim().length < 3 || title.length > 120 || /[\r\n]/.test(title)) return "bad_title";
  if (typeof report !== "string" || report.trim().length < 10 || report.length > 12000) return "bad_report";
  if (typeof version !== "string" || !/^[0-9][0-9A-Za-z.\-]{0,30}$/.test(version)) return "bad_version";
  return null;
}

// The report inside a code block whose fence is longer than any run of backticks in it, so nothing in it can
// @mention someone, link an issue or end the block early.
function fenced(text) {
  const longest = Math.max(0, ...(text.match(/`+/g) || []).map((s) => s.length));
  const fence = "`".repeat(Math.max(4, longest + 1));
  return `${fence}\n${text}\n${fence}`;
}

export function issueFor(r, installHash) {
  const title = r.title.replace(/@/g, "＠").trim();
  const body = [
    "Sent from One's bug button. The person saw this exact report and tapped Send.",
    "",
    `**One version:** ${r.version}  `,
    `**Install:** \`${installHash.slice(0, 12)}\` (random, not linked to a person)`,
    "",
    fenced(r.report),
  ].join("\n");
  return { title: `From a user: ${title}`, body, labels: LABELS };
}

async function count(kv, key) {
  return parseInt((await kv.get(key)) || "0", 10) || 0;
}

export async function handle(request, env) {
  const url = new URL(request.url);
  if (url.pathname !== "/report") {
    if (url.pathname === "/" && request.method === "GET") return new Response("One's bug relay. One posts reports to /report.\n");
    return json(404, { error: "not_found" });
  }
  if (request.method !== "POST") return json(405, { error: "post_only" });

  const declared = parseInt(request.headers.get("content-length") || "0", 10);
  if (declared > LIMITS.maxBytes) return json(413, { error: "too_big" });
  const raw = await request.text();
  if (new TextEncoder().encode(raw).length > LIMITS.maxBytes) return json(413, { error: "too_big" });

  let r;
  try {
    r = JSON.parse(raw);
  } catch {
    return json(400, { error: "not_json" });
  }
  const bad = valid(r);
  if (bad) return json(400, { error: bad });

  const now = typeof env.now === "function" ? env.now() : Date.now();
  const day = new Date(now).toISOString().slice(0, 10);
  const installHash = await sha("install:" + r.install);
  const ipHash = await sha("ip:" + (request.headers.get("cf-connecting-ip") || "unknown"));
  const keys = { install: `i:${installHash}:${day}`, ip: `a:${ipHash}:${day}`, all: `all:${day}` };
  const kv = env.BUGS;
  const [ni, na, nall] = await Promise.all([count(kv, keys.install), count(kv, keys.ip), count(kv, keys.all)]);
  if (ni >= LIMITS.perInstallPerDay || na >= LIMITS.perIpPerDay || nall >= LIMITS.allPerDay) {
    return json(429, { error: "rate_limited" });
  }

  const send = typeof env.fetchGitHub === "function" ? env.fetchGitHub : fetch;
  const repo = env.REPO || "Donnadieu/one";
  let res;
  try {
    res = await send(`https://api.github.com/repos/${repo}/issues`, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${env.GITHUB_TOKEN}`,
        Accept: "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
        "User-Agent": "one-bugs-relay",
        "content-type": "application/json",
      },
      body: JSON.stringify(issueFor(r, installHash)),
    });
  } catch {
    return json(502, { error: "not_filed" });
  }
  if (res.status !== 201) return json(502, { error: "not_filed" });
  const made = await res.json();

  // Counted only once it's filed: GitHub saying no never uses up someone's reports for the day.
  await Promise.all([
    kv.put(keys.install, String(ni + 1), { expirationTtl: DAY_TTL }),
    kv.put(keys.ip, String(na + 1), { expirationTtl: DAY_TTL }),
    kv.put(keys.all, String(nall + 1), { expirationTtl: DAY_TTL }),
  ]);
  return json(201, { ok: true, number: made.number, url: made.html_url });
}

export default { fetch: (request, env) => handle(request, env) };
