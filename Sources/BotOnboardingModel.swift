import Foundation

// MARK: - Onboarding in the app: the line that writes it, the bot that waits for it, the two-week check (BotOnboarding.swift)

@MainActor
extension Model {
    /// A finished reply's `[bot-onboarding: …]` lines (after `makeBots` and `soulLines`, so a bot made in the same
    /// reply already exists). Returns what's left to show.
    func onboardingLines(_ text: String, now: Date = Date()) -> String {
        let (rest, bodies) = TagLines.extract(text, tag: BotOnboarding.tag)
        for body in bodies {
            let (who, plan) = BotOnboarding.parse(body)
            guard let id = botID(named: who), let b = helpers.first(where: { $0.id == id })?.bot else {
                Helpers.log("an onboarding for a bot I can't find: \(Helpers.short(who, 60))")
                continue
            }
            guard !plan.skip, !plan.jobs.isEmpty else {
                Helpers.log("onboarding skipped for the bot \"\(b.name)\": it starts without it")
                startHeldBot(id, work: nil)
                continue
            }
            onboard(id, b, plan, now: now)
        }
        return rest
    }

    /// Writes its files, sets its two-week check, and hands it the onboarding as its first work.
    func onboard(_ id: UUID, _ b: BotInfo, _ plan: BotOnboarding.Plan, now: Date = Date()) {
        let soul = (try? String(contentsOf: Souls.bot(b), encoding: .utf8)) ?? ""
        let room = URL(fileURLWithPath: b.roomPath, isDirectory: true)
        let policy = (try? String(contentsOf: room.appendingPathComponent("policy.yaml"), encoding: .utf8)) ?? ""
        let lock = BotOnboarding.lockDown(plan, soul: soul, policy: policy)
        let due = BotOnboarding.checkDate(now)
        BotOnboarding.write(b, plan, lock, owner: userName, check: due, now: now)
        let who = userName.isEmpty ? "its owner" : userName
        BotRoom.record(
            b,
            "Decided: onboarding agreed with \(who): \(plan.jobs.count) job\(plan.jobs.count == 1 ? "" : "s") (\(plan.jobs.map(\.name).joined(separator: "; "))). Two-week check on \(Bots.today(due)).",
            now: now)
        scheduleOnboardingCheck(b, at: due)
        BotContext.write(b)  // its brief now names its job description and lock-down
        startHeldBot(id, work: BotOnboarding.firstWork(b, owner: userName, new: isWaitingFirstTurn(id)))
        Helpers.log("onboarded the bot \"\(b.name)\": \(plan.jobs.count) jobs, \(lock.moved.count) moved to ask first, check on \(Bots.today(due))")
    }

    /// Made in the chat and not started yet: its first turn waits for its onboarding.
    func isWaitingFirstTurn(_ id: UUID) -> Bool {
        guard let h = helpers.first(where: { $0.id == id }) else { return false }
        return h.heldUntil != nil && (h.log ?? []).isEmpty
    }

    /// Hands a bot its first work. A bot made in the chat that waits for it starts now, its brief and the work together;
    /// a bot already at work gets the work as a message from them.
    func startHeldBot(_ id: UUID, work: String?) {
        guard let h = helpers.first(where: { $0.id == id }), let b = h.bot else { return }
        let fresh = isWaitingFirstTurn(id)
        update(id) {
            $0.heldUntil = nil
            if $0.sid == nil { $0.firstWork = work }  // still opening its chat: makeBot starts it with this
        }
        saveHelpers()
        if fresh {
            guard h.sid != nil else { return }
            beginBotTurn(id, Bots.brief(b, user: userName) + (work.map { "\n\n" + $0 } ?? ""))
        } else if let work {
            if let hand = BotOnboarding.handTo { return hand(id, work) }
            tellHelper(id, message: work)
        }
    }

    func beginBotTurn(_ id: UUID, _ text: String) {
        update(id) {
            $0.state = "working"
            $0.line = "Getting ready…"
        }
        Task { @MainActor in await self.firstTurn(id, text) }
    }

    /// A bot's first turn: its brief, with its onboarding when it has one.
    func firstTurn(_ id: UUID, _ text: String) async {
        if let hand = BotOnboarding.handTo { return hand(id, text) }
        await runHelper(id, text, images: [])
    }

    /// From `tendSouls`: a bot that waited an hour for its onboarding starts with its brief alone.
    func tendOnboarding(now: Date = Date()) {
        for h in helpers where h.bot != nil {
            guard let until = h.heldUntil, until < now else { continue }
            Helpers.log("the bot \"\(h.title)\" waited an hour for its onboarding: it starts without it")
            startHeldBot(h.id, work: nil)
        }
    }

    /// One look-only run 14 days later. A private room's bot owns it, so its report stays in the bot's chat.
    func scheduleOnboardingCheck(_ b: BotInfo, at due: Date) {
        let priv = Bots.isPrivate(b)
        let name = BotOnboarding.routineName(b, isPrivate: priv)
        let args = [
            "cron", "create", BotOnboarding.when(due), BotOnboarding.prompt(b, owner: userName, isPrivate: priv), "--name", name, "--deliver",
            "local",
        ]
        let label = BotOnboarding.label(b, check: due)
        func made(_ code: Int32, _ out: String) {
            guard code == 0,
                let job = BotOnboarding.jobID(out) ?? NightlyRoutine.jobs().last(where: { ($0["name"] as? String) == name })?["id"] as? String
            else {
                Helpers.log("couldn't set the two-week check for \"\(b.name)\": \(Helpers.short(out, 200))")
                BotOnboarding.note(b, "the two-week check couldn't be set: ask for it again.")
                return
            }
            BotOnboarding.saveLabel(job, label)
            BotOnboarding.note(b, "two-week check set for \(Bots.today(due)) (routine \(job), \"\(label.name)\"), look only.")
        }
        if let run = BotOnboarding.cronRun {
            let (code, out) = run(args)
            return made(code, out)
        }
        Task { @MainActor in
            let (code, out) = await hermesRun(args)
            made(code, out)
        }
    }
}
