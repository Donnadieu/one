# Security

One runs a background AI engine (Hermes) under a macOS sandbox profile — the
"folder lock" — plus a handful of bridges into things the sandbox can't reach
(Mail, Calendar, Keychain, the person's own Chrome). This doc names the real
boundaries today, not an aspirational version of them.

## Secrets handling

- **API keys / bot tokens**: `App.swift` and `Messenger.swift` write
  `OPENROUTER_API_KEY`/`TELEGRAM_BOT_TOKEN` into `hermes/.env` through
  `Env.writeSecretEnv()` (`Sources/Env.swift`), which `chmod`s the file
  `0o600` on every write; `Messenger.configured` self-heals the mode on read
  too, so a copy created or left world/group-readable before this existed
  gets re-hardened the next time the gateway checks it. Fixed in 0.9.81 —
  see Known findings for the prior state.
- **Keys pasted in Switch AI › Other AIs**: checked first against the AI's
  own model list (a refused key is never kept), then saved by the engine's
  own `save_provider_env_credential` (`tools/overlay/tools/one_ai_catalog.py
  save-key`) into `hermes/.env` (0600) plus its credential pool. The key goes
  in on **stdin** (`hermesRun(input:)`), never `argv`, and the script prints
  only `ok` and the variable's name; the field is cleared after use.
- **Google OAuth tokens**: `tools/google_signin.py` writes
  `google_tokens/<email>.json` and explicitly `os.chmod(path, 0o600)`s it,
  and (since 0.9.81) `chmod(0o700)`s the containing `google_tokens/`
  directory itself, so the list of connected Google accounts isn't
  group/other-readable even before any individual token file is read.
  Since 0.9.157 the script ships in every One (Connections › Email › Gmail)
  but no Google sign-in key does: it uses the key already in the engine's
  folder (`hermes/google_client_secret.json`), or the assistant helps the
  person make their own. Its check reads only the newest inbox message's
  Subject header (`format=metadata`), shown on the person's own screen and
  never written anywhere; the token is saved only after that read works.
  Since 0.9.161 it saves the token in Hermes's own shape (`type`, only the
  scopes the person allowed, Hermes's scope list read from its `setup.py`),
  runs in the engine's Python, and writes the single `google_token.json` only
  when Hermes's skill keeps one token (or none exists yet). Connected is
  decided by Hermes's own scripts (`google_api.py gmail labels`,
  `setup.py --check-live`), which print label names and status lines, never
  a token; One keeps only on/off, the account address and a plain line in
  `Support/mail-calendar-check.json`. Disconnect runs Hermes's
  `setup.py --revoke` (revokes the token with Google, deletes it) for every
  account One holds, then deletes One's own copies under `google_tokens/`.
  A token copied from another Hermes on the same Mac shares that grant, so
  Disconnect signs that copy out too.
- **KeePass master password**: read from the macOS Keychain
  (`keychain_service`/`keychain_account` in `vault.keepass.*` config), never
  prompted for and never passed as a CLI argument — the bridge
  (`tools/overlay/agent/vault_backends/keepass.py`) shells out to
  `keepassxc-cli` with the master password on **stdin**, not `argv`, which is
  the whole point: process listings (`ps`), shell history, and crash reports
  that capture argv would otherwise leak it.
- **Telegram bot token**: stored in the person's KeePass vault (never in
  chat), read into a shell variable and written into `hermes/.env`
  (chmod 600 at write time per the skill runbook) — never echoed, never
  logged. Set up from Connections › Phone instead (`Sources/PhoneSetup.swift`,
  0.9.175+): Hermes's own setup routes (`hermes_cli/web_routers/messaging.py`,
  run by `tools/phone_setup.py` with the engine's python, outside the lock like
  `usage_meter.py`) fetch it from Hermes's setup service and save it with
  Hermes's `save_env_value` (which keeps the file's 0600 mode; `Messenger.configured`
  re-hardens it on read). Only that person's id is allowed. The script prints
  one status word per step, never the token or the id, and never replaces a
  token already in `hermes/.env`.
- **General rule for any new secret**: never log it (`one-lint: no-secrets`
  also blocks literal secret-shaped strings from ever landing in **any**
  tracked text file — until PER-33 it read `Sources/*.swift` only, which left
  `tools/`, `tests/`, the workflows and the published `site/` unscanned in a
  public repo; `one-lint: secret-file` additionally fails on a tracked file
  whose *name* says credential (`.env`, `*.pem`, `credentials.json`, a private
  key), and `.gitignore` keeps those out in the first place),
  never pass it as a CLI argument, write it through `Env.writeSecretEnv()`
  (or an equivalent explicit `chmod(0o600)`/`0o700` on write) rather than a
  plain `write(to:)` — don't rely on `umask`.
- **Chat text is never persisted beyond the decision it produced**:
  `BrowserGuard` (`Sources/BrowserGuard.swift`) used to log a snippet of
  what the person typed when they said yes to a visible browser window;
  since 0.9.81 only the derived decision (`browser`, `expiry`, `approved`)
  is written, never the message text itself.

## Sandbox / permission boundaries (the "folder lock")

- The engine runs under `sandbox-exec` with the profile from `Access.profile()`
  (`Sources/Env.swift`): the base policy is `(allow default)` with an
  explicit `(deny file-read-data file-write* (subpath "<home>"))`, then a
  narrow allow-list of `rw` and `ro` paths layered back on top. This is a
  **deny-by-default-for-$HOME, allow-list on top** model, not a full
  default-deny sandbox — anything outside `$HOME` is unrestricted by this
  profile (network access, other volumes, `/tmp`, etc. are not part of this
  boundary).
- `Support/One` itself is `Env.support`: `ONE_SUPPORT_DIR`, else a test's scratch folder (`TestWorld`), else
  `~/Library/Application Support/One`. Since 0.9.136 that last path is looked up once (`Env.appSupportOne`); the order,
  and therefore what the lock opens, is unchanged.
- `rw`: `Support/One`, the Brain folder, `~/.cache`, `~/Library/Caches`,
  `~/.config/gh`, every folder the person has explicitly approved
  (`folders`), and any active shared-room paths.
