import Foundation

// MARK: - One Demo's made-up life: Sam Rivera, a product manager at Contoso (Microsoft's own made-up company)

/// Every word here is invented. No real company, client or person from the owner's life; the demo check
/// (`DemoScan`) proves it on every rehearsal. Dates are written relative to the day the demo opens.
enum DemoText {
    static let user = "Sam"
    static let fullName = "Sam Rivera"
    static let assistant = "Nova"

    static let agents = """
        # Sam's brain

        This folder is Sam Rivera's AI brain. One brain, three rooms. Each room is one part of Sam's life,
        with its own AI and its own rules. Nova, Sam's assistant, is the chief of staff: she routes each request to
        the right room and runs anything across rooms. Each room's AI is its president and reports to Sam through Nova.

        | Room | Folder | President | Holds | Never holds |
        |---|---|---|---|---|
        | Personal | `personal-room/` | Hestia, President of Life | home, health, money, learning, friends | work for Contoso |
        | Work | `work-room/` | Ajax, President of Work | Sam's own notes about the job: projects, people, wins | anything private from home |
        | Ventures | `ventures-room/` | Argo, President of Ventures | the weekend print shop | work for Contoso, home |

        Each president reads its `agents/<name>/SOUL.md` first, every session. `policy.yaml` stays above every soul.

        ## Rules every room follows
        - Reading and drafting are fine. Sending, spending and deleting wait for Sam's yes.
        - Rooms never copy from each other. A fact that matters to another room crosses as one dated line.
        - One question at a time. A recommendation, not a menu. Plain words.

        """
    static let owner = """
        # Who this brain belongs to
        name: "Sam Rivera"
        assistant: "Nova"
        computer: "mac"
        tool: "one-app"
        storage: local

        """
    static let brainMap = """
        # Sam's brain map

        - [Personal room](personal-room/brain/life.md): home, money, learning
        - [Work room](work-room/brain/jobs.md): the Contoso job, the team, wins
        - [Ventures room](ventures-room/brain/ventures.md): the weekend print shop

        """

    static func roomAgents(_ title: String, ai: String = assistant, holds: String, never: String) -> String {
        """
        # Sam's \(title) room

        **First, read `../AGENTS.md`.** You are \(ai), Sam's partner for this part of life. Read your soul,
        `agents/\(ai.lowercased())/SOUL.md`, first, every session, and obey `policy.yaml`.

        **You hold:** \(holds)

        **You never hold:** \(never) If a request belongs in the other room, say so in one line and stop.

        | Where | What |
        |---|---|
        | `brain/` | How things stand right now. Open at the start. |
        | `memory/` | One file per day. Open the newest three before anything. |
        | `notes/` | Lasting notes. |
        | `bots/` | The bots that live in this room, one folder each. |

        """
    }

    static let life = """
        # My life, as it stands

        ## This week
        - **The one thing that matters:** finish week 3 of the SQL course before Friday.
        - **Dates coming up:** Mom's birthday Saturday (gift ordered), dentist Thursday 8:30 AM.

        ## By area
        | Area | What's active | Next step | Note |
        |---|---|---|---|
        | Money | Saving for a trip to Lisbon in May | Weekly money check, Sunday | [budget](../notes/budget.md) |
        | Learning | SQL for product managers, week 3 of 6 | Quiz with Study buddy at 7:30 PM | [course notes](../notes/sql-course.md) |
        | Health | Running 3 times a week | Long run Saturday morning | |
        | Home | New laptop, the old one is 6 years old | Pick one of the 3 Nova found | |

        ## Long projects
        - Lisbon in May: flights watched, about $640 so far.

        """
    static let budget = """
        # Budget

        | | Plan a month | Last month |
        |---|---|---|
        | Rent | $1,450 | $1,450 |
        | Groceries | $420 | $468 |
        | Eating out | $180 | $236 |
        | Transport | $95 | $88 |
        | Lisbon fund | $300 | $300 |

        Rule: if eating out goes over by more than $40, say so on Sunday.

        """
    static let sqlCourse = """
        # SQL for product managers

        - Week 1: SELECT, WHERE, ORDER BY. Done.
        - Week 2: GROUP BY and HAVING. Done, quiz 8/10.
        - Week 3: JOINs. In progress. LEFT JOIN still trips me up.
        - Week 4: window functions.

        """
    static let jobs = """
        # My jobs, as they stand

        ## This week
        - **The one thing that matters:** the onboarding checklist launch on Thursday.

        ## By job
        | Job | Hours | What's due | Who I owe | Note |
        |---|---|---|---|---|
        | Contoso, product manager (mobile app) | full time | checklist launch Thu, sprint review Fri | Maya (my manager): launch notes | [standup](../notes/standup.md) |
        | The team | | sprint review Fri | Leo (design), Priya (engineering lead) | Meeting notes bot after each meeting; Weekly update bot on Fridays |

        ## Wins to remember
        - Cut onboarding drop-off from 41% to 29% with the new checklist (test, Oct).
        - Ran the first customer council: 9 customers, 3 roadmap changes.

        """
    static let standup = """
        # Standup notes

        ## Yesterday
        - Signed off the checklist designs with Leo.
        - Wrote the launch notes draft for Maya.

        ## Today
        - Check the release build with QA at 11.
        - Prep the sprint review slides.

        ## Blocked
        - Waiting on the push notification copy from marketing.

        """

