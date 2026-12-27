// One's heartbeat watcher: a Cloudflare Worker on Omar's existing account (free plan: a cron trigger and KV; a beat
// every 5 minutes is 288 of KV's 1,000 free writes a day, and the check writes only when it has news).
// Omar, Dec 26 2026: if One or the Mac goes quiet, he hears it on his phone, checked from outside the Mac.
// One POSTs a beat every 5 minutes (Heartbeat.swift):  { version, engine, routinesAge }  with  Bearer <BEAT_KEY>.
// Every 5 minutes this checks the last beat and sends ONE Telegram message per quiet spell, then one when it's back:
//   - no beat for QUIET_AFTER: the Mac is asleep, off or offline, or One stopped;
//   - beats, but routines haven't run for ROUTINES_QUIET_AFTER (One's scheduler stalled);
//   - beats, but the engine has been down for ENGINE_QUIET_AFTER;
//   - beats, but one of One's safety parts isn't working (`guards`: their names), told once per new broken part, and
//     once when they all work again (the design review's gap 10: Dec 15, a hook was off for 3 releases unheard).
// Secrets (never in this repo): BEAT_KEY, TELEGRAM_BOT_TOKEN, TELEGRAM_CHAT_ID (`wrangler secret put`).
// Tests: `node --test relay/one-heartbeat/test/heartbeat.test.js` (stand-in Telegram and clock; preflight runs them).

export const QUIET_AFTER = 30 * 60 * 1000;
export const ROUTINES_QUIET_AFTER = 2 * 3600 * 1000;
export const ENGINE_QUIET_AFTER = 20 * 60 * 1000;
const KEY = "state";

const json = (status, body) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json; charset=utf-8" } });

const now = (env) => (typeof env.now === "function" ? env.now() : Date.now());

function when(ms, env) {
  return new Date(ms).toLocaleString("en-US", {
    timeZone: env.TZ || "America/New_York", month: "short", day: "numeric", hour: "numeric", minute: "2-digit",
  });
}

function span(ms) {
  const m = Math.round(ms / 60000);
  if (m < 60) return `${m} min`;
  const h = Math.floor(m / 60);
  return m % 60 ? `${h} h ${m % 60} min` : `${h} h`;
}

async function send(env, text) {
  if (typeof env.sendTelegram === "function") return env.sendTelegram(text);
  const r = await fetch(`https://api.telegram.org/bot${env.TELEGRAM_BOT_TOKEN}/sendMessage`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ chat_id: env.TELEGRAM_CHAT_ID, text, disable_web_page_preview: true }),
  });
  if (!r.ok) throw new Error(`telegram ${r.status}`);
}

async function load(env) {
  try {
    return JSON.parse((await env.BEATS.get(KEY)) || "null");
  } catch {
    return null;
  }
}
const save = (env, s) => env.BEATS.put(KEY, JSON.stringify(s));

function sameKey(a, b) {
  if (typeof a !== "string" || typeof b !== "string" || a.length !== b.length || a.length < 32) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

// Tell once per spell: `flag` is set only after the message went out, so a failed send is tried on the next check.
async function tell(env, s, flag, text) {
  if (s[flag]) return;
  try {
    await send(env, text);
    s[flag] = now(env);
  } catch {
    /* tried again next time */
  }
}
async function clear(env, s, flag, text) {
  if (!s[flag]) return;
  try {
    await send(env, text);
    s[flag] = 0;
  } catch {
    /* tried again next time */
  }
}

async function onBeat(request, env) {
  const auth = request.headers.get("authorization") || "";
  if (!sameKey(auth.replace(/^Bearer /, ""), env.BEAT_KEY || "")) return json(401, { ok: false });
  const raw = await request.text();
  if (raw.length > 2048) return json(400, { ok: false, error: "too_big" });
  let b;
  try {
    b = JSON.parse(raw);
  } catch {
    return json(400, { ok: false, error: "not_json" });
  }
  if (!b || typeof b !== "object") return json(400, { ok: false, error: "not_json" });
  const t = now(env);
  const s = (await load(env)) || {};
  const quietFor = s.at ? t - s.at : 0;
  s.at = t;
  s.version = String(b.version || "").slice(0, 30);
  s.routinesAge = Number.isFinite(b.routinesAge) ? b.routinesAge : null;
  s.engineDownSince = b.engine === false ? s.engineDownSince || t : 0;
  if (Array.isArray(b.guards)) {
    const broken = b.guards.filter((g) => typeof g === "string").map((g) => g.slice(0, 60)).slice(0, 8);
    const told = Array.isArray(s.guardsTold) ? s.guardsTold : [];
    const fresh = broken.filter((g) => !told.includes(g));
    if (fresh.length) {
      try {
        await send(env, `One's safety ${broken.length > 1 ? "parts aren't" : "part isn't"} working: ${broken.join(", ")}. ` +
          "Until it's fixed, what it guards may not wait for you. One tries to put it back each time it starts.");
        s.guardsTold = broken;
      } catch {
        /* tried again on the next beat */
      }
    } else if (!broken.length && told.length) {
      try {
        await send(env, "One's safety parts are all working again.");
        s.guardsTold = [];
      } catch {
        /* tried again on the next beat */
      }
    } else if (told.length) {
      s.guardsTold = told.filter((g) => broken.includes(g));
    }
  }
  await clear(env, s, "quietTold", `One is back (it was quiet for ${span(quietFor)}). Routines pick up from here.`);
  if (s.routinesAge !== null && s.routinesAge * 1000 < ROUTINES_QUIET_AFTER) {
    await clear(env, s, "routinesTold", "One's routines are running again.");
  }
  if (s.engineDownSince && t - s.engineDownSince >= ENGINE_QUIET_AFTER) {
    await tell(env, s, "engineTold",
      `One is on, but it can't think: its engine has been down since ${when(s.engineDownSince, env)}. Helpers and routines wait until it's back.`);
  } else if (!s.engineDownSince) {
    s.engineTold = 0;
  }
  await save(env, s);
  return json(200, { ok: true });
}

async function check(env) {
  const s = await load(env);
  if (!s || !s.at) return; // never set up: nothing to watch
  const t = now(env);
  const before = JSON.stringify(s);
  if (t - s.at >= QUIET_AFTER) {
    await tell(env, s, "quietTold",
      `One hasn't checked in since ${when(s.at, env)}. The Mac may be asleep, off or offline, or One stopped. Routines and helpers don't run until it's back.`);
  } else if (s.routinesAge !== null && s.routinesAge * 1000 >= ROUTINES_QUIET_AFTER) {
    await tell(env, s, "routinesTold",
      `One is on, but its routines haven't run for ${span(s.routinesAge * 1000)}.`);
  }
  if (JSON.stringify(s) !== before) await save(env, s); // KV's free plan: 1,000 writes a day, so only on news
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (request.method === "POST" && url.pathname === "/beat") return onBeat(request, env);
    return json(404, { ok: false });
  },
  async scheduled(_event, env, ctx) {
    const p = check(env);
    if (ctx && typeof ctx.waitUntil === "function") ctx.waitUntil(p);
    await p;
  },
};
