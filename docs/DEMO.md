# One Demo

A copy of One to show other people, with none of the owner's own things in it (Omar, Dec 1 2026:
"They have asked me to present about One in my workplace. How could we demo without showing my
personal info, bots etc."). How it stays apart is in [SECURITY.md](SECURITY.md#one-demo-a-copy-to-show-other-people-dec-2026).

## Make it

    ./build.sh
    tools/demo-app.sh <folder>                 # → <folder>/One Demo.app (never /Applications by itself)
    "<folder>/One Demo.app/Contents/MacOS/One" --demo-setup

`--demo-setup` clones the installed engine and voice into `/Users/Shared/One Demo`, readies the
engine's own home, and writes Sam's made-up state. No sign-in: One Demo borrows the access pass of
the Claude sign-in your One already has (never its renewal key), so your One must be open too.

## Open and close it

- Open: double-click One Demo. It runs next to the real One (own bundle id, own folder, own engine).
- Close: ⌘Q. Nothing reopens it.
- Every open starts the same: Sam's brain, four bots, five routines, two results on Ready for you,
  a draft waiting for a yes, a short chat, all dated from today. What a rehearsal added is cleared.

## What's in it

Sam Rivera, a product manager at Contoso (Microsoft's own made-up company). Assistant: Nova.

- Rooms: Personal (private: money, the SQL course, health) and Work (the job, the next job).
- Bots, two for work and two for life: Meeting notes (Work, teal: decisions, action items and the
  follow-up after each meeting), Weekly update (Work, sky: the Friday status update), Study buddy
  (Personal, lilac: quizzes on a course), Money check (Personal, sage: Sundays, spending vs budget).
- Routines: Good morning brief, Weekly update's Friday draft, Study buddy's quiz, Money check's Sunday
  check, Water the plants.
- Ready for you: three laptops under $1,200, today's standup notes. Waiting for a yes: a reply to Maya.

All of it is in `Sources/DemoText.swift`.

## Check it

    "<folder>/One Demo.app/Contents/MacOS/One" --demo-check --images <screenshots folder>

Fails, naming the file or screenshot, if any of the owner's words or paths shows up. Words: the ones
built in (already public in this repo), his names and every email, phone and handle in his real One
memory (read only), and a private list in `~/Library/Application Support/One/demo-check-terms.txt`.