    static func memoryPersonal(_ y: String, _ t: String) -> String {
        """
        # \(y)

        - Ordered Mom's birthday gift (a reading lamp), arrives Friday.
        - [Money check] Eating out at $236, $56 over plan. Flagged for Sunday.

        # \(t)

        - Dentist moved to Thursday 8:30 AM.
        - [Study buddy] Week 3 quiz tonight at 7:30 PM: JOINs.

        """
    }
    static func memoryWork(_ y: String, _ t: String) -> String {
        """
        # \(y)

        - Checklist designs signed off with Leo.
        - [Meeting notes] Sprint planning: 3 decisions, 5 action items (2 are Sam's). Follow-up drafted.

        # \(t)

        - Maya asked for the launch notes by Wednesday noon.

        """
    }

    // MARK: Ready for you (finished helpers)

    static let laptops = """
        # Three laptops under $1,200

        | | Battery | Weight | Price | Why |
        |---|---|---|---|---|
        | **Pick: 14-inch, M-series, 16 GB** | 18 h | 1.5 kg | $1,099 | Fastest, quiet, lasts all day |
        | 13-inch, 16 GB | 15 h | 1.2 kg | $949 | Lightest, smaller screen |
        | 15-inch, 16 GB | 14 h | 1.9 kg | $1,149 | Big screen, heavier |

        **My pick:** the 14-inch. It fits the budget and the trip to Lisbon.

        """
    static let standupDone = """
        # Standup notes for today

        **Yesterday:** signed off the checklist designs with Leo; wrote the launch notes draft for Maya.
        **Today:** release build check with QA at 11; sprint review slides.
        **Blocked:** push notification copy from marketing.

        """
    static let draft = """
        **Draft reply to Maya**, waiting for your yes:

        > Hi Maya, the launch notes are attached. The checklist ships Thursday at 10 AM, with the push copy as the one open item. I'll confirm with marketing by Wednesday noon. Sam

        Send it from your email?

        [choices: Yes, send it | Change it | Not now]
        """

    // MARK: The chat

    static func chat() -> [(me: Bool, text: String, hoursAgo: Double)] {
        [
            (true, "Good morning", 26),
            (
                false,
                "Good morning, Sam. Three things today: the release build check with QA at 11, Maya wants the launch notes by Wednesday noon, and your SQL quiz is at 7:30 PM.",
                25.9
            ),
            (true, "Find me a laptop under $1,200 that lasts all day", 25.5),
            (false, "On it. I sent a helper to compare the options; it'll be on Ready for you when it's done.", 25.4),
            (true, "Remind me what we decided about eating out", 3),
            (
                false,
                "In your personal room: if eating out goes more than $40 over plan, Money check says so on Sunday. You're at $236 this month, $56 over.",
                2.9
            ),
            (true, "Write my standup notes for today", 1),
            (false, "Done. They're on Ready for you: yesterday, today, and one thing blocked (the push copy from marketing).", 0.9),
        ]
    }

    // MARK: Bots

