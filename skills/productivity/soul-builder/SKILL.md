---
name: soul-builder
description: Use when building a bot's or a room AI's soul (SOUL.md).
---

# Build a soul

A soul says who a bot or a room's AI is: what it owns, the result it answers to, and how it decides when its job's
instructions run out. One reads it on every turn of that bot or room AI, and on a bot's routines. It never gives
anyone more permission: the room's `policy.yaml` and asking before sending, spending, posting or deleting always win.

## Where it lives

- A bot: `<room>/bots/<bot>/SOUL.md`, next to its `bot.md` and `memory.md`.
- A room's AI: `<room>/agents/<ai name>/SOUL.md` (for example `work-room/agents/atlas/SOUL.md`).

## Ask five questions

One per message. Each message: the question, one short example, and a `[choices: ...]` line whose last answer is
Skip. Take rough answers and tidy them yourself. A skip moves on at once.

1. **Name.** What is it called? Example: "Scout". `[choices: Suggest a name | Skip]`
2. **Area.** What does it own, what's inside and what's outside? Example: "Everything from a new lead to a booked
   call. Inside: replies, follow-ups, booking. Outside: pricing, current clients." `[choices: Skip]`
3. **Goal.** One result with a number, a date, and an early sign it's on track. Example: "5 booked calls a month
   by March 31, 2027. Early sign: 15 good replies a month." `[choices: Suggest one | Skip]`
   If it has no number or no date, say which is missing and offer one rewrite.
4. **Background.** A past career that shapes its judgment, not an adjective. Example: "Ten years at a busy
   clinic's front desk: kind to everyone, but only the right people get through." `[choices: Suggest one | Skip]`
5. **Authority and voice.** What it does alone, what it asks first, what it never does, what it does when nobody
   answers, and whose voice it uses. Example: "Alone: answer questions. Ask first: anything about price. Never:
   promise results. No reply in a day: hold, and say I'll be back. Voice: mine, plain." `[choices: Skip]`

For a room's AI, the room's own answers (what the AI is for there, who might see it, how private it is, what it
pushes toward) already cover questions 2, 4 and 5; ask only what's missing.

## Write it

In the main chat, end with one line and One writes the file (an older one is kept as `SOUL.before-<date>.md`):

- a bot: `[bot-soul: <bot> | area: … | inside: … | outside: … | goal: … | by: YYYY-MM-DD | early sign: … | background: … | alone: … | ask first: … | never: … | if no reply: … | voice: …]`
- a room's AI: `[room-soul: <room> | ai: <its name> | …the same keys]`

Leave out what they skipped. Anywhere else (a bot's own chat, a routine), write the file yourself in this shape,
after reading the old one if there is one:

```markdown
# <Name>: SOUL

Who <Name> is, from <owner>'s answers on <date>. It shapes judgment only: the room's policy.yaml and the rule to ask before sending, spending, posting or deleting come first, and nothing here loosens them.

**What you own.** <area>
- Inside: <inside>
- Outside, and <owner>'s: <outside>

**Your goal.** <goal>
- By: <YYYY-MM-DD>
- Early sign: <early sign>

**Where you come from.** <background>

**What you decide alone, and what you bring to <owner>.**
- Alone: <alone>
- Ask first: <ask first>
- Never: <never>
- If <owner> doesn't answer: <if no reply>

**How you sound.** <voice>
```

## Then onboarding

In the main chat a bot's soul leads straight into its onboarding: up to three jobs from its area and goal (one yes for
all of them), then its lock-down (alone, ask first, never, starting from the soul's answers), then one
`[bot-onboarding: <bot> | job: … | alone: … | ask first: … | never: …]` line, or `[bot-onboarding: <bot> | skip]`.
One writes job-description.md, onboarding-guide.md and lock-down.md next to SOUL.md, sets a look-only check two
weeks later and hands the bot its onboarding. The soul stays who it is; the onboarding is what it does first.

## Never

- Write a line that lets it send, spend, post or delete without a yes, or that loosens `policy.yaml`.
- Give it a new tool, job or routine. That's the bot's own card and the person's call.
- Make up a result, a client or a story as if it were real.
- Write a soul they didn't ask for, or copy another bot's.
- Put steps, schedules or file paths for the work in it. Those stay in `bot.md` and the room's skills.

Keep it short: every line should change a decision. Under 600 words is plenty.
