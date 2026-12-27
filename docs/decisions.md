# Decisions

Design decisions that are easy to undo by accident. Newest first. Each says what was picked, what was rejected and
the evidence.

## Context as a budget: each kind of addition has its cap, and the phone chat stops repeating itself (0.9.203, Dec 27 2026)

The design review's row 5. Measured Dec 27 2026 from the engine's own store, over 7 days:
- **Phone turns:** a median 908 characters typed, plus about 3,800 added by One on every turn. That was the same
  811-character phone rule each time, and the same news (helpers' status, the "worth remembering" list).
- **History:** one phone chat's live history held 12 copies of the rule, 46,033 characters.

**Picked:** the phone plugin sends its rule only when the chat's history doesn't carry it: on the first turn, and
again after a shortening drops it. It sends its news only when the news changed. Replayed on that chat's last 30
turns, One's additions went from 114,798 characters to 22,077 (81% less).

**The budget, one line per kind of addition:**

| What One adds | Its cap | Kept by |
|---|---|---|
| App notes, a chat's first turn | 10,000 characters | `PromptSizeCheck` |
| App notes, a later turn | 3,000, and never the same block again | `PromptSizeCheck`, `NoteCache` |
| Phone rule | once per chat history | `phone-tags-check` 6b |
| Phone news | 3,000, and only when it changed | `NEWS_MAX`, `phone-tags-check` 6b |
| A bot's soul, on its routine's first turn | 4,000 | `one-souls` `CAP`, `souls-check` |
| Decisions, after a shortening | 5,000, once | `decisions.py` `CAP`, `decisions-check` |
| A lost chat's recap | 6,000 for the earlier part, plus the last 12 messages | `ChatRecap.earlierCap`, `HelperWorkCheck` |
| Memory and profile (engine) | 2,200 and 1,375 | the engine's memory tool |
| One tool's output (engine) | pruned past 48k tokens | `EngineCompaction` |
| The whole chat (engine) | shortened at 250k tokens | `EngineCompaction` |

**Rejected:** one total cap per turn across plugins. Each plugin can't see the others' additions, and a per-kind
cap names who to fix.

## Decisions and their reasons outlive every shortening of a chat (0.9.203, Dec 27 2026)

The design review's row 12 (compaction with reasons). The engine's summary of a shortened chat has "Key
Decisions" and "Resolved Questions", but each new summary is written from the last one, so older decisions thin
out. One long chat on Dec 26-27 said "Earlier decisions still apply (see the previous summaries)", and those
summaries were gone.

**Picked:** `decisions.py`, in the guard plugin.
- **After each shortening** (`post_compaction`), it copies both sections' lines from the new summary into one
  file per chat that only grows: `<hermes home>/decisions/<chat>.md`. Repeated lines are skipped. A chat moved to
  a new id keeps its list.
- **On the next turn** (`pre_llm_call`), the chat is handed the whole list once, newest kept within 5,000
  characters, with the file's path.
- **No AI writes it:** the lines are the summary's own, copied.
- **On that chat's real summaries:** 9 shortenings kept 82 decision lines, against 11 in the newest summary.
  It takes 8 ms.

**Rejected:**
- Asking the summarizer to carry every old decision forward: the summary would keep growing and still rewrites
  them.
- Writing them into a room's memory: a chat isn't always one room's, and room notes are for facts he decided.

## A lost chat comes back with what came before, not just its end (0.9.203, Dec 27 2026)

The design review's row 11. When the engine couldn't reopen a saved conversation, the new one was handed only the
last 12 messages on screen. Anything asked earlier that day was gone, so he had to repeat it.

**Picked:** `ChatRecap.swift`. The earlier part comes back in short, oldest first, then the last 12 messages word
for word.
- **Each earlier message** is one line: what he asked; or the answer's first sentence, the helpers it started and
  the choices it put to him.
- **Size:** within ~6,000 characters, keeping the newest. An 800-message chat comes to about 8,300 characters in
  all.
- **No AI writes it.** It's made from the messages themselves, so it can't invent anything, and it costs nothing.

**Rejected:**
- An AI summary at restart: it costs a call and can be wrong, at the moment he's waiting.
- Handing back the whole chat: it fills the new one before it starts.

## The brain search finds a note asked for in other words (0.9.203, Dec 27 2026)

The design review's row 13. `One --search` matched words, close spellings, then some of the words. A question in
other words than the note's ("dentist appointment" for "Teeth cleaning with Dr. Patel") found nothing, or a
wrong note.

**Picked:** `MeaningSearch.swift`. When no note has all the words, notes are ranked by meaning, using macOS's own
word meanings (`NLEmbedding`). It's on the Mac and free, and nothing is sent anywhere.
- **Scoring:** each asked word meets the closest word in the note, and the note's score is the average. An exact
  word scores 1.
- **What's shown:** notes above a floor (0.4), within 0.1 of the best, and close to every asked word, so "hedge
  spaceship" stays "some words".
- **Typos:** a word macOS doesn't know (a typo, a name) leaves it to close spellings, as before.
- **Measured** in `BrainIndexCheck` on 12 made-up questions, in the top 3: 5 found by words alone, 10 with meaning.
  On his brain (8,640 pieces) a meaning search takes about 0.8 s, and it only runs when the words find nothing.

**Rejected:**
- Apple's sentence embeddings (`NLEmbedding.sentenceEmbedding`, `NLContextualEmbedding`): 2 and 1 of 5 right on
  the first test.
- An embeddings service: it costs money and sends his notes out.

## A goal is done when its count says so, and stops at its due date (0.9.203, Dec 27 2026)

The design review's row 27 (goals as predicates). Before this, a goal ended only on the judge's opinion and the
turn budget:
- the count from a file or a command was used only to grant more turns, so a goal could end at 3 of 5 boxes or run
  on at 5 of 5;
- nothing ended a goal by time.

**Picked**, in `one_goal_progress.py`:
- **Done by its count.** When the count comes from a file or a command, it decides done. The judge's "done" below
  the total keeps it going, told what the count says. A full count ends it, whatever the judge says. A count the
  reply itself gives is its own word, so the judge decides there, as before.
- **A due date.** A goal that names one ("by 2026-12-31", "due 2026-12-31 17:00") pauses once when it passes undone,
  saying so.
- **An expiry.** Every goal pauses once after `goals.expire_days` days running (14 by default). /goal resume carries
  on, for another 14.
- The app says both plainly (`Goals.timeUp`).

**Rejected:**
- An end date on every goal: most goals are open-ended, and their limit is the turn budget.
- Stopping at the due date for good: the work so far matters, so it pauses and he decides.

## A phone yes is no wider than the keyboard one (0.9.203, Dec 27 2026)

The design review's row 33 (remote approval), and its row 23 (a late yes: read the reason again). On the Mac each
yes card has its own button, and a yes in One's chat covers 20 minutes (`YesLink.mainWindow`). On the phone:
- a "Yes, do it" answered the newest open ask, even with two waiting;
- a tap 12 hours later still sent the helper back to do it, without showing what it was.

**Picked:**
- With two or more asks open in his phone chat, a bare tap is taken by none of them. He's shown them numbered, with
  their questions, and "Yes 2" (or "No 1") answers that one. A bare "No" stays the newest one's, as before: a no
  can't do harm.
- A yes more than 20 minutes after its ask doesn't count yet. One shows the ask again, whole, with when it was
  asked, and from then a tap counts as usual. A late "No" counts at once.

**Rejected:**
- Dropping a late yes: he'd lose it without a word.
- Inline buttons tied to each message: the phone plugin gets his taps as plain words (a reply keyboard).

## Raw keys and passwords stay out of the AI's context (0.9.202, Dec 27 2026)

The design review's row 26. Omar granted the engine his home folder, .ssh, .gnupg, .one-signing and the Keychains
folder, so releases, signed commits and pushes work from a helper. Narrowing that grant would break those. What
leaks is a key printed into a chat, where the model and its provider see it. Replayed on 60 days of his calls, 9 did
that: a GitHub token, whole or in part, and the KeePass master password, next to other output.

**Picked:** `keys.py` in the browser guard.
- Before a call runs: a print of a raw key is held, with what to do instead. That covers:
  - `security … -w` shown in the chat;
  - a private SSH key, found by its first line;
  - the KeePass key file;
  - the signing folder's files;
  - a raw keychain file;
  - gpg's private keys.
- Using one runs as before:
  - `$( )` and `<( )`;
  - a pipe into another program (`| keepassxc-cli`, `| gh auth login --with-token`, `| wc`), or `{ …; } |`;
  - git, ssh, gpg, codesign, notarytool;
  - copying for a backup.
- On a result: values that look like real secrets are redacted in terminal, code and file reads (64 results in 60
  days, all real tokens). Code (`apiKey: process.env.X`) and tokens in links are left alone, because helpers open
  sign-up and confirmation links.
- A write with the placeholder in it is held, so a redacted value is never written back over the real one.

**Rejected:**
- Holding every read of an `.env` or a `security … -w`: 505 holds in 60 days, nearly all of them names-only reads or
  a token used in `$( )`.
- Taking the folders out of the sandbox: releases and signed pushes from helpers would stop.
- Redacting browser and web results: a page's own tokens are its business, and the helper may need them.

## The safety records survive a power cut; a cut-off at any point never sends twice (0.9.202, Dec 27 2026)

The design review's rows 7 (atomic replacement) and 19 (fault injection). The checkpoint's used yeses, its holds and
the one-window browser yes were renamed into place, or written straight over, with no flush. Its "sent" ledger used
os.fsync, which on a Mac stops at the drive's own cache. Now they all go through `durable.py`:
- written aside;
- fcntl F_FULLFSYNC;
- renamed into place;
- the folder flushed.

`tools/fault-sweep.py` cuts a whole send off at each of its 20 write points and at the send's own two points, for a
post on his phone yes and a paid spend. It does that 40 times, starts One again twice after each cut, and checks:
- it went out at most once;
- it never went out without a yes;
- out but not written down is held as "may already have gone out".

A copy of the checkpoint that forgets the yes it used posted twice in the sweep, so the sweep does catch it.

**Not changed:** One's other state files (chat layout, cards, notes) stay `.atomic` (renamed, no flush). Losing their
last seconds in a power cut costs a redraw, not a second send. The turn journal was already flushed.

**Rejected:** F_FULLFSYNC on every unwatched step the 24-hour cap counts. It costs a disk flush per AI call, and a few
steps lost in a power cut only makes the cap a little later.

## A helper with no progress is stopped, not only labelled (0.9.202, Dec 26 2026)

The design review's row 22. After 20 quiet minutes One nudges a working helper once (the note his Nudge sends); if
nothing moves in the next 10, One stops it the way Stop does and says so on its orb. Waiting on him, another build,
its sub-helpers or its question to him never counts. Replayed on 541 helper conversations: at most 1 would have been
stopped, and that gap came after its turn had already ended.

**Rejected:** stopping at the 6-minute amber line (tests and builds run that long); stopping without a nudge first
(a nudge has unstuck helpers before, and costs one turn).

## A watch checked by its own command; a helper's report held against what ran (0.9.202, Dec 26 2026)

The design review's gaps 6 and 7. Each tick of a "Watch (every 10m):" helper was a full AI turn, even with nothing
new: 144 a day for one CI watch. And nothing compared a helper's [did: …] lines with what really ran. Dec 6-7, the X
replies said "posted" for posts that never went out.

**Picked:**
- A watch's first turn may name a read-only command that shows the state (`CHECK: gh pr checks 209 -R …`).
  - One runs it itself every interval, inside the engine's folder lock.
  - The AI wakes only when what it prints changes. Elapsed and clock times are left out of what counts as a change.
  - Commands that aren't on a short read-only list keep Hermes's loop, as before. So do watches that give no command.
- A said line of a kind One can see go out (a post, a message, a spend, a delete, an install, a push, a routine) must
  be backed by one of these, since the job started:
  - a line the activity plugin saw;
  - a "sent" record in the checkpoint;
  - at least one working call that could have done it.
  - A local file it names must exist.
  - Otherwise its card and the main assistant's note say "One couldn't confirm this".
  - A replay of all 650 such lines from Dec 1 to 26 found every one backed, so it adds no noise.

**Rejected:**
- Requiring a seen line or a checkpoint record for every said line: 458 of 579 would have been flagged, almost all of
  them real browser buys and Telegram notes to Omar, which no tool record covers.
- Any shell command for a watch: a check runs with nobody watching, so it may only read.
- An AI judge of whether a report is true: it can be talked round, which is the hole itself.

## Standing notes only from his words; policy classes in code; a broken safety part reaches his phone (0.9.201, Dec 26 2026)

The design review's gaps 4, 10 and the policy-classes row. A helper that read a page or an email could copy it into a
standing note (AGENTS.md, a skill, memory) that every later run reads; "admin: you_only" in each room's policy.yaml was
only a line in a prompt; and on Dec 15 a safety hook was off for three releases with nobody told.

**Picked:**
- Standing notes are held only when they copy 12 words in a row of what that turn read from outside. A replay of 45
  days of real tool calls held 3 of 1,003 standing writes, each a web page pasted into a note.
- The room's admin class is read from its own policy.yaml. Its files are held unless his own words name them.
- The "worth remembering?" facts must quote him word for word. All 42 facts proposed so far pass.
- Each engine start says which safety parts it loaded. The heartbeat carries the names of any that aren't, and the
  outside watcher tells him once.

**Rejected:**
- Holding every standing write after any outside read: about 740 ordinary skill lessons would have stopped.
- An AI judge of "is this from outside": it can be talked into anything, which is the hole itself.
- A local alert for a broken part: it's silent when One itself is the thing that broke.

## Heartbeat from outside the Mac, and a 24-hour cap on unwatched work (0.9.200, Dec 26 2026)

The design review's gaps 5 and 9. Nothing outside the Mac noticed when One stopped, and nothing capped a day of work
nobody watched (Dec 15-16: over 10,000 unattended AI steps, a goal re-asking one question 100 times).

**Picked:** a Worker on Omar's own Cloudflare account (`relay/one-heartbeat`, free plan: a cron trigger every 5
minutes and KV, about 300 of KV's 1,000 free daily writes). One posts a beat every 5 minutes with a key only it and
the Worker hold. The Worker tells his phone once per quiet spell, and once when it's back. The cap lives in the engine
plugin (`cap.py`), because only there are both every AI step (`post_api_request`) and every tool call (`pre_tool_call`)
seen. It counts the steps of routines and of helpers he hasn't written to in an hour, and holds their next tool call
past the cap. The main chat and a helper he's with are never held. Paid spends count from the checkpoint's ledger.

**Rejected:** a paid uptime service; an AI-run watch routine (it would cost a model call every check and would stop
along with the Mac); capping by dollars (the engine's cost estimate is missing for subscription logins, so steps are
the count that's always there).

## Sends, posts, spends and deletes wait for his yes to that exact one, in code (0.9.199, Dec 26 2026)

The persistent-agent design review (Dec 26) found asking first was a rule the assistant followed, not a gate: the
engine runs with every approval allowed (EngineAsks.swift), and the real failures were X posts going out twice, "Post
all" (Dec 15) also posting 2 old drafts he never saw, and 2,720 OpenArt credits spent with no yes (Dec 16).

**Picked:** the engine plugin's `checkpoint.py` holds a short, named list of calls (send_message to anyone but his
own chat, email sends, texts, the X post and reply scripts and posting CLIs, paid generation tools and APIs, money
APIs, deletes through connected apps) until a yes of his covers that exact call. The call's key is a hash of the call
itself, so a changed text, recipient or amount is a new key. The yes is read only from his own messages, where the
engine can't write: the phone chat's rows (sessions whose source is a messaging platform, with the phone's message
id; One's own chats store prompts with ids too and never count), `guard/heard` (helper chats, and the main chat as
`main:<conversation>`). It must answer a message that shows the call's check code or its exact text and target.
Money and deletes need a yes given after the hold. Each yes goes once. A durable ledger (sending, then sent or
failed, fsynced) is read before every try: sent, or sending with no result (cut off), is never tried again on its
own; failed frees the same yes for one more try. Practice runs (`--dry-run`) and help pages pass.

**Rejected:** routing these through the engine's own approval prompts (reverted in #238, it broke ask-first), and
force-pushes in the same gate (helpers force-push their own PR branches hundreds of times a month; merging,
releasing and force-pushing stay with YesLink).

**Known limit:** a send made by clicking in a browser page, or by a script that isn't on the list, isn't seen here;
the activity record still notes browser and script effects. The plugin runs inside the engine's folder lock, so its
own ledger sits in the engine's home; the yes it trusts never does.

**Guard.** `tools/checkpoint-check.py` (preflight part 3) replays the three failures; `CheckpointCheck.swift`
(`--test-helpers`) keeps the main chat's record. Replayed over 45 days of real tool calls on Omar's Mac: no false
holds left on Stripe setup, Resend domains, gmail help pages or label changes.

## A shared room's backup starts again from GitHub's latest, never a rebase (0.9.198, Dec 25 2026)

Dec 25: One told Omar's phone "Co-Founder couldn't be backed up to GitHub: GitHub has newer changes from another
computer". There was no other computer: an older 5-minute routine on the same Mac also sent the room to its GitHub
copy, and it pushed between One's look and One's send while two notes were being edited.

**Picked:** a shared room's working copy follows iCloud, never GitHub, so a send refused by a newer save starts the
pass again from GitHub's latest (the same fetch and `reset --mixed` the pass starts with) and sends the room as it is:
up to 3 tries, then quietly a minute later. The other save stays in the copy's history. One route per room: the old
routine stands down when One backs the room up. Other rooms' clashes no longer say "from another computer".
**Rejected:** `pull --rebase` for shared rooms (there is nothing to put together when iCloud is the truth, and it
failed on the same note), a force push (it would drop a save nobody checked), and a lock shared with the routine (two
working copies, so a lock on one never covers the other's send).

## Hide the orb: a saved setting, shown again from the Dock (0.9.182, Dec 10 2026)

Omar, Dec 10: the floating orb came out whenever One's window was closed, minimized, hidden or covered, with no way
to turn it off.

**Picked:** right-click the orb › Hide the orb saves `orbHidden` (UserDefaults). `Floater.show()` refuses while it's
on, so every path that called it stays dark; `syncOrb` and the 1-second watch put a leftover orb away. Right-click
One's Dock icon › Show the orb clears it; a Dock click still only opens One. The push-to-talk key still brings the
orb while held (an explicit ask). Lines only the card carried (a yes waiting, a held quit, a push-to-talk reply) go
to a Mac notification while it's hidden. **Rejected:** a setting in a screen (One has none; the orb and the Dock are
where he'd look) and hiding only until the next launch (he asked for it to stay off).

## Two bots' notes are held only when nothing moved (0.9.181, Dec 10 2026)

Dec 10: "handed work back and forth 4 times in half an hour" held GM VCFG, CTO VCFG and VCFG Critic many times, and
each one was real work (an approval, a new draft version, a finished deploy, Omar's go). Busy is not a loop.

**Picked:** `HandoffLoops.hold` holds a note only as an echo: word overlap of 0.8 or more with the same bot's note to
the same bot in the last hour (Dec 10's closest real pair was 0.5), no new version, commit or verdict named, and no
file the bots work in changed since their last handoff. A reviewer sending the same item back twice for the same
reason goes to the owner as a decision, both sides in one line each, not back and not to the main assistant. Twenty
between the same two in an hour is the cost ceiling. **Rejected:** a smaller count or a shorter window (any count holds
a busy day of real work) and text similarity alone (the same words can carry a new draft underneath).

## Routine sign-ins on a subdomain, and Show me the window on every hidden browser (0.9.180, Dec 10 2026)

Dec 10: "Then It Clicked: start title tests" needed `studio.youtube.com` on port 9333. YouTube's sign-in cookies sit on
`.youtube.com`, and `RoutineCare.signedIn` counted only cookies of the site itself or its subdomains, so Studio read as
signed out while it was open and signed in: the routine was paused and a needs-you card showed. Its Show me the window
did nothing: `HumanCheck.begin` only opened a window for One's kept browser (9223); the log said "the window couldn't
open for this browser (port 9333)" six times.

**Picked:** a domain cookie (`.youtube.com`) counts for a site under it, as the browser itself sends it there.
`One --routine-care need` warns on a YouTube or Google subdomain and prints the need every other routine uses. Show me
the window works for any of One's hidden browsers; after it, one the keeper doesn't keep starts again hidden on its own
port and profile, with only its allowed switches (`HiddenBrowser.requestArguments`). **Rejected:** refusing a subdomain
need outright (a site may truly sign in on one) and leaving 9333 on the live view (it never showed).

## 1Password's command-line tool: each check by its exit status, and the build for the Mac's chip (0.9.179, Dec 9 2026)

Bug #267 (EK, macOS 15.6.1): Connections › Passwords › 1Password › Install it always said the download "didn't check
out". It failed on every Mac: `spctl -a -t install` prints nothing when it accepts unless given `-v`, and One looked
for the word "accepted". Reproduced on Omar's macOS 26.6.2 Apple-chip Mac with One 0.9.178; a throwaway probe on
GitHub's macos-15 (15.8.3), macos-15-intel (15.7.9), macos-26-intel and macos-26 runners showed the same silence on all
four, and every check passing on 1Password's real op 2.43.0. One also always fetched the arm64 build ("Bad CPU type in
executable" on Intel).

**Picked:** four named checks, none looser than before (`OPInstall.verify`): signature (`codesign --verify --strict`),
team (a code requirement: Apple-issued Developer ID Application, leaf team 2BUA8C4S2C, plus `TeamIdentifier`),
notarization (`spctl -a -v -t install`: exit 0 and "accepted"), runs (the op prints its version here). The download
matches `hw.optional.arm64`. A failed check is logged by name to errors.log (the bug button sends it) and the person is
pointed to 1Password's own installer page. **Rejected:** dropping spctl to a soft check (the triage's idea; notarization
would then go unchecked) and switching to the universal .pkg (needs `installer`, an admin password and /usr/local/bin).

## Waiting for a program: noticed at once, not on the next run-loop wake (0.9.178, Dec 8 2026)

Dec 8: check part 2 ran past its 3 minutes (3 min 1 s, then 3 min 10 s on main), and the GitHub backup check took 140 to
150 s for about 22 s of real git work. Apple's `Process.waitUntilExit()`, called on the main thread, noticed each
program's end about 68 ms late (200 runs of /usr/bin/true: 13.6 s against 0.24 s). The backup check runs git about
1,400 times; One's own backups, updates and engine calls paid the same wait.

**Picked: `Process.waitForExit()` (Sources/ProcessExit.swift) everywhere,** a short poll that keeps the main run loop
turning; `one-lint: process-wait` bars `waitUntilExit`. The backup check now takes about 40 s and times 40 program runs
(under 1.5 s). **Rejected:** moving the backup check to its own part (hides the cost; the app pays it too) and Intel
runners (they start fast but every part ran 3 to 6 minutes, PR #248).

Also in 0.9.178: a brain with no rooms no longer crashes the Rooms map (index out of range in `RoomGraph.start`). On CI
that crash's "quit unexpectedly" dialog took the focus from the long-paste check 30 s later: its flaky failures
(#245). Runners now write crash reports without a dialog.

The rest of 0.9.178 (each decided in its own PR): long chats compact sooner (#244), Stop's answer waits until the goal
is paused (#246), shared-room holds keep every held file (#258), a window onto another Mac's One runs nothing of its
own (#259), and `One --tidy plan` lists what the garbage collector would clear, changing nothing (#261).

## A GitHub backup over SSH needs no Keychain (0.9.166, Dec 3 2026)

Dec 3, 02:51 AM: with the Mac locked, every GitHub backup stopped. gh keeps its sign-in in the login Keychain, which
locks with the Mac, so `gh auth token` gave nothing; the brain's own backup said "GitHub isn't signed in" every hour,
and a plain `git` falls back to the osxkeychain helper, which can put a Keychain window up. Omar: take the backups' sign-in
out of the Keychain, and no Keychain window from them.

**Picked: a copy whose `origin` is SSH (`git@github.com:owner/name.git`) is sent with its own key** (the room's
`core.sshCommand`, no passphrase, no agent, `credential.helper` empty), never through gh: `GitHubBackup.signIn`. Its hourly
look at GitHub (private? shared?) still uses gh and simply waits while the Mac is locked. The daily and hourly checks (`GitHubVerify.fetch`, `confirm`) read an SSH copy with its key too, so a
working key counts as signed in and no "GitHub isn't signed in" alert goes out (Omar got one for Co-Founder at 7:03 AM). `BackupGit.token` doesn't ask the
Keychain at all while the screen is locked. **Rejected:** reading the token from KeePass (One opens KeePass with a master
password kept in the same Keychain, also shut while the Mac is locked) and keeping a token in a plain file. HTTPS copies
work as before. Guarded by the SSH lines in `--test-github-backup`.

## A message going into one helper holds up nobody else (0.9.165, Dec 2 2026)

Dec 2, 10:38 to 10:55 PM: a tell to one helper waited behind that helper's 26-minute turn (the engine runs a `/steer`
that finds no turn of its own to steer as a queued prompt). While it waited, the main chat's reply, ready in the engine
at 10:46:44, only showed after Omar pressed the top Stop, and two finished helpers said "No progress" until nudged.
Every turn's end waited on one app-wide `steeringNow`.

**Picked: one in-flight message per conversation** (the main chat or one helper). A turn's end waits only for its own
conversation's message, and messages to different helpers go in side by side, still one at a time and in order for each.
**Rejected:** a time cap on the wait (a message still on its way into that same helper belongs to its turn; cutting the
wait would mark it done while the engine runs the message). Guarded by `SteerGateCheck` in `--test-helpers`.

## The bug button opens a Report a bug window (0.9.163, Dec 2 2026)

Omar: "All I saw was what went wrong at the bottom of the chat but it was not clear to me that I was entering a bug
report… I don't have the audio set up right now so it's very silent."

**Picked: one window, the same glass sheet as a bot's About/Edit** (Claude Design "Report a bug - Glass sheet", approved
by Omar). Its ladybug, title and boxes say "bug report", so it reads with the sound off. They must write what went wrong:
Send stays off until they do. The assistant asks at most two short questions inside the window, in a conversation of
its own; nothing goes to the main chat. The exact report, then Send. **Rejected:** the chat flow of 0.9.161 (it looked
like any other message), and attaching a picture of the window (Omar: "no attaching pictures or anything like that";
a picture can show the chat, and the report is public). Guarded by `--test-bug-report` parts 4 and 5, which render
each step and read its words back.

## Connections icons stay tappable while one is open (0.9.162, Dec 2 2026)

EK: "When I'm selected in email I can't click to the other icon." Connections and the setup tour share one canvas
(`WorldCanvas`). Its `picking` flag means two things: the look (the others dim) and, before, whether taps land.

**Picked: taps are their own flag (`tapAlways`), on for Connections, off for the tour.** The tour keeps ignoring taps
while the assistant talks over the icons; Connections dims the others but every icon answers, and switching clears
the way picked under the last one. **Rejected:** `picking: true` in Connections, which would lose the dimming that
shows which one is open. Guarded by `--test-connections-switch` (real clicks, a picture after each switch).

## The bug button (0.9.161, Dec 2 2026)

A user asked for an easy way to report bugs; Omar approved the design.

**Picked: one ladybug at the top right, and the chat does the rest.** No form, no new screen or setting. The
assistant asks "What went wrong?" and at most two follow-ups, then writes one hidden `[bug-report: …]` line. One adds
its own facts (version, macOS, what it was doing, its AI, the week's ERROR lines), so the person is never asked for
logs.

**Picked: show the exact report, send only on Send.** The ask-before-posting rule: the card under the reply is the
whole report, already cleaned of names, emails, phones, home folders, keys and passwords. Don't send means nothing
leaves. The assistant can't send it.

**Picked: a tiny relay, not a GitHub key in the app.** A Cloudflare Worker (`relay/one-bugs`) holds a fine-grained
key that can only touch this repo's issues, and limits each random install id to 5 reports a day. A key inside a
public app would be anyone's.

**Rejected: an email address or a form on the website.** Both need the person to leave One and type it all again,
and neither can add One's facts.
## Connections: Connected only after a real check, from Hermes; Google never goes to the Mac apps (0.9.161, Dec 2 2026)

**Problem.** Ek, on their own Mac: "With calendar, I've just disconnected everything but there's still a green
checkmark that says 'connected,' and when I click disconnect it still says connected." And: "when I click Google… I
expect some kind of Google Auth to come up, but it just goes through my Mac calendar" (Gmail went to the Mail app the
same way). Their ask: "There needs to be some way to validate that these connections are actually set up." Connected
came from saved labels (`googleConnected`, `mailConnected`) and the Mac's calendar permission; Disconnect cleared the
labels only, so the permission brought the check straight back. Calendar › Google with no Google key fell through to
the Mac's Calendar. Root cause upstream: the old rule "Email/Calendar = the Mac's own accounts ONLY".

**Picked.**
- Use Hermes, don't rebuild it (Omar, Dec 2 2026). Reused from Hermes's google-workspace skill: the token files, the
  key, the scope list, the Gmail check (`google_api.py gmail labels`: the inbox's label list), the Calendar check
  (`setup.py --check-live`: one calendar listed) and Disconnect (`setup.py --revoke`), run in the engine's Python.
  Built in One: the verdict store and the screen (`MailCalendarCheck.swift`), the browser step of signing in (a local
  port instead of pasting a broken `localhost:1` address), and the Mac Calendar check (Hermes has no Mac Calendar
  tool; the engine can't reach EventKit inside the folder lock, so One's `--cal` bridge stays).
- One verdict per source, on only after a real check; a label alone never counts. Mac Calendar = the Mac's
  permission and at least one calendar One can read, and off after Disconnect (One gives the permission back with
  `tccutil reset Calendar` and refuses `--cal` until Connect). Mac Mail is looked at only while Mail is open.
- Calendar › Google and Gmail always start Google's own sign-in; with no key, the assistant makes one with Hermes's
  skill. One sign-in covers both when the person allows both. Mac Calendar and Mac Mail are their own chips.
- A source that worked and stops is said once in the chat and on the orb, with one fix; a Disconnect never is.
- A browser Gmail built together (the hidden browser's Google cookies) shows Connected only while its Google
  session cookie is live, and says plainly when it has expired.

**Rejected.** Revoking Google on Disconnect only in One's files: Hermes's own `--revoke` is the sign-out, and a token
left valid at Google isn't disconnected. Re-checking Google on every screen frame: Hermes's check takes about a
second per account, so it runs when Connections opens (at most once a minute) and every 15 minutes.

**Evidence.** Scenario `honest-connect` of the corrections check (HonestConnectCheck.swift): red on the check-only
commit (0.9.160 behaviour), green with the change. Hermes's two checks were run by hand on Omar's Mac against his 8
real Google accounts (label list read, one calendar listed, about 1 s each); a real sign-in, a real revoke and a real
`tccutil reset` were not run.

## Connections › Email: Gmail signs in with Google; Apple Mail only when picked (0.9.161, Nov 30 2026)

**Problem.** Ek, on their own Mac: "When you click to connect your Gmail via Connections, it actually follows steps to
connect your Mac Mail app, not Gmail." Since 0.9.2, Sign in with Google was in developer builds only, so every Email
choice fell through to the Mac's Internet Accounts and the Mail app, and any account already in Mail counted for any
choice (an iCloud account "connected" Gmail). Yet the Gmail connection the assistant really uses is the Google sign-in
the google-workspace skill reads (`hermes/google_tokens/<email>.json`, one per account).

**Picked.**
- Each choice has its own way in (`ConnectRoute`, ConnectFlow.swift). Gmail (and Google on Calendar) = One's own Google
  sign-in (`tools/google_signin.py`, now in every One). With no Google sign-in key on the Mac, the assistant helps make
  one with the google-workspace skill's setup; never the Mail app.
- Apple Mail is its own chip. Outlook, iCloud and Yahoo still go through the Mail app (One has no other way in for
  them), the screen says so, and only an account of that kind in Mail counts.
- The Connect button names the choice ("Connect Gmail"), every step says which one it's connecting, and it ends by
  reading one message (Gmail: the newest message's subject; Mail: one message in that account's inbox).

**Rejected.** Shipping a Google sign-in key inside releases: Omar's choice to make (unverified Google apps are capped at
100 people and show Google's "not verified" screen). Keeping Gmail on the Mail app with clearer words: the assistant's
Gmail tools don't read Mail.

**Evidence.** Scenario `gmail-connect` of the corrections check (ConnectFlowCheck.swift): red on 0.9.154, green with
the fix.

## Every bot and every room's AI has a soul (0.9.157, Dec 1 2026)

Omar: "every agent and every room will need to have a soul." A soul (`SOUL.md`) says what a bot or room AI owns, the
goal it answers to (with a date), where it comes from, and what it does alone, asks first and never does.

**Picked: One reads it; the gate is said after it.** A bot's sits next to its `bot.md`; a room AI's at
`<room>/agents/<ai>/SOUL.md`, where Omar's rooms and the kit keep it (0.9.158; 0.9.157 read `<room>/SOUL.md`, which
still counts). It goes into a bot's rules
once per conversation (NoteCache), into its routines' runs (engine plugin `one-souls`: routines run in the gateway under
`local-…` ids, so the plugin finds the job by the engine's admission or its stored prompt), and into a room AI's prompt
once per conversation, then one line. Cut at 4,000 characters. `Souls.gate` follows every soul: policy.yaml and asking
before sending, spending, posting or deleting win.

**Picked: the flows end in a tag line and One writes the file** (`[bot-soul: …]`, `[room-soul: …]`), so the shape is
the same every time and a check can prove it. A rebuild keeps the old one as `SOUL.before-<date>.md`.

**Picked: one "needs a soul" item a day at most, each bot or room AI once ever, never Nyx** (unless `soulNyx`), only on
this Mac's screen. More than that reads as nagging.

**Rejected: shipping the course kit's soul-builder.** Its license forbids it (see "Never bundle the Next Badge Kit");
One ships its own recipe in its own words, and never overwrites a room's own copy.

**Guard.** `SoulsCheck` (in `--test-helpers`) and `tools/souls-check.py` (preflight). Red on the checks-only commit
(run 46800719217), green with the change.

## Backup: shared rooms and the brain's own files to GitHub too, and a verify command (0.9.156, Nov 30 2026)

**Asked (Omar, Nov 30 2026).** "Complete synchronization between iCloud (or whatever we have locally) and GitHub. If
we ever get iCloud deleted or something happens to my local computer, we always can go and load my brain anywhere in
the world." Shared rooms to his own private copy (never shared with anyone), every file, placeholders downloaded
first and never sent empty, `confidential/` encrypted, a verify command, a daily check, the brain's own files too.

**Picked.**
- A shared room's working copy lives in One's folder (`<support>/backup/shared/<copy>`), never in iCloud; files go
  one way, iCloud to the working copy. It starts each send from GitHub's latest, so iCloud always wins and nothing
  from GitHub ever reaches the room. This replaces the old mirror routine (`cofounder_room_sync.py`), which is paused
  once this ships, so there is one writer.
- Its copy: the one it has, else a private copy whose `one-room.json` has the same title (Co-Founder's
  `cofounder-room`), else a new `<title>-room`. Refused when public or shared with anyone (collaborators or invites).
- A file gone from the room leaves the latest copy (history keeps it), but never when most of the room is gone at
  once: that is iCloud lost, the very thing the backup is for. The owner's own `confidential/` kept only on GitHub stays.
- iCloud stand-ins (`.<name>.icloud`) and files whose contents are still in iCloud (`SF_DATALESS`) are asked for and
  left as they are on GitHub; tried again each minute until they arrive.
- The brain's own files back up only when the brain already has a GitHub copy (adopted, never made). Room folders not
  linked in stay out; linked rooms point at their own latest backup, so `git clone --recursive` brings all back.
- `verify` fetches and compares file lists and contents; files kept on the Mac on purpose and the owner-only folder
  are counted apart. The daily check says each room over a day behind once a day, in One and on the phone.

## The main assistant knows what every bot did (0.9.155, Nov 30 2026)

**Problem.** Omar changed his X profile to VCFG through the VCFG bot's own chat, and the main chat didn't know. Omar:
"You are my chief of staff, so you should know what every single bot is doing at any time." Her bot note only said
each bot's state and where its room lines were; nothing told her what a bot had changed.

**Picked.**
- One log of actions (`<support>/activity/log.jsonl`: time, who, what, where, link), fed two ways: the bot's or
  helper's own `[did: what | where | link]` lines (hidden, taken out of its reply), and what the engine plugin saw it
  do (`one-browser-guard/activity.py`: routines added, changed, paused or removed; posts, messages, pushes, releases,
  installs; files changed or deleted in a room). What a browser click did can't be read from a tool call, so the
  helper's own line is the main way in; the plugin is the backstop for the clear-cut tools.
- Every line she hasn't seen goes in her next turn's note, "Bots since you last looked", at most 10 with "and N more".
  A good morning or status report gets one line per bot from the log and its room's tagged lines.
- A private room's bot (Personal, Nyx) is a headline everywhere outside its room, the log included; the detail is
  written only to its own room's memory, tagged with the bot.
- Cheap: the same thing again in a day is dropped (seen again: counted on its line), and a said line about something
  the plugin already saw takes that line over instead of adding one. A bot's own room notes add nothing.

**Rejected.** Telling her every bot's whole chat each turn (costly, and private rooms would leak). Only the plugin
(misses the browser, which is how the X profile was changed). Only the bot's own line (misses a bot that forgets).

**Evidence.** BotActivityCheck (part of `--test-helpers`) and tools/activity-check.py, red on the stubs first
(PR #183), green with the fix.

## Setup takes one answer per step (0.9.154, Nov 29 2026)

**Problem.** A friend setting One up tapped an option that didn't answer at once, kept tapping, and on the next
screen every tap had gone to the assistant as a message: it replied several times in a row. Each tap started its own
answer, the step functions took every one, and the chat sent the same words again as Next up.

**Picked.**
- One entry point for every setup tap and Enter (`Model.setupAnswer`, SetupTaps.swift). The first one locks the
  screen before any wait (dimmed, "Working…"); the lock opens when the step is over, moved on or not. A failure leaves
  the same screen unlocked with a plain line (setting up the memory failing used to move on anyway).
- A tap whose event is older than the screen, or lands in its first half second, was meant for the screen before.
- Underneath the lock, each step function takes one answer at a time and only for its own step (`answering`), and
  `send` drops the same words again while the first are still on their way (3 s, waiting Next up, or the turn being
  answered); a choice row is off while one of its choices waits Next up.

**Rejected.** A timer that ignores taps for a fixed time after each tap: too short and the slow step still takes
them, too long and a quick person is ignored. Disabling only the tapped button: the next screen still took the taps.

**Evidence.** Scenario `setup-taps` of the corrections check (SetupTapsCheck.swift): red on 0.9.153 (five Enters
showed five answers, a chat choice tapped five times sent twice, a failure gave no line), green with the fix.

## Backup: each room to its own private GitHub copy, quiet on success (0.9.153, Nov 29 2026)

**Asked (Omar, Nov 29 2026).** Backup places in One, two for now so nothing broken ships: the nightly locked copy in
iCloud (kept as it was) and GitHub. A Backup card in Connections (there is no settings screen). Each room its own
private copy, rooms made later too; a public one refused; `confidential/` encrypted with its key for the password
manager; backed up on every save, a nightly catch-up and retries; only a failure is ever said, in One and on the phone;
secrets never sent; rooms already backed up adopted as they are. Then (same day): GitHub is for a room's notes, never
for general folders such as Made by Iris, and big or media files stay on the Mac until he decides.

**Picked.**
- Only `My Brain/<name>-room` folders. A shared room stays in iCloud: its notes belong to every member, and Omar's
  Co-Founder room already has its own mirror routine (`cofounder_room_sync.py`) that a second writer would fight
  (it would read One's copies as edits made on GitHub).
- A room with an `origin` on GitHub is adopted untouched (copy, history, `.gitattributes`); with nothing waiting it
  makes no trip to GitHub at all. A new room: `git init`, `confidential/**` encrypted, key exported to
  `~/Documents/brain-keys/` (owner only), a private copy named after its folder; a same-named copy that is public or
  already holds notes is refused, never mixed.
- Secrets by name and by content and big files (`tooBig`: every video and sound file, pictures and documents over
  5 MB, any binary over 5 MB, anything over 25 MB) are unstaged and listed in the room's own `info/exclude`, never in
  its `.gitignore`; the card says how many stay on the Mac.
- Debounce by the room's `git status` plus each changed file's size and time: 30 s quiet, 10 min at most. Offline or
  asleep: retries at 1, 5, 15, 30, 60 min and on wake; one notice for every room held up after an hour. What only
  they can fix (public, not signed in, newer changes from another computer, encryption) is said at once, once.
- Sign-in: GitHub's own device flow through gh (a one-time code typed on github.com), and git uses only gh's helper
  with the backup's own account, never the Mac's other saved GitHub accounts.

**Rejected.** A `.git` inside a shared iCloud room (it would sync to every member); copying the Co-Founder room into a
second repo (a duplicate next to its routine's); a message on success.

**Guard.** `One --test-github-backup` (preflight part 2, stand-in GitHub of local folders, real git-crypt). Red on the
stub (run 46302470162), green with the feature (run 46305235496).

## Routines: one fixer per shared cause; none when the next run already worked (0.9.152, Nov 29 2026)

**Problem.** On Nov 28 Claude's sign-in went missing for the engine ("[blocked_config] provider credential missing: No
Anthropic credentials found"). "Email triage (4 PM + 8 PM)" failed at 5:44 PM, "Forge X replies (evening)" and "Forge
release" at 6:57 PM, and each got its own fixer helper (`care-log.jsonl`: three `fixer` events), all chasing the same
cause. The same night "Co-Founder room sync" (every 6 minutes) failed on "Could not resolve host: github.com" and got a
fixer, though its next run minutes later worked.

**Picked.**
- A shared cause is read from the run's own words (`sharedCause`): the AI's sign-in or the network. The first routine
  failing on it starts ONE fixer about the cause ("Fix the AI sign-in", "Fix the network"); another failing on it within
  2 hours joins it (`State.causeFixers`): no new helper, the fixer is told about it (`tell`, the [tell-helper: …] path).
  Several in the same minute get one fixer whose brief names them all. A routine of the group working again ends it.
- A failed routine whose next run is under 15 minutes away waits for it (`State.waiting`): the run works, no fixer
  (`fixer_skipped`, "next run worked"); it fails too, or doesn't come within 10 minutes of its time, the fixer starts.
  Not while a blocker holds the routine (it's paused, so no run is coming).
- The weekly line names these causes ("AI signed out", "Network down") instead of "Signed out" and "Other".

**Rejected.** Delaying every fixer a few minutes to gather failures (a daily routine's fixer would wait for nothing, and
the join already catches later ones); grouping every cause ("Other" or a rate limit on one site says nothing about
another routine's failure).

## Release checks: one red check never hides the rest (every workflow); the routine check installs its Anthropic SDK; smooth takes 3 tries (0.9.150, Nov 28 2026)

**Problem.** Since 0.9.148 the fresh-install check failed on every tag and release (v0.9.148, v0.9.149) at "Routines
through the real engine", with only "engine python not found", and GitHub skipped the eight real-engine checks after it.
The cause: `tools/routine-stall-check.sh` looked for an engine python that already imports `anthropic`. The Anthropic
SDK is an optional engine extra that the engine installs itself on the first Claude call (`pm.ensure_import`), so a
brand-new engine never has it; the check passed only on a Mac that had used Claude. Separately, the `smooth` check
failed about 1 push to main in 3, each time one budget by a hair on its single try (keystroke p95 40.2-48.5 ms of 40,
a bot's chat opening 127-137 ms of 120, hitches 8.2-9.7% of 8%), a different budget each time: runner noise.

**Picked.**
- The routine check boots onto the engine's committed dependency set the way the engine's own processes do
  (`pm.environments.activate_dependencies`, as `hermes_bootstrap` and `cron/worker_bootstrap.py` do): on the newer
  engine layout a python started directly has only the base venv (no ruamel.yaml). The Anthropic SDK the engine pins
  (its pyproject's `anthropic` extra) goes in a throwaway folder, added with the engine's own uv when it is missing
  and searched after the engine's own packages (the engine is never changed); then it runs with lazy installs off as
  before. Tried first on the runner and dropped: the engine's own lazy install (refused from a python started
  directly), `hermes pm install --extra anthropic` (stops on a test install without ffmpeg, node and ripgrep), and a
  `uv pip install` into the venv (lands in the base venv the engine doesn't boot from).
  It prints the import error if it still finds no python.
- In fresh-install, every check after the install runs `if: !cancelled() && steps.install.outcome == 'success'`, so
  each check reports on its own and the job still fails if any did. Nothing runs without an engine.
- The same hole sat in every other workflow: in `rules.yml` a red identity check skipped all nine rules after it, and
  in `preflight.yml` a red formatting check skipped preflight part 1. Every step after a job's first check now says
  `if: !cancelled()` (plus `steps.<id>.outcome` when it needs an earlier step), and the new
  `one-lint: red-step-hides-rest` refuses a workflow step after a check that relies on the default `success()`, so
  the next workflow change can't bring it back.
- `smooth`: a measurement over budget is taken again, up to 3 tries, and fails only when every try is over. Budgets are
  unchanged. A shared runner only adds time; a real slowdown is over on every try.

**Rejected.** Raising the 120 ms / 40 ms budgets (the passing runs sit far under them: a bot's chat opens in 40-96 ms,
keystroke p95 12-36 ms, so they're not wrong); preinstalling every engine extra in `--install-test` (a real person gets
the SDK on first use, and the check should not hide a different install path); `continue-on-error` (it would turn a
failed check green).

## The phone chat saves helper lines as written; a promise with no line gets one silent correction (0.9.149, Nov 28 2026)

**Problem.** On Nov 28 the Telegram chat got five or more "Nothing started… Say go" notes in one morning, twice right
after Omar complained: replies said "I'm sending a helper to set up Cal.com:" or ended in a hand-written "↳ Passed on
to Cal.com booking setup", with no line. The cause was One's own phone plugin: it cut the helper lines out in
`transform_llm_output`, whose result is what the engine stores and replays, so a long chat showed only "↳" receipts
and never a real line, and the model copied the receipt.

**Picked.** What's saved is the reply as written, with its real lines, and never a receipt (a "↳" line the assistant
typed itself comes off first). The cut and One's receipts happen only on the way out, inside the gateway's last step
before sending (`gateway.run._sanitize_gateway_final_response`, wrapped once by the plugin; every delivery path,
crash-left replies included, imports it by name). A reply that says a helper is being sent or told with no line gets
one silent correction turn (the same main model, this chat's recent messages) that must answer with only the missing
line(s); they're added to the reply, handed to One, and the person sees only the fixed reply. Only if that fails too
do they get a one-line note. **Rejected:** more prompt text (it was already there and was copied around), saving the
cut text with a different receipt shape (still a finished-job shape to copy), and patching the engine's gateway files
(lost on every engine bump). **Evidence:** `tools/phone-tags-check.py` replays the Nov 28 replies
(`tests/fixtures/phone-tags/nov28-missing.json`) with a stand-in assistant: 42 checks failed before, all pass after;
`tools/phone-choices-engine-check.sh` runs the same through the pinned engine's own turn end and send step. Not tested:
a live correction turn against a real model.
## A routine's quiet reply is cut off at 4 minutes and the same turn goes again (0.9.148, Nov 28 2026)

**Problem.** Nov 25 2026 "Forge release" and "Forge X replies (afternoon)" failed after 4343 s (72 min), Nov 27
"Then It Clicked: long video" after 661 s, all with "Operation interrupted: waiting for model response", and every
step they had done went with the run. The logs (agent.log, pmset): the Mac was in lid-shut sleep with dark wakes.
The model reply sent nothing while it slept; at each dark wake the engine's stall timer fired late (940-1023 s past
its 240 s), its retries ran into a network that was not back yet, and then the session lease, whose 300 s deadline
had passed during the sleep, hard-stopped the turn ("Session turn lease refresh stayed locked through its lifetime"
then "interrupted_during_api_call(session_turn_lease_lost)"). The engine also allows 900 s of silence for a model
on this Mac. Cron runs a failed turn again only when it never reached the model (`cron/unreachable_retry.py`), and
then from scratch.

**Picked.** An engine overlay hooked into `cron/scheduler.py` (`tools/overlay/cron/one_routine_stall.py`,
`Installer.applyRoutineStall`), routines and their own helpers only. A streamed reply quiet for
`ONE_ROUTINE_STALL_SECONDS` (240 s) is cut off. A turn that still ends on the model with no person behind it (a
lapsed lease, the turn watchdog, retries run out on an unreachable AI) waits until the AI's address takes a
connection (every 15 s, up to 30 min, its run claim kept fresh) and runs the same turn again, its messages so far as
history, so a finished upload or post is not done twice; at most 3 times a run.

**Rejected.** Changing the lease (it guards the transcript against a second process; a new turn takes a fresh
one). Capping non-streamed calls (they send nothing until done, so silence there is not a stall). Re-running the
whole routine (redoes finished steps). A Stop, a gateway restart, a rate limit, a billing or sign-in wall: never
retried.

**Checked.** `tools/routine-stall-check.py`, the real engine with a stand-in Anthropic model: a stalled stream is
cut off in 3 s (the test limit) and, the Mac "sleeping" through one (the lease's own path), the routine waits for
the stand-in to listen again and finishes with its upload done once. Before the overlay: still waiting at 60 s, and
"Operation interrupted: waiting for model response".

## No third-party course material in One; the co-founder room is a normal room (0.9.147, Nov 27 2026)

**Problem.** `build.sh` bundled the whole private brain starter with `git archive HEAD`, and the starter carries a
third-party course kit in `templates/cofounder-room/` (framework cards, its own skills, `kit.yaml`, its licence) that
may not be passed on. It shipped inside every public One from 0.4 (Oct 23 2026) to 0.9.146, and a new co-founder
room was copied from it.

**Picked.** One bundles the starter's own files only. `tools/brain-starter-bundle.py` archives the starter without
`templates/cofounder-room`, takes out the few lines of its docs that pointed at the kit, swaps its private licence
note for One's MIT terms (the starter's own files are by One's author), and fails the build if any kit file or word
is left. Every room kind, the co-founder room too, is built from `templates/room` (with its own `brain/company.md`
hub). A room that already exists is never touched: no delete, move or rewrite on install or update. The rooms, the
personal room by default, a new room only when the rules differ, AGENTS.md/BRAIN.md/HELP.md, owner.yaml,
starter.yaml and the brain's own skills are unchanged. Every release before 0.9.147 was deleted from GitHub (the tags
stay: the repo itself never held the kit). **Rejected:** keeping the kit for licensed members only (One is public
and has no way to tell), and rewriting the starter repo (the owner keeps his own licensed copy there). **Evidence:**
`make check` (`brainstarter`: a poisoned stand-in comes out clean, and each kind of leftover is caught),
`BrainKitCheck` in `One --test-guards`, the fresh-install workflow's check on the released app, and unzip-and-grep of
the released One.dmg and One.zip.

## A bot's room is its only source of truth (0.9.147, Nov 25 2026)

**Problem.** Omar, Nov 25 2026: "Ideally we want to have the brain and the rooms be the source of truth and never have
a discrepancy between bots and rooms." Bots kept their own log in `bots/<slug>/memory.md`, so what a bot knew and what
its room said drifted apart.

**Picked.** A bot's start context (`BotRoom.context`) = its memory.md **Rules** and **Working state** (never the
Archive) plus the room's lines tagged `[<bot name>]` from the last 14 days of `memory/*.md` and `vault/` (never
`confidential/`, newest 60). New facts are appended to `<room>/memory/<today>.md`, tagged; `BotRoom.record` does the
same for a kept helper's first line. Renames keep old tags via `BotInfo.was`. **Rejected:** keeping memory.md as the
log and syncing it into the room (two copies drift again). **Evidence:** `BotRoomCheck` and `BotsManageCheck` in
`One --test-helpers` (PR 172, RED run 45656844793 then green).

## A turn a restart cuts is picked back up at the root, on every surface (0.9.146, Nov 22 2026)

**Problem.** Nov 10-22, One's nightly review saw "your answer was lost to a restart" 12 times, after PR 150 (0.9.134)
too. Evidence (state.db, gateway.log, one-gateway-guard.log): 40 engine stops, ~20 of them One update installs; each
ran the engine's drain with `agent.restart_drain_timeout: 0`, settled every person's turn in flight `interrupted`
(333 admissions) and wrote "this turn was interrupted and will not be run again. Send your message again" into the
conversation and onto the stream (`owner_stop_notice`). The engine never runs that turn again. PR 150 only hid those
words on One's screen and carried a helper's own words into its pick-up: the conversation still said them (so the
review kept counting), the phone chat was never covered (Nov 11 "Yes go ahead" was lost), and the main chat's retry and
every Next up message (taps included) lived in memory only, so a One restart dropped them.

**Picked.** Durable before the turn starts, replayed once after any restart: One writes the main chat's turn and
everything waiting to `<support>/turns/pending.json` (fsync'd) before it goes to the engine and sends what's left again
once at launch (`TurnJournal.swift`; the engine's own record decides "answered after all"; 2 pick-ups max; stale after
2 h). The engine plugin `one-restart-replay` replaces the engine's words at their one source with One's line, keeps a
phone-chat turn the restart cut on disk and sends it again once when Telegram is back. **Rejected:** a non-zero
`restart_drain_timeout` (updates and quits would hang on long helper turns, and a kill still cuts them); patching the
engine's admission state machine to re-queue interrupted turns (deep, version-bound, and One already re-sends its own
turns, so ACP turns would run twice); hiding the words again in more places (PR 150's approach). **Evidence:**
`tools/restart-replay-check.sh`, `tools/restart-replay-plugin-check.py`, `tools/restart-replay-engine-check.sh`,
`TurnJournalCheck` in `One --test-helpers`.

## Recipes stay small by themselves; lessons live next to them (0.9.145, Nov 22 2026)

**Problem.** Recipes (SKILL.md) only grow. The nightly review could add a lesson only to a recipe under 12 KB and
listed the rest as "too big", so the most used ones never learned: one-assistant-dev reached 98 KB and 26 of the
brain's recipes were over the limit. A lesson that came back was written as a new line each time.

**Picked.** A size limit in code (12 KB, `RecipeTidy.limit`). Before every nightly review, on suggestion nights too,
any recipe over it is split: `SKILL.md.bak-<date>` first, long sections word for word into new `references/<topic>.md`
files (never written over), the frontmatter, overview, key-rule sections that fit and a one-line index left in
SKILL.md. Every non-empty line of the old SKILL.md must be in the new files, checked in memory and again from disk;
otherwise it is put back exactly as it was. Lessons live in `LESSONS.md` next to the recipe, linked from it, one line
per lesson id: `One --improve lesson add` merges a repeat (dates widen, count goes up), and it is the review's only way
to add one. Old `## Lessons` sections move there. One line in the morning brief, no question. **Rejected:** asking
the person before each split (he asked for it to happen by itself), summarising sections (loses words), and capping
lessons inside SKILL.md (they'd still compete with the recipe for space). **Evidence:** `RecipeTidyCheck` in
`One --test-nightly` (preflight), red on the stub commit, green after.

## Bots: a helper you keep, as moons on the left (0.9.123, Nov 17 2026)

**Problem.** Omar's friends use Grok Bot, Meta's Muse and OpenAI's dots; his friend Danny keeps a Growth bot and an
Intake bot. One's helpers end when their job is done, so nothing could be gone back to for one focused job.

**Picked.** Claude Design "One bots design", Direction B · Moons (Omar, Nov 17), with A's facts line: a bot is a
`Helper` kept for good (`BotInfo`), shown as a small orb in its colour on the left, grouped by room (private rooms
locked), a lit thread to the assistant while it works, its chat with what it uses, when it checks in, how much it
remembers and What it did; made by saying it (three questions, then a `[bot: …]` line) or Keep as a bot. Routines
stay their own dial: a routine made in a bot's conversation belongs to it, wears its colour, and the dial filters by
bot. The column shows only after the first bot (before that, one faint New bot circle). **Rejected:** Direction A, a
panel twin of Ready for you ("what every other app has"), a separate bots page, and moving routines into bots (Omar
was firm that routines keep their dial). The contractor box was dropped by Omar. **Evidence:** `BotsCheck` in
`One --test-helpers` (preflight) and the `bots-*` renders.

## Updates, installs and restarts wait until no routine is at work (0.9.122, Nov 17 2026)

**Problem.** At 7:17 AM a helper installed 0.9.120 by hand (kill One, swap the app, open it) and cut the YouTube
long-video routine 17 minutes into its run. Its "is a routine running?" test read `state == "running"` in jobs.json,
which the engine never writes; the new One's first engine start then found the old gateway orphaned and stopped it as
stale. One's own updater already waited for routines, but only for 2 hours, and nothing stopped a hand install.

**Picked.** One way in: `One --update [--from <One.app>] [--restart]` leaves a request the open One carries out with
every wait (`UpdateRequest`); routines are waited for with no time limit (the engine's own record ends a "running" read
after 3 hours); helpers still pause only between steps. The engine plugin refuses hand-made kill/swap/relaunch of One
while One is open or a routine is at work, and `GatewayGuard` leaves a stale gateway that is still running a routine and
retires it once the routine is done. **Rejected:** a fixed longer cap (still cuts a long run) and asking helpers in the
prompt only (the Nov 17 helper had the rule and still read the wrong field). **Evidence:** `UpdaterCheck.busyChecks`
(`One --test-updates`) and `tools/restart-guard-check.py` in preflight, with the real Nov 17 job and command as fixtures.
## A phone reply that says a job is starting must carry its helper line (0.9.121, Nov 17 2026)

**Problem.** On Nov 16-17 several Telegram replies said "It's starting now…:" or "I'm sending a helper…:" and ended at
the colon; nothing started. The model never wrote the line (the plugin logged no hand-over, and those turns' output
tokens leave no room for one). The engine saves and replays the cut reply, so every earlier success in the chat read
as a promise ending at a colon, and the model copied that.

**Picked.** The phone-tags plugin leaves a receipt ("↳ Helper sent: <title>") where lines were cut, flags a reply that
says a job is starting with no line (loud log, a one-shot note to the next turn in that chat, and a visible "Nothing
started" when the reply plainly hangs), and the phone rule says only the line starts a job. **Rejected:** saving the raw
reply while sending the cut one (the engine stores exactly what the person sees, by design) and starting helpers from
promise words (guessing a job from prose). **Evidence:** the exact Nov 16-17 replies as fixtures in
`tools/phone-tags-check.py`, and the real engine's turn end in `tools/phone-choices-engine-check.py` (PR #135).

## Choices in a phone reply become tap buttons (0.9.120, Nov 17 2026)

**Problem.** Replies that end with `[choices: A | B]` showed as buttons in One's own chat but reached Telegram as that
raw line, because a phone reply goes from the engine's gateway straight to the phone.

**Picked.** The same engine plugin (`tools/overlay/plugins/one-phone-tags`) cuts a last-line choices list exactly like
`Choices.split` and sends it as Telegram buttons under the reply, with its own `oc:` taps; a tap goes through the
gateway's allowlist and in as the person's own message. Older sets stop working once a newer set arrives or the person
types. **Rejected:** patching the engine's Telegram adapter or reusing its shared `cp:` picker state (collides with
`/reasoning`). **Evidence:** `tools/phone-choices-check.py` in preflight, Swift parity in `--test-helpers`, and
`tools/phone-choices-engine-check.sh` against the pinned engine in the fresh-install workflow (PR #133). No live tap on a
phone yet.

## Helper lines from the phone chat are acted on by One (0.9.119, Nov 16 2026)

**Problem.** On Nov 15 the assistant answered in the Telegram chat with a `[helper: …]` line and later a
`[tell-helper: …]` line. Nothing started: those lines are read only by One's own chat, and a phone reply goes from the
engine's gateway straight to the phone.

**Picked.** An engine plugin (`tools/overlay/plugins/one-phone-tags`) hands phone replies that carry helper, tell, stop
or clear lines to One through `hermes/one-phone/inbox/`, and strips those lines from what the phone shows; One acts on
each reply once through `Model.actOn`, the same code its own chat uses, and sends the helper's result back to that chat.
**Rejected:** patching the engine's gateway files (lost on every engine bump) or teaching the assistant to avoid helper
lines on the phone (the phone is where Omar is when he asks for work). **Evidence:** `tools/phone-tags-check.py` in
preflight and the stand-in engine run in `One --test-helpers-stress phone` (PR #131); the pinned engine's own
`apply_llm_output_transform` loaded the plugin in a scratch home. Also ships PR #130 (a hidden browser can start muted).

## A hand-off's wait is time spent waiting on the person (0.9.118, Nov 12 2026)

**Problem.** The engine stops any tool call after 420 s unless the time is inside its human-wait window
(`tools/approval_human_wait.py`, the one approval prompts use). `browser_vault hand_off` waits up to 480 s, and longer
while the real window is up, outside that window. In the live DocuSign test the engine stopped the call at 420 s while
Omar was typing the texted code in the real window; the stop answered the ask "cancelled" and the sign-up page was lost.

**Picked.** The hand-off's waits (the code step and the window wait) run inside `human_wait_window()`, so the engine
leaves them out of the 420 s budget (it caps each window at approvals.timeout + 60 s). **Rejected:** raising the
engine's tool limit (it guards every tool, not just this one) or shortening the hand-off's wait (people take longer
than 7 minutes when they're away from the Mac). **Evidence:** `tests/handoff/human_wait.py` red before, green after,
in `make handoff`; checked against the installed engine's real module.

## A routine the engine switched off for good comes back by itself, out loud (0.9.117, Nov 12 2026)

**Problem.** Project Ledger PM (7:15 PM daily) didn't run Nov 9, 10 or 11, so the FanVue page got no daily post. On
Nov 8 One quit at 9:18 PM while that run was two hours in. The engine marked the run interrupted, gave up on it
(`CronExecutionUnknown`) and paused the job: `paused_reason` "Cron execution unverified; reconcile
cron/admissions/fc775d….json". That pause is lifted only when the run's admission journal proves the run ended. But
the give-up had already booked the run `failed`, and the engine's next recovery pass deletes a failed run's journal
without lifting the pause (`cron/scheduler_authority.py` `reconcile_pending`). So the job stayed `enabled: false` with
`next_run_at` stuck at Nov 9 7:15 PM, and nothing would ever turn it back on. Nobody was told: the run's report had
only an `## Error` section, and One spoke only reports with a `## Response`; the Routines panel drew it as a calm
"paused". The morning run noticed three days later.

**Picked: One turns it back on and says so (RoutineRevive.swift).** Every 15 s (with the routine reports), a job
paused with one of the engine's own uncertainty reasons ("Cron execution unverified", "Canonical cron unknown") and no
journal left for it in `cron/admissions` is resumed with `hermes cron resume` (the card's Turn back on). A slot it
missed while off stays due, so the engine makes it up once, right away (checked live on 0.9.116's engine: a held job
resumed with a past slot fired once at the next tick and moved on to its next time). One says in the chat, aloud:
"<routine> turned itself off on <day> after a run was cut off, and nothing told you. I turned it back on, and it's
making up its missed run now." If the engine refuses, it says it couldn't, and tries again at most once an hour
(`hermes/logs/one-routine-revive.log`). A run that left only an error is now said too ("<routine> didn't work.
Stopped partway because One restarted …").

**Rejected.** Patching the engine's `reconcile_pending` (One carries no engine patches for cron; a text patch breaks on
the next pinned Hermes). Resuming while a journal is still there (the engine can still settle that run itself and
lift its own pause; resuming early could run it twice). Touching a pause the person made, or one for another reason.

## Reverted: the main chat hands a long turn to a helper itself (0.9.126, Nov 17 2026)

**Problem.** Since 0.9.116 One cut off any turn that ran past ~20 s or 3 steps and replied with a canned "That needs more than a quick look, so I've sent a helper… I'm free to talk." Omar: every ask got that bot line, nothing was answered like a person, and the assistant was never actually free. **Picked.** Revert 0.9.116 (`MainFree`, its check and the "first reply, right away" rule) in full; the assistant again decides itself when a job needs a helper.

## The real window comes back for every step, on the helper's very page (0.9.115, Nov 12 2026)

**Problem.** 0.9.113 replaced the real Chrome window for sign-in and approve steps with One's own picture of the
hidden tab (StepWindow). Omar: the window must be the real browser, as before, with One's card beside it ("the live
view from previous versions stays forever"), and One decides what to show. On 0.9.114 the DocuSign helper called its
SMS code page "approve", so he got that picture instead of a code box, and it took no input. The older window
(0.9.58 to 0.9.112) had its own bug: it opened the page's address again, and DocuSign's code steps exist only as the
answer to a form, so a fresh load showed the sign-up form (reproduced live Nov 12: the window showed "Create Your Free
Account" at the code step's address).

**Picked.**
1. Every step can be shown in the real window (`HumanCheck.wanted` is every kind again); StepWindow is never shown.
2. A code is asked in the card's box first ("I need the code <site> sent you. Type it here and I'll take care of it."),
   with Show the window on the same card. After two codes that didn't work, the card says so and offers the window.
3. The window opens on the helper's very page (`StepPageCopy`): a page reached by sending a form (navigation
   `form_submit`, or Chrome has no copy to give) is kept as a still copy (fields as typed, the page's style sheets
   including rules scripts wrote, scripts left out) and shown at its real address through the window's DevTools
   socket (`Fetch.fulfillRequest`, once). What the person submits goes to the site itself. Pages the site sends in the
   window are kept as sent (`StepPageWatch`) so the helper's tab comes back on the person's last page with its scripts
   working. A page its address brings back opens by its address, as before.
4. The engine decides the kind from the page: a code box means a code step, whatever the helper asked.

**Rejected.** Replaying the page with its own scripts: DocuSign's React app drew the step twice. Reloading or
re-sending the form: a reload lands on the sign-up form, and re-sending would send another text.

**Proof.** Live DocuSign developer sign-up, throwaway accounts and browser, a test copy of One (`--qa-handoff`): email
code through the card (inbox) and through the window; Omar's texted code through the card's box (accepted, "Set your
password"), and his texted code typed in the real window (accepted, window closed, helper's tab on "Set your
password"). Guard in CI: `make handoff` part 3 (window on a POST-only step, never a GET of it) and the code loop's
part 2 (window offer) and part 8 (a code page called "approve" gets the code box).

## A code ask always ends, and never before a code was sent (0.9.114, Nov 11 2026)

**Problem.** On 0.9.113 a helper on DocuSign's SMS step pressed Send Code (the code box did appear, at the same address
as the phone-number step) and handed off; the text never reached Omar. In `code_step` (`one_human_step.py:794-812` at
v0.9.113) only `away` ended the wait: any other answer without a code fell to "Done with no code" and made a new ask,
and a wrong code made a new ask with no limit. "I'm not at the Mac" on the card did nothing once the phone had been
asked (`HumanStep.swift:123` + `:167` returned before writing an answer). A message to the helper waited behind the tool
call, and a Stop didn't end it (the tool thread kept polling with its cached tab id).
**Picked.** Two tries, then `code_failed`; every answer (and Stop, and a closed tab) ends the wait; a message to the
helper becomes the answer; the code ask refuses on a page with no code box. Proof: tests/handoff/e2e_code_loop.py,
phone_replies.py and `HumanStepWaysOutCheck` (red on v0.9.113, green after).
**Rejected.** Keeping the retry loop with a longer limit (Omar: never ask a third time on its own).

## Hand-offs keep the helper's own tab (0.9.113, Nov 11 2026)

**Problem.** From 0.9.58 (Oct 28 2026, `HumanCheck.wanted` widened from robot checks to every kind) to 0.9.112, a step
only the person can do made One close the hidden browser (`HumanCheck.closeHidden`, `HumanCheck.swift:84` at
v0.9.112) and open the same profile as a visible Chrome window on the same address (`HumanCheck.swift:86`); after Done
it quit that window and reopened the address again in a new hidden tab (`HumanCheck.swift:143`). A step that lives
only in the open tab can't survive that. Proved on DocuSign's free developer sign-up (throwaway headless Chrome, email
code only, Nov 11 2026): opening the "Check your email" step's own address in a new tab of the SAME running browser
shows a fresh "Create Your Free Account" form. Omar was shown DocuSign's log-in page twice. 0.9.112 (keeping
session cookies through the close) didn't help, because the cookies weren't what was lost. Robot checks and Claude
sign-ins had worked through it because those pages come back on a reload.

**Picked: by the step's kind, never reopen the tab.**
1. Code: no browser at all. Inbox first (Gmail tokens the engine already has), else One's card asks for the code in
   a box, or their phone chat when they're away (their reply is the code). The engine types it into the still-open
   tab and checks the page moved on. Works at the Mac, from the phone, and with no screen (cloud).
2. Sign-in, approve: the same live tab in One's window (StepWindow: the page's real address on top, a picture from
   the first moment, clicks and typing passed to the page), or the phone link (PhoneSession) when away.
3. Robot check, passkey, security key: the plain Chrome window, as before. A click through DevTools is refused by
   Cloudflare (proved Oct 28), and a hidden browser can't show the Mac's passkey sheet; these pages come back on a
   reopen.

**Rejected: run the hidden browsers as normal (headful) Chrome kept off screen and bring the same window forward.**
Spike on a GitHub macOS runner (branch `spike-headful-window`, Nov 11 2026): bringing the SAME window and tab on
screen and back works (typed text and page state kept). But a normal Chrome is a regular app: it sits in the Dock and
Cmd-Tab the whole time (`ApplicationType=Foreground`; `lsappinfo setinfo` can't change it), its window shows on
screen and takes the focus at start (`-30000,-30000` is clamped to `0,31`; the app is active), and off-screen
positions are clamped. That breaks the no-surprise-windows rule for every hidden browser, all day, to fix one step.

**Guard.** `make handoff` (fresh-install CI): pages that exist only as a POST answer (`tests/handoff/post_server.py`;
a GET bounces to log-in). It fails if the tab is ever reopened, the browser closed, or the code doesn't land in the
same tab. Red on 0.9.112 (run 43058647342), green on 0.9.113.