    struct BotSeed {
        let name, color, room, job: String
        let uses: [String]
        let checkIn: String
        let log: [String]
        let rules: [String]
    }
    static let bots: [BotSeed] = [
        BotSeed(
            name: "Meeting notes", color: "teal", room: "work",
            job: "After each meeting, turn my notes into decisions and action items, and draft the follow-up",
            uses: ["Files", "Email drafts"], checkIn: "incoming",
            log: [
                "Sprint planning is done: 3 decisions, 5 action items (2 are yours: the push copy and the release note). The follow-up to the team is drafted and waiting for your yes.",
                "**You:** Make the action items a checklist\n\nDone. Each one has an owner and a date, and yours are at the top.",
            ],
            rules: ["Decisions first, then action items with an owner and a date", "Never send the follow-up without a yes"]),
        BotSeed(
            name: "Weekly update", color: "sky", room: "work",
            job: "Every Friday at 3 PM, draft my weekly status update for the team from my work room",
            uses: ["Files", "Email drafts"], checkIn: "morning",
            log: [
                "Last Friday's update: shipped the checklist designs, onboarding drop-off down to 29%, one risk (the push copy). Sent after your yes."
            ],
            rules: ["Five lines at most: shipped, numbers, next, risks, asks", "Never send without a yes"]),
        BotSeed(
            name: "Study buddy", color: "lilac", room: "personal", job: "Quiz me on my SQL course and keep track of what I miss",
            uses: ["Files"], checkIn: "asked",
            log: [
                "**You:** Quiz me on GROUP BY\n\n5 questions, you got 4. The miss: HAVING filters groups, WHERE filters rows before grouping.",
                "Week 3 starts tonight: JOINs. I'll start with LEFT JOIN, since that's the one you flagged.",
            ],
            rules: ["One question at a time", "Explain a miss in one sentence"]),
        BotSeed(
            name: "Money check", color: "sage", room: "personal", job: "Every Sunday, check my spending against my budget and say what's off",
            uses: ["Files"], checkIn: "morning",
            log: [
                "Sunday check: you're on plan except eating out ($236, $56 over). The Lisbon fund is at $1,500 of $2,400."
            ],
            rules: ["Only flag more than $40 over", "Never move money"]),
    ]

    // MARK: Routines (the dial)

    struct RoutineSeed {
        let id, name, line, expr, prompt: String
        let hour, minute: Int
    }
    static let routines: [RoutineSeed] = [
        RoutineSeed(
            id: "d3m0a1b2c3d4", name: "Good morning brief", line: "Weekdays 7:30 AM: today across both rooms, what's due and what needs Sam.",
            expr: "30 7 * * 1-5", prompt: "Give Sam a short good morning brief from both rooms.", hour: 7, minute: 30),
        RoutineSeed(
            id: "d3m0b2c3d4e5", name: "Weekly update: Friday draft", line: "Fridays at 3 PM: drafts the team status update for Sam's yes.",
            expr: "0 15 * * 5", prompt: "Draft Sam's weekly status update from the work room and wait for a yes.", hour: 15, minute: 0),
        RoutineSeed(
            id: "d3m0c3d4e5f6", name: "Study buddy: tonight's quiz", line: "Weekdays 7:30 PM: a 5-question SQL quiz.",
            expr: "30 19 * * 1-5", prompt: "Quiz Sam with 5 questions on this week's SQL topic.", hour: 19, minute: 30),
        RoutineSeed(
            id: "d3m0d4e5f6a7", name: "Money check: Sunday", line: "Sundays 6 PM: spending against the budget, what's off.",
            expr: "0 18 * * 0", prompt: "Check Sam's spending against the budget note and say what's off.", hour: 18, minute: 0),
        RoutineSeed(
            id: "d3m0e5f6a7b8", name: "Water the plants", line: "Mondays and Thursdays at 6 PM: a reminder.",
            expr: "0 18 * * 1,4", prompt: "Remind Sam to water the plants.", hour: 18, minute: 0),
    ]

    /// What a made-up helper or bot was in the middle of, given to its first real conversation (Model.demoFresh).
    static func carryOver(_ title: String, job: String, said: String) -> String {
        """
        (One app note: this is One Demo, a demo copy with a made-up owner, Sam. You are continuing the job "\(title)" \
        (\(job)). What you last said: \(said.isEmpty ? "nothing yet" : said). Nothing is connected in this demo (no email, \
        calendar or accounts): if Sam says yes to sending something, say plainly you'd send it once their email is \
        connected, and save the draft to Ready for you instead. Never show file paths.)


        """
    }
}