- `ro`: `~/.local`, `~/Library/Keychains`, the GitHub/git login files
  (`~/.config/gh`, `~/.gitconfig*`, `~/.config/git`), per-connection reads
  (`connectorReads`, e.g. a KeePass database path), and KeePassXC's own
  settings directory. `gh`'s GitHub auth is HTTPS-only, backed entirely by
  the Keychain plus those three config paths — `~/.ssh` and
  `~/.git-credentials` are **never** allow-listed (`Sources/Env.swift`,
  `Access.profile()`'s `logins` list has a comment saying so explicitly),
  closing a prompt-injection-to-exfiltration path a helper running inside
  the lock could otherwise use to read raw SSH keys or stored git
  passwords. Fixed in 0.9.81 — see Known findings for the prior state.
- The lock is fixed when a process starts, and the engine's tools run in its
  background helper (the Hermes gateway). So a newly approved folder only
  reaches the engine once that helper is stopped and started again under the
  new profile (`FolderWatch`, `GatewayGuard.stopForNewAccess`). Hermes can
  relaunch itself as `python3 -I -c "…sys.argv = ['-c', 'gateway', 'run', …]…"`;
  until 0.9.91 that shape was taken for "not a gateway", the old helper kept
  the old lock, and an approved folder still said "Operation not permitted".
  `GatewayGuard.isGateway` reads that script's argument list too
  (`--test-restart` covers both, plus a granted folder with a space under
  `~/Library/Application Support`).
- `BrowserGuard.lockedPaths` are explicitly denied write access on top of the
  allow-list, so an engine-driven command cannot silently flip on a visible
  browser window without the person's yes. Since 0.9.89 that includes
  `guard/look-only/`: One marks a helper whose job starts with "Look only:"
  there, and the engine plugin blocks that helper's commits, pushes, tags,
  merges, releases, pull requests/issues, `gh api` writes, installs (brew, mas,
  installer, npm -g, copies into /Applications), posting (x-cli/xurl, curl or
  wget sending data except GraphQL reads) and `send_message`. The helper can't
  write the mark away; only the person's own message in that helper's thread
  lifts it (`LookOnly.swift`, `tools/look-only-check.py` in preflight). A
  routine whose instructions start with "Look only:" (the two-week check One
  sets after a bot's onboarding, `BotOnboarding.swift`) is held the same way,
  found by its run's conversation id (`cron_<job>_…`) or the engine's current
  run; that mark lives in the engine's own jobs.json, so it is a guard against
  mistakes, not against a routine rewriting its own instructions. It
  reads command text, like the browser guard: a determined script could still
  get round it, so it's a strong guard against mistakes, not a sandbox.
- The hidden Chrome instance `BrowserKeeper` manages pins its CDP listener
  to `--remote-debugging-address=127.0.0.1` explicitly (`Sources/BrowserKeeper.swift`),
  rather than relying on Chrome's current default, so the debugging port is
  never reachable from outside the Mac.
- Since 0.9.97 every hidden Chrome One starts goes through `HiddenBrowser.launch`
  (`Sources/HiddenBrowser.swift`): the Mac's own launcher, a new copy, never
  brought forward, outside the folder lock. The engine can ask for one on
  another saved profile (`One --hidden-browser <port> <profile>`), but One only
  starts it on a profile in its own folder or a folder the person approved,
  never on their own Chrome's folder, always headless and on 127.0.0.1, with a
  short list of allowed extra switches and only http(s) pages. Any headless
  Chrome that comes to the front is hidden at once; one macOS turned into a
  normal app is hidden and, if it's One's, closed politely when nothing uses it.
- Widening this profile to "all of home" defeats the entire point of the
  lock; `docs/ARCHITECTURE.md` rule 4 says so explicitly, and any new
  allow-listed path should be the narrowest one that actually unblocks the
  feature (a specific subpath, not a whole dotfile-heavy directory).

## The test world: who may run a check on this Mac, and in whose world

The person's Mac is production. A check or a render that runs as the real One
writes the person's own settings, and on Oct 27 and Nov 9 2026 two of them did
exactly that. Three things stand between a test and production, and PER-33
changed only the first of them:

1. **Who may start a test at all.** `TestWorld.enter()` and `tools/ci-only.sh`
   allow CI (`GITHUB_ACTIONS=true`), or `ONE_LIVE_CHECK=<the check's own file
   name>` for a *live* check the owner asked for by name — one that needs One's
   installed engine and his own subscription, which no runner can have. The
   name is the whole point. `ONE_LIVE_CHECK=1` unlocked **every** script that
   sources `ci-only.sh` — twenty of them, `tools/preflight.sh` among them,
   which writes inside the person's real One folder, touches `~/.ssh` and
   drives real windows for minutes. One stale `export` in a shell, or an agent
   setting it once, was the hard rule gone. Now `ci-only.sh` requires that the
   variable name the script it is unlocking **and** that the script declare
   `# runs: owner-only (make <target>) — <why>` in its header, so preflight and
   the nightly soak and sanitizer checks keep refusing whatever is exported.
   The target is `$(call live,<script>)` in the Makefile, which derives the
   variable from the script it runs so the two can't drift; that a target exists
   and does this is enforced by `one-lint: no-orphan-check`, and two preflight
   checks assert that `ONE_LIVE_CHECK=1` and another check's name both still
   refuse `tools/preflight.sh`.

   Before this, those fourteen checks refused on the Mac *and* had no workflow,
   so they tested nothing anywhere — and `tools/handoff-qa.sh` got around it by
   claiming `GITHUB_ACTIONS=true`, an undocumented bypass with nothing naming
   it. It now sources `ci-only.sh` like every other check, with `make handoffqa`
   as its target.

   Reachable is not the same as covered, and the difference is worth stating:
   of the fourteen, **two** (`reset-check.sh`, `window-guard-check.sh`) run on
   every pull request in preflight, **two** (`sanitizer-check.sh`,
   `soak-check.sh`) run nightly in `deep-checks.yml`, and the other **ten** run
   only when Omar types their target. Those ten are free of CI not because
   nobody wired them up but because no runner has his Claude subscription.
   Follow-up work in
   [docs/exec-plans/tech-debt-tracker.md](exec-plans/tech-debt-tracker.md).
2. **Never as the real One.** `TestWorld.gate()` is the first line of `main()`
   and refuses any `--test-…`/`--render…` under the real bundle id
   (`ai.forjado.one`) before anything is built or read. `ONE_LIVE_CHECK` does
   **not** relax this: a live check runs from `tools/test-copy.sh`, which gives
   the copy its own bundle id and so its own settings.
3. **Never the real One folder.** `TestWorld.enter()` refuses when
   `Env.support` is the person's real folder, and `tools/engine-check.sh` — the
   wrapper the live *engine* checks go through — always points
   `ONE_SUPPORT_DIR` at a throwaway folder. Ten hand-copied versions of that
   setup had drifted on exactly this setting, which is why there is one now
   (enforced: `one-lint: engine-check-wrapper`).

   Two details this used to get wrong. `--engine-link` **symlinked** the
   person's real `engine` folder into the test world, and `isProduction()`
   cannot see through that — it resolves `"$S/sup"`, which really is scratch —
   so anything the engine wrote under its own engine directory landed in their
   real folder and the refusal never fired. It copies now (`cp -c`, a clone on
   APFS), so no byte can travel back. And the two checks that start a test copy
   through Launch Services rather than `env -i`
   (`tools/handoff-qa.sh`, `tools/human-window-check.sh`) are a different
   family that `engine-check-wrapper` cannot see, because they have no
   `env -i`; they share `engine_launch_env` from the same file instead, which is
   where the settings baked into a copy's `Info.plist` now live.

## One Demo: a copy to show other people (Dec 2026)

Omar asked how to present One at his workplace without showing his own life. One Demo
(`Sources/Demo.swift`, made by `tools/demo-app.sh`) is the same app under its own bundle id,
`ai.forjado.one.demo`, so it has its own settings. What keeps it apart from his real One:

- **Its own home.** The first line of `main()` (`Demo.enterHome`) re-opens the demo with
  `CFFIXED_USER_HOME` and `HOME` set to `/Users/Shared/One Demo/home` (folder 0700). Every path One
  works out from the home folder (One's folder, Documents › My Brain, Made by …, iCloud's One Rooms,
  ~/Repos, Chrome's sign-ins, ~/.hermes) lands there. If the re-open fails it stops; it never runs in
  the real home. The folder has no account name in it, so no path on screen shows one. One's folder,
  the brain, Made by and shared rooms also check `Demo.on` themselves.
- **Its own engine and lock.** The engine program and voice are APFS clones of the installed ones,
  with the launchers pointed at the clone, so no demo process runs from or writes into his One folder.
  `Demo.profile` replaces the folder lock: the real home is denied for reading and writing except the
  Python runtimes (`~/.hermes/tools`, `~/.hermes/node`, One's `hermes/tools`); the demo's folder is
  open; `appleevent-send` is denied (Mail, Notes, Messages, Finder); the Keychain's services are
  denied; TCP to localhost 9222, 9223, 9224 and 9333 (his hidden browsers) and unix sockets in the
  real home are denied. The engine's environment is an allow-list: no `SSH_AUTH_SOCK`, no tokens,
  `USER=sam`.
- **Nothing that acts as the owner.** In the demo: no updates (an update would swap it for the real
  One), no keeper, no iCloud copy or GitHub backup, no Telegram, no Mail or Calendar of the Mac's
  (refused before macOS would ask), no hidden browser or copy of his Chrome, no health watch (it lists
  his own programs), no Keychain from the app, no nightly review routine, no version note naming the
  repo.
- **Claude, borrowed safely.** Omar asked for no sign-in of its own (Claude's Authorize step stops on a
  robot check in a hidden browser). `DemoClaude` copies only the short-lived access pass from his One's
  `hermes/auth.json` into the demo's, when it opens and every two minutes while open; never the renewal
  key, which Claude swaps on each use (reusing one can end the sign-in). His One keeps renewing as
  always; the demo never renews and never writes his file. This one read is the app's, outside the lock:
  the demo's engine still can't read his folder.
- **Made-up content, written fresh on every open** (`DemoSeed`), and a safety scan,
  `One Demo --demo-check [--images <folder>]` (`DemoScan`), that fails if his names, businesses,
  emails, phones, addresses, handles or a path into his home, brain or iCloud rooms show up in the
  demo's files, settings or screenshots. Its private word list lives outside the repo
  (`~/Library/Application Support/One/demo-check-terms.txt`).
- Proved on every pull request by `One --test-demo` (preflight part 1), which plants his brain note,
  One memory, a Keychain item and a server on 9223 on the runner and shows the demo reaches none.

## Trust boundaries for the agent/tool-execution surface

One's engine is itself an agent that can browse, run shell commands, and
write files inside the folder lock, in response to the person's own chat
messages and to whatever those tools fetch back (web pages, file contents,
tool output). That is the surface where "untrusted content meets
tool-execution privilege":

- **Where untrusted content enters**: web pages visited by `browser_exec`
  (via the hidden Chrome instance `BrowserKeeper` manages) and file/tool
  output the engine reads back into its own context. Both can contain
  attacker-authored text that looks like an instruction.
- **What stops a self-approval loop**: the engine cannot grant itself new
  privilege. Concretely:
  - **Showing a real browser window** requires the person's explicit yes
    (`BrowserGuard`: a plugin installed at every engine start blocks
    `open -a`/AppleScript/non-headless browser launches outright; the engine
    can only write a `guard/allow/<id>.json` request, which the *person*,
    not the engine, approves through `Model`/the UI). The engine proposing
    "I need to open Chrome" and then approving its own request is not a
    path that exists in code — the allow file only gets written from the
    UI side after a human taps yes.
    At the same engine start `BrowserGuard.sync` also sets `browser.headed: false` and points
    `browser.cdp_url` back at One's hidden browser (`BrowserKeeper.plan`'s port) when it is missing or elsewhere,
    so the engine's browser tools never launch a fresh browser of their own (Dec 29 2026: a check run by hand had
    rewritten config.yaml; `tools/scratch-home-check.sh` now refuses a check that could). The hidden browser's own
    health check (`BrowserKeeper.tend`) puts it back within a minute while One runs, `--browser-check` and
    `--chrome-check` say "needs a fix" while it's wrong, and the guard plugin's `hidden.py` refuses `browser_exec`
    with plain words, never a blank browser, while it's missing or the hidden browser isn't answering.
  - **A saved card inside a payment processor's frames** (Braintree's hosted fields, Stripe, Adyen, Square;
    `tools/overlay/tools/one_checkout.py`, Dec 29 2026) is typed only by the vault's own fill, after the person's
    yes for that card on that site: only into frames inside the bound site's own tab (the helper's own tab, its
    origin re-checked before each value) whose origin is one of those processors, with the focus checked inside
    the frame first. Each value is registered for redaction before it is typed, each box is read back by length,
    and no value is ever returned, logged or printed. `read_back` shows card boxes as their length only.
    `checkout_result` reads the order's outcome; after a success or an unknown one a new card fill on that site
    is refused for two hours until the helper says it checked the email and the order list (`checked: true`).
  - **A "verify you are human" / Cloudflare-style challenge** always routes
    to a human ask (`BlockedAsk`), never to the engine solving it itself.
  - **Sending money, email, or anything irreversible** is not something the
    engine's tool surface can do unattended: Mail can only open a visible,
    human-reviewed draft (`one-lint: no-mail-send` plus the Bridge code path
    itself has no send command), and the per-prompt SOUL rule names
    money/send/post/delete as always needing a plain-words yes. The
    enforcement for the irreversible-action class is currently split between
    code (Mail has no send path at all) and the prompt/SOUL layer (money,
    delete) — the SOUL-level ones are a policy, not a hard code gate, and
    should be read as weaker than the Mail case.
  - **Experimental, user-authored connections** (`ConnectionsWorld`'s
    "Something else…" path) are disabled by `ExperimentalGuard` until a real
    read-only test has passed and an explicit `{tested: true}` record exists
    in `hermes/connections.json` — the engine that built the connection
    cannot flip it on for itself; the gate is a separate, static check run
    before every engine start.
  - **The look-only score** (`Improve*.swift`, docs/design-docs/improve-score.md)
    reads the engine's history `hermes/state.db` through `ReadOnlyDB`
    (`mode=ro`, `query_only`, never written or checkpointed) and One's own logs,
    and writes only `improve/` in One's folder. Conversations touching the Nyx
    room, a `confidential/` path or a shared room keep counts but no words, and
    `One --improve moments` leaves them out. The friction log (`FrictionLog`,
    Guards.swift) now uses the same correction finder; it still only appends
    the person's own message and the last reply to `friction-log.md`. The
    phone-chat source names live in `Messenger.phoneSources` (read only here).
