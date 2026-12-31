# Omar's corrections, and what guards each one

Every time Omar corrects One (something broke, came back, or never worked), it gets a row here **before** the fix
ships, with the check that fails on the broken version and passes on the fixed one. A correction with no check is
listed as `none yet` so the gap stays visible: the Sunday "One bug-free week" routine reports how many are left.

`tools/corrections-index-check.py` (preflight) fails if a guard named here doesn't exist. A guard is a file in this
repo, a `--test-*` mode, a `Sources/CorrectionsCheck.swift` scenario (`corrections: <name>`), or `rule: <file>` for a
rule that lives in Omar's brain rather than in One's code.

Started Nov 18 2026 from the Iris self-review (Made by Iris, "Iris self-review.pdf"), which went through Oct 20 to
Nov 17 2026. His words are quoted as he wrote them, swear words trimmed.

| Date | His words | What broke | Guard |
|---|---|---|---|
| 2026-10-27 | "I do not want one to open browsers it should be hidden" | helpers opened visible Chrome windows | tools/browser-guard-check.py |
| 2026-10-27 | "We need to have a way to stop workers. This is ridiculous" | no way to stop a helper | tools/stop-plugin-check.py |
| 2026-10-28 | "We keep losing helpers" | helpers vanished after a restart | tools/helpers-check.sh |
| 2026-10-28 | "The human check release feature was a bust" | the step window had no address bar | tools/handoff-check.sh |
| 2026-11-05 | "We already introduced two bugs. Do we have tests in one?" | fixes shipped without a check of the real path | tools/corrections-check.sh |
| 2026-11-09 | (Telegram) choices showed as text, not buttons | phone choices | tools/phone-choices-check.py |
| 2026-11-10 | "I cannot stop this helper what is going on?" | a stopped helper woke up again | tools/stop-plugin-check.py |
| 2026-11-10 | "Yes, fix it" (to the nightly review's ask; the chat couldn't tell what it answered) | the review's ask never reached the chat | corrections: night-ask |
| 2026-11-11 | "Why did we break the sign-in flow? We had this conversation before." | the step window opened on a log-in page | tools/handoff-check.sh |
| 2026-11-11 | "the code didn't work. Type the newest code." loop | a code hand-off never ended | tools/handoff-check.sh |
| 2026-11-11 | "my limit is done but it's not true" | a false account-limit pause | tools/usage-meter-check.py |
| 2026-11-11 | "You were blocked for a few minutes. That's unacceptable" | the main chat busy for minutes | none yet |
| 2026-11-12 | "Who is using my chrome it keeps playing a video stop it" | a hidden browser played sound | --test-hidden-browser |
| 2026-11-16 | (Telegram) "The helper never started" | helper lines from the phone did nothing | tools/phone-tags-check.sh |
| 2026-11-16 | (Telegram, from the hospital) couldn't get his KeePass password on his phone | no way to prove it's him from the phone | none yet |
| 2026-11-17 | "I am confused. You never reply to me. Did you reply?" | main-chat turns cut off ("not processed") | corrections: main-chat-answers |
| 2026-11-17 | "you just name a helper… Another thing doesn't tell me absolutely anything" | helpers named from his first words | corrections: main-chat-answers |
| 2026-11-17 | "You don't have to say that you're free to talk" | a canned line instead of an answer | corrections: main-chat-answers |
| 2026-11-17 | "You sent it as a separate helper. It was the same … helper" | follow-ups became new helpers | corrections: main-chat-answers |
| 2026-11-17 | "Do not send a … helper… stop it" | his stop request became a helper | corrections: main-chat-answers |
| 2026-11-17 | "This seems like a bug that has happened to me before" (helper gone after a folder restart) | a helper waiting for a restart was cleared | tools/restart-wait-check.sh |
| 2026-11-17 | "speech-to-text… Sometimes it says 'Didn't catch that'" | push to talk lost what he said | --test-listener |
| 2026-11-17 | "if it's a lot of routines… it is going over our list or our cluster of skills" | the routines list ran over the skills | --test-routines-list |
| 2026-11-17 | "Again Ek is they/them. I have told you this several times." | a person's pronouns forgotten | rule: My Brain/assistant/how-to-work-with-me.md |
| 2026-11-17 | (routine) "X is signed out in the hidden browser" (also Nov 13) | X sign-in lost in the hidden browser | none yet |
| 2026-11-22 | (through his assistant) recipes grow without limit: he wants the long-term fix, not a one-off split | one-assistant-dev reached 98 KB, so the nightly review could never add a lesson to it, and a repeated lesson would be a new line each time | --test-nightly |
| 2026-11-29 | (a friend setting One up) a tap didn't answer at once, so they kept tapping, and every tap went to the assistant: it replied several times in a row | setup screens took every tap and Enter while a step worked, and the chat sent the same choice again as Next up | corrections: setup-taps |
| 2026-12-03 | "I saw the message that VP Andela sent. It was in the chat but you were not doing anything about it. I had to prompt you to go look at the message." | a handoff to the main assistant only reached her in the notes of his next message, so nothing happened until he asked | corrections: handoff-wakes |
| 2026-12-29 | "If they deliver something to you, what is the point of that if you have nothing, if you're not doing anything" | a private room's bot (Pegasus) handed the main assistant a job twice; she got only a one-line headline, told him something came and did nothing | corrections: handoff-wakes |
| 2026-12-16 | (Telegram) the "X label check" result opened with "Now the browser. Find the tabs, and open a new tab of my own for the settings pages." and "Quoting issue; redo." | a helper's reply joined every message of its turn, its working notes before each step too, instead of only its final answer | corrections: final-answer-only |
| 2026-12-15 | "Bots should be able to start helpers themselves, so I can see the work." | a bot had to hand every job to Iris, so it waited on her turn and its orb looked like hers: he couldn't see which bot asked for what | corrections: bot-helpers |
| 2026-12-03 | "We need all 10" (the One vs Hermes audit: "don't merge" was only words) | One said "allow" to every Hermes approval itself and skipped every clarify question (the approvals half was reversed Dec 8 as a regression, row below; clarify questions stay tap buttons) | corrections: ask-first |
| 2026-12-03 | "We need all 10" (the One vs Hermes audit: helpers sleep blind) | a helper Hermes woke when its background process exited was never shown; helpers slept in loops instead | corrections: process-exit-wake |
| 2026-12-03 | "We need all 10" (the audit: "watch it and tell me" never built, Nov 5 pick 3) | "tell me when CI is green" became sleep loops, routines and "are you done?" | corrections: watch-and-tell |
| 2026-12-29 | (through his assistant) "Room spending fix" asked for his yes to merge PR 310 at 5:20 AM and nothing reached his phone; he's often away from the Mac | a helper's ask and result only reached the chat it was started from, so a Mac helper's ask waited on a Mac nobody was at | corrections: mac-ask-reaches-phone |
| 2026-12-29 | (Telegram) "Bot replies to phone" said "CI is running on the rebased PR; I'll report once it finishes" and never reported | a helper could end its turn promising a later report with nothing set to wake it | corrections: promised-report |
| 2026-12-31 | "I am confused why you just prompt me to come to the orb or to this helper when you are not done"; "Can you set up a goal so you don't have to come back to me? This is getting annoying" | "Fix One bug #321" waited on a background CI watch it started and was flagged done three times (its turn end, an earlier build's exit, its answer to him), then told him to paste a /goal line himself | corrections: waits-quietly |
| 2026-11-30 | (Ek, on their own Mac) "When you click to connect your Gmail via Connections, it actually follows steps to connect your Mac Mail app, not Gmail." | every Email choice went to the Mac's Mail app, and any account in Mail counted for any choice | corrections: gmail-connect |
| 2026-12-02 | (Ek, on their own Mac) "I've just disconnected everything but there's still a green checkmark that says 'connected'"; "when I click Google… it just goes through my Mac calendar"; "There needs to be some way to validate that these connections are actually set up." | Connected came from saved labels and the Mac's calendar permission, Disconnect only cleared the labels, and Calendar › Google with no Google key went to the Mac's Calendar | corrections: honest-connect |
| 2026-12-08 | "When I say yes to you or a helper, the … thing needs to happen" (his yes from the phone, passed on by Iris; second time) | the merge of #234 and a force-push on #233 he had OK'd waited for a tap on the Mac's yes card, nobody was there, and both timed out | corrections: relayed-yes |
| 2026-12-08 | "This is a regression. We need to go back to the simple way that it was before. Hermes initializes and we run it as, 'Hey, you approve everything.' The layer that sits on top is One." | from Dec 5 (#211, commit 884d65c) One started Hermes without approve-everything and put its raw approval prompts on the yes card ("Can I run this? It was flagged as: git reset --hard …"); routines' flagged commands were denied | corrections: ask-first |
| 2026-12-09 | "I did approve it" (One flagged "No yes from Omar found" on the Audit Repos folder helper's 1:24 AM deletions) | his OK in its chat opened with a correction ("No you can delete 5 … so delete that") and every message opening with "No" was read as a refusal | --test-helpers |
| 2026-12-13 | "Let's do that perfect" (his yes, through his assistant, to look-only helpers on a cheaper, faster AI, after reading about Hermes's Advanced Delegation) | every helper, even one sent only to read and report, ran on his top brain and used his plan like a build | corrections: look-only-brain |
| 2026-12-15 | "Only … post what I tell you to post" ("Post all" to the VCFG X replies morning message, 3 drafts) | the posting helper's job, written by the assistant, also named the 4 Dec 14 evening drafts he never approved ("On Dec 14, the same words meant the VCFG X replies"); 2 went live and were deleted | --test-helpers |
| 2026-12-29 | (through Iris) Iris had to change One's main setting to Fable 5.2 to run one legal-research helper on it; he was rightly angry | no way to give one helper or bot its own brain; a helper picked back up stayed on the brain it started on (Dec 28) | tools/helper-brain-check.sh |
| 2026-12-30 | "This is a bug" (through Iris: the reply helper drafted for the wrong post, and his "Post 1" from the phone, passed on with the right link, was cut) | "Reply to Alex Starr" showed drafts linked to Reid McCrabb's reply under the post, not Alex's post its job named; then One cut Alex's link, which Omar had sent himself, out of every passed-on yes | corrections: reply-target |
