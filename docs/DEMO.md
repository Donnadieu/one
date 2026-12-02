# One Demo

A copy of One to show other people, with none of the owner's own things in it (Omar, Dec 1 2026:
"They have asked me to present about One in my workplace. How could we demo without showing my
personal info, bots etc."). How it stays apart is in [SECURITY.md](SECURITY.md#one-demo-a-copy-to-show-other-people-dec-2026).

## Make it

    ./build.sh
    tools/demo-app.sh <folder>                 # → <folder>/One Demo.app (never /Applications by itself)
    "<folder>/One Demo.app/Contents/MacOS/One" --demo-setup

`--demo-setup` clones the installed engine and voice into `/Users/Shared/One Demo`, readies the
engine's own home, and writes Sam's made-up state. Then open One Demo once and sign in to Claude
(Switch AI › Claude): the demo has its own sign-in.

## Open and close it

- Open: double-click One Demo. It runs next to the real One (own bundle id, own folder, own engine).
- Close: ⌘Q. Nothing reopens it.
- Every open starts the same: Sam's brain, three bots, five routines, two results on Ready for you,
  a draft waiting for a yes, a short chat, all dated from today. What a rehearsal added is cleared.

## What's in it

Sam Rivera, a product manager at Contoso (Microsoft's own made-up company). Assistant: Nova.

- Rooms: Personal (private: money, the SQL course, health) and Work (the job, the next job).
- Bots: Job finder (Work, teal, each morning), Study buddy (Personal, lilac, when asked),
  Money check (Personal, sage, Sundays).
- Routines: Good morning brief, Job finder's morning roles, Study buddy's quiz, Money check's Sunday
  check, Water the plants.
- Ready for you: three laptops under $1,200, today's standup notes. Waiting for a yes: a reply to Maya.

All of it is in `Sources/DemoText.swift`.

## Check it

    "<folder>/One Demo.app/Contents/MacOS/One" --demo-check --images <screenshots folder>

Fails, naming the file or screenshot, if any of the owner's words or paths shows up. Words: the ones
built in (already public in this repo), his names and every email, phone and handle in his real One
memory (read only), and a private list in `~/Library/Application Support/One/demo-check-terms.txt`.