- **What this does NOT yet cover**: there is no sandboxing of the *content*
  the engine reads back from a web page before it's added to the model's
  context — a page could contain adversarial text aimed at the model itself
  (a prompt-injection attempt), and nothing here claims to neutralize that at
  the content layer. The mitigations above are about *what privileged action
  the engine can take as a result*, not about scrubbing what it reads. That
  gap is real and should be treated as an open question, not a solved one.

## GitHub backups over SSH (0.9.166)

- A room's GitHub copy may be reached over SSH (`git@github.com:...`). One then sends it with the room's own
  `core.sshCommand` and an empty `credential.helper`: no gh token, no Keychain, no prompt (`GitHubBackup.signIn`).
- One never makes or stores those keys. On Omar's Mac they are one deploy key per repo (write access), no passphrase,
  owner-only (600) under `<support>/keys/brain-backup/`, with a copy in his KeePass. A key opens only its own repo.
- `BackupGit.token` never asks the Keychain while the screen is locked (`BackupGit.screenLocked`), so a locked Mac
  can't get a Keychain window from the backup.

## The engine moves to the Hermes this One was tested with (Hermes 1.0.0 pin)

- Each One carries one Hermes commit (`build.sh` HERMES_COMMIT, `Resources/hermes-commit.txt`) and the installer from
  that same commit (`Resources/hermes-install.sh`, fetched at build time from `raw.githubusercontent.com/NousResearch/hermes-agent/<commit>`).
  `EngineUpgrade.swift` moves an installed engine on another commit to it at launch, before the engine starts, by
  rerunning that installer with `--commit` (Hermes's own rerun path: local changes stashed, the pinned commit checked
  out). Nothing newer than the pin is ever fetched: `hermes update` (which follows Hermes's newest release) is never run.
- The move runs with the installer's scratch HOME (`Installer.run`), never the person's shell files, and never while a
  routine is at work (that launch keeps the old engine). The phone chat's background helper is stopped first
  (`GatewayGuard.stopForNewAccess`) and `Messenger.tend` doesn't start it again until the move is over
  (`EngineUpgrade.running`), so no gateway runs on half-moved files. One's own text patches are put back to Hermes's
  first (`git checkout` of `EngineUpgrade.patchedFiles` only) and re-applied after.
- A failed move is said once in the chat and the existing engine keeps working with One's patches re-applied.
- Hermes 1.0 turned its own Desktop app, Webapp and start-at-login service on by default. One installs with
  `--non-interactive` and never `--include-desktop`, so none of them is built, turned on or installed: Hermes's UI
  never starts for One (Omar, Dec 8 2026). `tools/hermes-ui-off-engine-check.sh` checks it on the real engine.

## Waiting for the programs One starts (Dec 8 2026)

Every place One waits for a program it started (git and git-crypt for backups, codesign and the swap in an update,
the hidden browser, Keychain and Google sign-in helpers) now waits with `Process.waitForExit()` instead of Apple's
`waitUntilExit`, which noticed each end ~68 ms late on the main thread. Only the wait changed: the same programs run,
with the same arguments, environment and folder lock; nothing new is granted. `one-lint: process-wait`.

## One lives in one place: the owner and its windows (Connect to my One, Dec 9 2026)

- A One is either the **owner** (today's One: no `role.json` means owner) or a **window** onto another Mac's One
  (`role.json`: `{"role": "window", "owner": "user@host"}`; `One --role`). `Sources/OneRole.swift`.
- A window holds none of the owner's powers: it starts no engine, no phone chat (so one Telegram bot token is
  polled by one Mac only), no hidden browser (so saved sign-ins stay on the owner), no GitHub backup or iCloud copy,
  no routines. Each of those loops starts with `OneRole.mayRun(...)`, checked by `One --test-role`.
- A role file that can't be read makes a window with no owner, never a second owner: two owners means two
  engines answering the same bot and two backups racing on the same rooms.

## Resolved findings (fixed as of 0.9.81 — kept here as the record of what closed)

These three were tracked as open, unfixed findings as of the 0.9.79 security
pass. All three landed in 0.9.80/0.9.81 and are now **resolved invariants**,
each enforced in code rather than by convention:

- **Over-broad GitHub-login allow-list** — `Access.profile()`'s `logins`
  list no longer includes `~/.ssh` or `~/.git-credentials`. Enforced by
  `Sources/Env.swift` (`Access.profile()`, see the `NEVER add .ssh or
  .git-credentials back here` comment above the `logins` array); verified
  end-to-end with `gh auth`/`git ls-remote` over HTTPS using only the
  Keychain token, with both paths removed from the sandbox profile.
- **`.env` has no permission hardening** — every write to `hermes/.env`
  goes through `Env.writeSecretEnv()`, which `chmod`s the file `0o600`;
  `Messenger.configured` additionally self-heals the mode on read, so an
  `.env` created before this existed gets re-hardened automatically rather
  than needing a manual `chmod`.
- **Update download host is unrestricted** — `Updater.pick` now refuses a
  release asset whose `browser_download_url` host isn't `github.com` or a
  `*.githubusercontent.com` subdomain (`Updater.trustedDownloadHost`,
  checked by `UpdaterCheck.swift` / `One --test-updates`, run by preflight).

## Other update-integrity hardening (0.9.80, not previously documented here)

- Before the swap script replaces the installed app, the downloaded bundle's
  code signature must verify (`codesign --verify --deep --strict`) **and**
  its signing team must match the running app's — a tampered or unsigned zip
  is left on disk untouched and the old app stays in place
  (`Sources/Updater.swift`, proven by fixture bundles in `UpdaterCheck.swift`:
  an unsigned update and a signed-then-tampered one are both rejected before
  anything is touched).
- The swap script no longer sends `kill 0` (the whole process group,
  including itself) when no engine PID is known — it skips the kill in that
  case instead, fixing a bug that could kill the script's own process group
  mid-swap. `docs/RELIABILITY.md` covers this as a reliability property;
  listed here too because it was found during the same security pass.

## Updates, the keeper and missed phone messages (0.9.99)

- The swap script keeps the replaced app in `<support>/update-previous/` (outside the download folder) instead of
  deleting it. The keeper (`One --keeper`, a launch agent inside One.app registered with `SMAppService`) may put it
  back after a just-installed version fails to start three times, only if `codesign -dvv` shows the same signing team
  for both (`Keeper.sameSigner`); the failed one is moved to `update-failed/<version>`, never deleted, and the updater
  never offers that version again (`Updater.pick(skip:)`). The keeper only ever runs `open -g` on the app path One
  itself recorded, and never opens One after a quit (or `kill`) the person asked for.
- Phone chats now keep messages sent while One was off. The `one-missed-messages` engine plugin acts only for senders
  the gateway authorizes (`_is_user_authorized`); messages over 2 hours old are never handed to the assistant: they
  are listed in one note, and the next new message carries that list with the standing rule that sending, posting,
  spending and deleting still need a fresh yes.
- The phone plugins ship as whole folders (`Messenger.installMissed` copies every `.py` file and `plugin.yaml` the
  bundle carries for them, nothing else, into the engine home). When a phone-chat reply promises a helper job with no
  line, `one-phone-tags` makes one extra call to the same main model the chat runs on (the engine's own
  `call_llm`, no tools) with that chat's last 12 messages, asking only for the missing line; nothing it answers is
  sent anywhere but back into that same reply, and a job it names still goes through One like any other helper line.
- Direct phone turns and scheduled runs already use Hermes's gateway `MEDIA:` extractor. One's separate helper-result
  relay did not. `PhoneFiles.prepare` removes deliberate local-file directives from One-authored reports, rejects
  missing, protected, unreadable or oversized files, and `Messenger.send` sends PDF documents and image photos as
  multipart attachments to the same chat. It checks the chat ID, message ID and file ID in the phone API reply
  before sending success text. A failed upload leaves the result unmarked and sends only a path-free failure notice.
  Tests use a stand-in API and files in the test copy, not the owner's chat or files.
- One's direct phone messages (helper results and asks, tells, the hand-off link) go as the chat's HTML
  (`Messenger.post`, `PhoneMarkdown.swift`, Dec 29 2026). Every `<`, `>` and `&` in the text is escaped, so a result
  can't inject its own tags; links become tappable only for `https://`, `http://`, `mailto:` and `tg://` addresses
  (a `javascript:` link stays plain text). A message the chat refuses to format goes once more as plain text, to the
  same chat only; a timeout is not retried, so nothing arrives twice.

## One account at a time (0.9.108)

One never moves work to another signed-in AI account by itself (a work account may sit next to the person's own).
The engine's credential pool would: when the chosen account hit a limit, its next pick was any other signed-in
account. The one-stop plugin (`only_chosen`, `patch_one_account`) makes the pool offer only the chosen account (the
first by priority, plus rows sharing its key); at a limit the turn fails and One asks the person ("Switch to <other
account>, or wait for the reset?", `LimitPause.swift`). Only their tap or their reply in the phone chat
(`One --limit-answer`) switches, and the answer counts for that one job. Checked in `tools/stop-plugin-check.py`.
A pause (a budget, a limit) marks the conversation with its reason, so the engine tells the helper it's paused,
never "they pressed Stop".

## Hand-offs from the phone (0.9.107)

A step only the person can do (a code, a sign-in, a robot check) can be finished from their phone
(`PhoneHandoff.swift`, `PhoneSession.swift`, `PhoneServer.swift`, `PhonePage.swift`):
- **One page only.** One attaches to that one tab's own DevTools socket (`/devtools/page/<id>`), never the browser
  endpoint, and forwards only taps, scrolls, text (max 200 characters, one line) and Enter/Backspace/Tab
  (`PhoneHandoff.allowed`); anything else is dropped and logged. The tab leaving the step's site (other than that
  site's known sign-in hosts) ends the link. No address bar, tabs, downloads or file pickers on the phone page.
- **Short life, one phone.** 10 minutes, or until Done / Not now / the step answered at the Mac; the first phone to
  open it is the only one (a second socket gets 409). The loopback server (127.0.0.1 only) serves only
  `/h/<room>` and `/ws/<room>`; the room is 128 random bits.
- **Sealed end to end.** AES-GCM with a 256-bit key that exists only in the link's `#` fragment (never sent to any
  server; the page drops it from the address bar on load). The tunnel (`cloudflared` quick tunnel, started for that
  hand-off only) sees only ciphertext.
- **Only to them.** The link goes only to `TELEGRAM_HOME_CHANNEL`; off when the phone chat or the tunnel tool is missing.
- **Audit.** `handoff/<id>.audit.jsonl` + `hermes/logs/one-handoff.log`: created, sent, opened (browser, country),
  each input's kind (never what was typed), navigations, refused phones, dropped messages, ended (why).
- Not covered: passkeys and security keys can't be done through a picture of a page (the site's own phone route is
  offered instead), and a person who forwards the link before opening it hands that one page to whoever opens it first.

## Codes and live tabs in hand-offs (0.9.113)

A step only the person can do no longer closes the hidden browser and reopens its page (that lost any page reached
by a form POST: DocuSign's code page went to its log-in page). By kind (`HumanCheck.windowKinds`, `HumanStep.takesCode`):
- **A code** never shows a browser. The engine (`tools/overlay/tools/one_human_step.py`, `code_step`) first looks for
  the code in an inbox One can read: Gmail accounts the engine already holds tokens for (`hermes/google_tokens/`),
  read-only (`messages` list + metadata), only mail newer than the step and whose sender or subject names the site
  (another site's code is never used). Else One's card asks for it in a box; away from the Mac the ask goes to the
  owner's own phone chat (`TELEGRAM_HOME_CHANNEL` only) and the reply is the code: the engine's phone plugin
  (`one-missed-messages`, `take_code_reply`) writes it straight into the step's answer file and the message is
  skipped, so the code never reaches the assistant, the conversation or a log. The engine reads it once, rewrites the
  answer file without it and types it into the still-open tab over that tab's own DevTools socket.
- **A sign-in or approve** is shown as the SAME live tab in One's window (StepWindow), never reopened.
- **A robot check, passkey or security key** keeps the plain Chrome window (they need a real window).

## A code ask always ends (0.9.114)

0.9.113 looped on DocuSign's SMS step (Nov 11 2026): every answer that wasn't a code, and every wrong code, made a new
ask, so the card never went away and a stopped helper kept writing asks for minutes. Now (`code_step`, `_wait`):
- `hand_off kind=code` refuses (`not_a_code_step`, nobody asked) unless the page shows a code box: a phone-number or
  email step has to send the code first.
- The person gets at most 2 codes per hand-off; after the second wrong one it ends with `code_failed`.
- Every answer ends the wait: `no_code` ("I didn't get a code"), `cancelled`, `not_at_mac` (also the literal string),
  `message` (their words, from the helper's orb, a tell or the phone chat: `Model.endHumanSteps`), and the engine's own
  `stopped` (the helper's Stop sets its tool thread's interrupt bit) or `tab_closed`. One also answers `cancelled` for
  a stopped helper's ask (`JobTree.stopHelper`), so its card goes.
- Only something that looks like a code is typed in: 4 to 8 digits, or exactly the box's length in letters and digits
  when the box isn't numeric (`reply_kind`, also in the phone plugin). "no code", "cancel" and any other phone reply
  answer the ask instead (never typed, never shown to the assistant).
- "I'm not at the Mac" on a code card always closes it (`Model.hiddenSteps`); the ask continues in the phone chat when
  there is one, else the engine hears `away`.

## Helper lines from the phone chat

A phone-chat reply's `[helper: …]`, `[tell-helper: …]`, `[stop-helper: …]` and `[done-helper: …]` lines now act like
in One's own chat (`PhoneTags.swift`, engine plugin `one-phone-tags`). The plugin only reads replies whose platform is a
phone chat (never One's own chat, helpers, sub-helpers or routines) and only writes `hermes/one-phone/inbox/<id>.json`;
One acts on each reply once (`one-phone/acted.json`, 24 hours) through the same `Model.actOn` its own chat uses, so a
helper started from the phone has the same rules as any other (asks before sending, posting, spending or deleting).
Results go back with `Messenger.send` to that same chat only (the gateway's own chat id for the reply); a test copy
never reaches the Bot API (`Messenger.standIn`).

In the Telegram chat the same plugin turns a reply's last-line `[choices: …]` into inline buttons. A tap only ever
becomes the person's own message text from that chat (exactly what typing it does, through the gateway's normal
message path and its checks); it can't run anything a typed answer couldn't. Taps go through the adapter's button gate
(`_callback_authorized`, the gateway's allowlist), so nobody else in a chat can answer for them, and the plugin
refuses a tap when that gate is missing. Each set works once and only while it's the newest in that chat. Buttons
use the plugin's own `oc:` prefix, never the engine's shared picker state.

## Memory safety across threads (0.9.85)

- State one thread writes while another reads (the engine's reader thread vs the main thread, two background
  loops) goes through `Guarded` (Env.swift, a lock around every read and write): the engine's callbacks
  (`Engine.onText` and friends) and `BrowserKeeper.lastNote`. The voice's playback state is main-thread only.
  Nothing granted or enforced changes; this closes heap corruption that crashed One (0.9.32 to 0.9.84).
  `make sanitize` runs the audio line under the thread and address sanitizers.

## Known findings / open items (current state of `main`, checked today)

- **Resolved (PER-33): the knowledge-base check now runs in CI.**
  `tools/knowledge-base-check.sh` asserts every mandated doc exists,
  `docs/INDEX.md` has no broken or orphaned entries and AGENTS.md stays a
  table of contents. It ran only in `make check` on the maintainer's own Mac,
  so the docs rules were the least enforced in the repo; it now also runs in
  `.github/workflows/rules.yml`, which has no `paths-ignore` and so fires on
  a docs-only pull request too.
- Track new findings here (or in `docs/exec-plans/tech-debt-tracker.md` for
  anything that's also a code-quality item) rather than letting "we did a
  security pass once" stand in for a current, accurate list.

## Hidden-browser tabs: who opened them, and when they close (0.9.151)

Nov 28 2026: One's hidden browser on 9224 held 41 tabs helpers had left open over days (about 9 GB). The browser
guard plugin now also carries `tabs.py`: around each tool call that can reach a browser it reads the pages of One's
own hidden browsers (`/json/list` on the ports One lists in `hermes/one-tabs/ports.json`: only headless Chromes on
One's own profiles, never their own Chrome) and notes which conversation opened or used each tab in
`hermes/one-tabs/sessions/<session>.json`. It never opens or closes a tab, and copying the plugin now copies every
`.py` it ships with (`BrowserGuard.installPlugin`). One (outside the folder lock, `TabOwners` / `TabSweep`) does the
closing, over each tab's own DevTools close call: never `Browser.close`, never the profile, so sign-ins and cookies
stay. A tab a hand-off is on is never closed; a helper at work or waiting for a yes keeps its own.

## What every bot did, for the main assistant (0.9.155)

Nov 30 2026: a bot changed Omar's X profile in its own chat and the main assistant never knew. The browser guard
plugin now also carries `activity.py` (and its screen words moved to `words.py`): after a tool call that worked, it
writes one line to `hermes/one-activity/seen.jsonl` when the call added, changed, paused or removed a routine, posted,
sent a message, pushed code or published a release, installed, or wrote or deleted a file inside the brain or a shared
room (One lists those folders in `hermes/one-activity/roots.json` at every engine start, `BrowserGuard.installPlugin`).
It only reads the call's arguments; it blocks nothing and never runs anything. The engine can write that file, so One
treats it as information only: a line counts only for a conversation that is one of One's own helpers or bots
(BotActivity.swift), and it only ever becomes a line of text in the main assistant's note. A private room's bot is
logged as a headline (its room's name and a hash of the detail to tell repeats apart); the detail is written only to
that room's own memory, never to the shared log (`<support>/activity/log.jsonl`), the phone chat's news or another
room's note.

## The hidden browser's restarts, its kept sign-ins and the browser report (0.9.156)

Nov 30 2026: EK's hidden browser went down and started again about 20 times in a night, and a sign-in was gone after.
`BrowserRestarts` (One, outside the folder lock) now records each down in `browser/restarts.json` (times, port, crash or
One's own close; no site, page or cookie) and waits longer between restarts while it keeps crashing. Before each start,
with no Chrome on the profile, it keeps a copy of the profile's cookie files in One's own folder
(`browser/lastgood/<profile>-<hash>`, files only the person can read, made with SQLite's own copy) and puts it back
only when a crash left the file broken or mostly empty; disconnecting their Chrome deletes that copy with the rest.
Cookie values are never read: it counts rows by their expiry and copies the file whole. Only one start at a time may
touch a profile (`claim`, and `held`: a live Chrome named by the profile's lock file), so two Chromes never write one
cookie file. Chrome's own messages go to `browser/logs/chrome-<port>.log` through `open --stderr`.
`One --browser-report` and the health row's Send report to Omar build `browser/browser-report.txt` from counts,
versions and log tails with web addresses, site names, emails and the home folder's name taken out; nothing is sent
by One: the tap opens a Mail message to Omar with the file attached, and the person presses Send.
## Their yes on what a bot or helper did (Dec 1 2026)

A Look only timesheet helper added 17 entries to Omar's Basecamp timesheet and a Look only video helper emailed a
contact three times; he had OK'd both in their own chats, and the main assistant couldn't tell that from a helper going
past its job. Now One itself writes down what the person types in a helper's or bot's own chat (and what the assistant
passes on with `[tell-helper: …]`), with the time, in `<support>/guard/heard/heard.jsonl` (BotYes.swift). That folder is
in `BrowserGuard.lockedPaths`, so the engine can read it but never write it: a helper can't make up a yes. Each activity
line that went beyond reading and drafting (anything but room notes and One's own routines) gets their last words in
that chat before it, at most 12 hours old and never a no, as `yes`; with none it is `noYes` and the main assistant sees
it on a line of its own, "No yes from <name> found: …". A Look only helper's is called out of bounds. For a private
room's bot no words are kept outside its room, only whether there was a yes. The guard still can't block a change made
through the browser or email; this makes it visible, it doesn't stop it.
## The bug button and its relay (0.9.161)

- **What leaves the Mac, and when.** Only a report the person has seen on the card and sent with **Send**
  (`BugGate` in `Sources/BugReport.swift`: nothing before Send, Don't send = nothing, ever, once per report).
  The assistant only writes the `[bug-report: …]` line; it can't send. The report is the assistant's line plus
  One's version, macOS, what One was doing, its AI and the last ERROR lines of the week from the engine's
  `errors.log` (never warnings, which carry tool output, and never conversation ids).
- **Taken out before it is shown** (`BugRedact.clean`): the person's own names (what One calls them, their Mac
  account and full name), emails, phone numbers, `/Users/<name>` and `/home/<name>`, private key blocks,
  sign-ins inside web addresses, `password=`/`token:`-style values and "my password is …", known key shapes
  (GitHub, AI makers, Slack, AWS, Google, three-part sign-in tickets) and any 32+ character run of letters and
  digits. The assistant is told to leave out other people's names; the card is the last check.
- **The install id** is a random UUID made on first use (UserDefaults `bugInstall`). It carries no personal
  data; the relay keeps only its SHA-256, and the public issue shows 12 characters of that hash.
- **The relay** (`relay/one-bugs`, a Cloudflare Worker on the owner's existing Cloudflare account) takes JSON
  only, at most 16 KB, 5 reports a day per install, 10 per address (hashed) and 200 a day in all (KV counts,
  kept two days). It files the issue in Donnadieu/one labelled `from-user` and `needs-triage`, with the report
  inside a code block (no @mentions, no early end), and answers One with the issue's address or a plain error,
  never GitHub's own words.
- **Its GitHub key** is a fine-grained token on the owner's account, Donnadieu/one only, Issues read/write (plus
  the required Metadata read). It is the Worker secret `GITHUB_TOKEN` and is kept in the owner's password
  manager. It is never in the app or this repo; One knows only the relay's address.

## Bitwarden's master password: One's box straight to the engine (Hermes audit fix 2)

- Typed only into one masked box in Connections › Passwords (`SecureField`, `ConnectionsPasswords.unlockBitwarden`).
  The view drops it as soon as Unlock is pressed. It is never put in the chat, a bubble, a log, the brain, a
  UserDefault or the engine's config.
- It travels once, as a parameter of One's ACP request `_one/rpc` → `plugin.one-vault.unlock` on the engine's
  session gateway (Hermes's own plugin RPC). `acp_adapter/one_rpc.py` forwards only methods starting `plugin.one-`
  and never logs params; the plugin calls Hermes's own `BitwardenLoginBackend.unlock`, which hands it to `bw` through
  a child-only environment variable (never argv). An error has the password replaced before it comes back; One
  replaces it again. `tools/vault-engine-check.sh` fails if either test password appears in any engine log.
- What stays is only Hermes's own Bitwarden session token, in the engine's memory, under its own idle timeout.

## Password managers: connected only after a real check (Dec 2 2026)

EK's Mac showed 1Password as connected with no `op` on it. Connections now shows Passwords only while One's check
passes (ConnectionCheck.swift, PasswordsCheck.swift). The check is Hermes's own status and read
(`agent/vault_backends/one_vault_status.py`), run with the engine's python inside the folder lock, so it sees exactly
what the engine sees. It prints counts and states only: no login name, no password, no 1Password or Bitwarden error
text is kept (only the error's kind). Env.swift gives the engine two things for 1Password: `OP_BIOMETRIC_UNLOCK_ENABLED=true`
(inside the lock `op` can't read the 1Password app's settings in its group container, so it never asked the app;
the app still shows its own Authorize box, so the person stays in charge) and `<support>/bin` on PATH, where
`OPInstall` puts 1Password's own `op` only after the person's yes, only when codesign says AgileBits (team
2BUA8C4S2C) and Gatekeeper says notarized; anything else is deleted, nothing from Homebrew or a third party.
`one_op_app.py` lets Hermes's 1Password backend read through the app's integration when no token or session is set;
every other path is still Hermes's own. Nothing about a manager is written to the brain.

## Hermes approves everything; One asks (regression fix, Dec 8 2026)

- Omar: "Hermes initializes and we run it as, 'Hey, you approve everything.' The layer that sits on top is One. One is
  the one that may handle and ask questions about destructive or dangerous commands."
- The engine runs with `HERMES_YOLO_MODE=1` (Env.swift), as it did up to 0.9.168. Hermes's hardline floor (`rm -rf /`
  and the rest of its unconditional blocklist) and Omar's own `approvals.deny` rules still block under it. One's
  browser guard still blocks a visible browser window outright, and a "Look only:" helper still can't save or push.
- A permission request that still reaches One (a file edit, Hermes's MCP spend gate) is allowed by One; none goes on
  a yes card. One's own asks (sending, posting, spending, deleting, merging, installing) are the assistant's, in plain
  words with tap answers, before it acts.
- From 0.9.169 to 0.9.171 (#211, commit 884d65c, and #218 on top) One dropped YOLO, wrote Hermes's smart approvals
  (`approvals.smart_policy`) and an OpenArt spend limit, and sent Hermes's raw prompts to the yes card; routines' flagged
  commands were denied. One takes back that policy and that limit at the next engine start.
- Dec 31 2026 (Omar: "no one using One … ever sees a raw engine approval card, code, command text … or any other engine
  internals"; "every existing install gets it on update and every new install has it from day one"): Hermes 1.x's
  background helper, where every chat now runs, drops `HERMES_YOLO_MODE` at its start, so its command check was back
  on and Omar's phone got Hermes's card with a whole Python script in it. Every engine start now sets
  `approvals.mode: off` (Hermes's own switch for the same bypass; its hardline floor and `approvals.deny` still block
  under it) and `cron.wrap_response: false` (`AskFirst.engineDefaults`, EngineAsks.swift), on a new install and on
  one that updates alike. `security.protected_instruction_files` stays on: a write to SOUL.md or AGENTS.md from the
  phone still asks. In a phone chat One's plugin (`one-phone-tags/plain_asks.py`) turns any card that still comes into
  one plain sentence with Yes / No (the engine's once / deny; never always or this session), its timeout into one
  plain line, and keeps a reply to an unwrapped routine report framed as a reply to a past report. One's own chat
  shows an ask with no allow option as one plain sentence too (`AskFirst.line`), never the command.

## His yes, given where he is, lets the action through (Dec 8 2026)

Since the regression fix above, no Hermes approval reaches the yes card, so what follows is dormant: it acts only on
an ask Hermes sends with no allow option.


- Twice Omar said yes on his phone and the approved action (a merge, a force-push on a PR branch) waited on the Mac's
  yes card and timed out. Now, before the card, One looks for a yes of his that covers the ask (`YesLink.swift`). It
  counts only when it is tied to a message he really sent: a bubble in One's own chat, or a phone-chat message with
  the phone's own message id (the one-phone-tags plugin reads it from the engine's stored messages; a routine's report
  stored there has none). A yes the assistant passes on with [tell-helper: …] counts only when it quotes such a message
  (or, quoting nothing, his own last message is a yes). Tool output, web pages and emails never become his messages, so
  "Omar said yes" in any of them is nothing.
- These records live in `guard/heard/`, which the engine can read but never write. A yes covers only the kinds it
  names: merging, releasing, installing and overwriting a branch may be named by the job or the passed-on message;
  posting, sending, money and deleting only by his own words or the message he answered, and only for 3 hours. His
  latest word to that helper being a no or a wait holds everything. Anything else Hermes flags is covered only by his
  yes to that very ask.
- With no such yes, the ask also goes to his phone chat with Yes, do it / No buttons (at once when he's away from the
  Mac). The ask is written to `guard/yes-asks/` (engine read-only); his tap comes back through the one-missed-messages
  plugin as `one-phone/yes-answers/<id>.json` and never reaches the assistant. That answer file is in the engine's
  home, so a helper that set out to forge one could; One accepts it only for an ask it sent, after it was sent. A
  timeout is told in the phone chat, and a later yes there is recorded and sends the helper back to try once more.


## The shared-room hold keeps every file it holds (Dec 8 2026)

- A new file in a shared room that copies a line from a private room is moved out of the shared room, into
  `held/<room>/<its path in the room>`. Until this fix it went to `held/<room>/<its name>`, removing whatever was there:
  on Dec 8 four new bot souls (four `SOUL.md`) and eight bot cards (`bot.md`) became one of each, and the rest were
  lost. Now each file keeps its path, an earlier held copy is never removed (a second one at the same path is
  "<name> (2).md"), and putting one back (`released`) checks that exact copy. The assistant's note lists the same paths.
- Only a line that belongs to ONE private room counts as private. A line two private rooms both hold is a rule or One's
  own text (a fact crosses rooms only as a reworded "(from <room>)" line), and the lines One itself writes in every
  bot's card, soul and memory (`SharedGuard.oneWritten`) never count. A real private fact copied in is still held.
- `One --shared-guard open <room>` turns the hold off for one shared room on this Mac, when the owner says everyone in
  it may see everything (Omar for Co-Founder: EK may see all of it); `hold <room>` turns it back on.
- A bot whose `bot.md` is missing gets it written again from One's own bot list at launch (`Bots.mendCards`); a
  missing memory.md is not replaced (the old one may be held).

## Turning One's engine plugins on never turns another off (Dec 28 2026)

One's guard plugins (the browser guard, ask-first, spending limits, the phone chat's one-phone-tags and others) each
turn themselves on with `hermes config set plugins.enabled <list>`, a read, then a write of the whole list. On Dec 28
2026 at 10:07 PM two of those ran at once and the later write dropped what the earlier one added: the phone chat started
without one-phone-tags, one-missed-messages and the usage meter. `hermesRun` (Sources/Installer.swift) now runs every
`plugins.enabled` write one at a time (`BrowserGuard.pluginWrites`) and merges it with the list on disk at that moment
(`BrowserGuard.mergedPluginWrite`), so a write only ever adds; nothing is turned off this way. The phone chat waits until
its own plugins are on before it starts, and checks its log once connected (`Messenger.checkLoaded`): it starts itself
again once if one-phone-tags didn't load, and tells the person plainly if it still didn't. Check: `--test-gateway`.
