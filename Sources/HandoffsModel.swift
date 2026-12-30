import Foundation

// MARK: - Handoffs on the model (Handoffs.swift): filing, waking the receiver, the receipt, the board, the flag.

@MainActor
extension Model {
    /// From `noteActivity`, when a bot's or helper's turn ends: its [handoff: …] lines (and [tell-helper: …] lines,
    /// which only the main chat acts on, so here they're read as handoffs) become handoffs, each waking its receiver;
    /// a line no bot can take is "not delivered": said plainly in its reply and flagged to the main assistant, never
    /// dropped (Omar, Dec 2 2026: a helper's [tell-helper: GM VCFG | …] vanished). Its words keep no claim of having
    /// handed anything off, and end with how each one stands.
    func takeHandoffs(_ id: UUID, now: Date = Date()) {
        guard let h = helpers.first(where: { $0.id == id }) else { return }
        let (first, lines) = Handoffs.asks(h.reply)
        let (rest, tells) = HelperTell.extract(first)
        let asks = lines + tells.map { (to: $0.0, job: $0.1, due: String?.none) }
        guard !asks.isEmpty else { return }
        var said = rest
        var status: [String] = []
        for a in asks {
            said = Handoffs.honest(said, to: a.to)
            if isChief(a.to) {
                status.append(handoffToChief(from: h, job: a.job, due: Handoffs.due(a.due), now: now))
            } else if let to = handoffReceiver(a.to, not: id) {
                // Held only when nothing moved, a reviewer's tug of war, or the hourly ceiling (HandoffLoops.swift).
                let all = Handoffs.load()
                switch HandoffLoops.hold(
                    all, from: h.title, to: to.title, job: a.job, now: now, changed: { workChanged(h, to, all, job: a.job, since: $0) })
                {
                case .tug(let t)?:
                    status.append(raiseTug(t, from: h, to: to, job: a.job, now: now))
                    continue
                case let held?:
                    status.append(notDelivered(from: h, to: a.to, job: a.job, due: a.due, why: HandoffLoops.why(held, h.title, to.title), now: now))
                    continue
                case nil: break
                }
                let ho = fileHandoff(from: h, name: h.title, to: to, job: a.job, due: Handoffs.due(a.due), via: "line", now: now)
                status.append(Handoffs.receipt(ho))
            } else {
                let n = a.to.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let helper = n == "all" || helpers.contains { $0.bot == nil && $0.title.lowercased() == n }
                let why = helper ? "\(a.to) isn't a bot; only bots and presidents take a handoff" : "there's no bot called \(a.to)"
                status.append(notDelivered(from: h, to: a.to, job: a.job, due: a.due, why: why, now: now))
            }
        }
        let tail = status.map { "↳ " + $0 }.joined(separator: "\n")
        update(id) { $0.reply = said.isEmpty ? tail : said + "\n\n" + tail }
    }

    /// A line no bot can take: kept whole, flagged to the main assistant, and her own turn starts on it. Returns the
    /// sender's line.
    func notDelivered(from h: Helper, to: String, job: String, due: String?, why: String, now: Date) -> String {
        Activity.add([handoffFlag(from: h, to: to, job: job, made: now, why: why, now: now, delivered: false)], now: now)
        var ho = Handoff(
            id: Handoffs.newID(), from: h.title, fromHelper: h.id.uuidString, fromRoom: h.bot?.room, fromPrivate: h.bot.map(Bots.isPrivate) ?? false,
            to: to, toHelper: "", job: job, due: Handoffs.due(due), made: now)
        ho.failed = why
        ho.flagged = now
        var all = Handoffs.load()
        all.append(ho)
        Handoffs.save(all, now: now)  // kept whole, like every handoff
        Helpers.log("\(h.title): a line for \(to) not delivered (\(why))")
        wakeChief()
        return "Not delivered: \(why). \(assistantName) will see it and can pass it on."
    }

    /// Whether a file the two bots work in changed after `since`: their folders, and the paths and work repos named in
    /// this note and their notes to each other in the last hour.
    func workChanged(_ a: Helper, _ b: Helper, _ all: [Handoff], job: String, since: Date) -> Bool {
        let pair = Set([a.title.lowercased(), b.title.lowercased()])
        let jobs =
            [job] + all.filter { Set([$0.from.lowercased(), $0.to.lowercased()]) == pair && since.timeIntervalSince($0.made) < 3600 }.map(\.job)
        let places = HandoffLoops.places(
            botFolders: [a, b].compactMap { $0.bot.map(Bots.folder) }, jobs: jobs, work: Env.support.appendingPathComponent("work", isDirectory: true)
        )
        return HandoffLoops.changed(places, since: since)
    }

    /// A reviewer sent the same item back twice for the same reason: not passed back, and not Iris's to pass on. The
    /// owner gets it as a decision in the main chat and on the phone, both sides in one line each. A private room's
    /// bot: a headline only. Returns the reviewer's line.
    func raiseTug(_ t: HandoffLoops.Tug, from h: Helper, to: Helper, job: String, now: Date) -> String {
        let priv = [h, to].contains { $0.bot.map(Bots.isPrivate) ?? false }
        var ho = Handoff(
            id: Handoffs.newID(), from: h.title, fromHelper: h.id.uuidString, fromRoom: h.bot?.room, fromPrivate: priv, to: to.title,
            toHelper: to.id.uuidString, job: job, made: now)
        ho.failed = HandoffLoops.why(.tug(t), h.title, to.title)
        ho.flagged = now
        ho.decision = now
        var all = Handoffs.load()
        all.append(ho)
        Handoffs.save(all, now: now)
        let text =
            priv
            ? "Two bots disagree and need your call; it's in \(h.title)'s chat on the left (a private room: not shown here)."
            : HandoffLoops.decision(t, user: userName)
        enqueue(.line(bubble: "**⚑ Your call**\n\n" + text, spoken: "\(h.title) and \(to.title) disagree. They need your call."))
        if !Env.selfTest { Task.detached { Messenger.send("⚑ Your call: " + text, to: Messenger.botChat) } }
        Helpers.log("handoff \(ho.id): \(h.title) → \(to.title) held as a tug of war; raised to the owner")
        return
            "Not passed back: you sent \"\(t.item)\" back twice for the same reason, so it went to \(userName.isEmpty ? "the owner" : userName) as a decision. Wait for the answer."
    }

    /// Her own turn, with nothing typed, for what was just handed to her (SayQueue.swift `.handoffs`): now when she's
    /// free, right after her turn when she's in one; one in her line takes every one waiting.
    func wakeChief() {
        guard !outbox.contains(.handoffs) else { return }
        enqueue(.handoffs)
    }
    /// Her turn is starting: every handoff waiting for her is taken (marked acted, once) and her note is made, for his
    /// own main chat. What it acts on or raises is kept for the turn (`chiefTaken`: her cross-room notes skip their
    /// lines, his phone gets them when he's away). nil when there's nothing left to act on or raise (a held sender's
    /// later ones stay flagged in her notes only).
    func takeChiefHandoffs(now: Date = Date()) -> String? {
        var all = Handoffs.load()
        let picks = Handoffs.forChief(all, now: now)
        guard !picks.isEmpty else { return nil }
        var items: [(Handoff, Handoffs.ChiefTake)] = []
        for k in all.indices {
            guard let p = picks.first(where: { $0.id == all[k].id }) else { continue }
            all[k].acted = now
            items.append((all[k], p.take))
            Helpers.log("handoff \(all[k].id) for \(assistantName): \(p.take)")
        }
        Handoffs.save(all, now: now)
        let told = items.sorted { $0.0.made < $1.0.made }
        chiefTaken = told.filter { $0.1 != .quiet }.map(\.0)
        return Handoffs.chiefNote(told, user: userName, audience: .owner)
    }

    /// After her turn on them, away from the Mac: the phone chat he's in gets what was handed to her and what she did,
    /// in one message (whole in his own chat, a headline in any other). At the Mac, nothing: the main chat has it.
    func phoneChief(_ items: [Handoff], reply: String) {
        guard !items.isEmpty, YesByPhone.reachable, YesByPhone.away() else { return }
        let last = YesByPhone.lastOrigin.flatMap { $0.hasPrefix(Messenger.botChat + ":") ? $0 : nil }
        let origin = last ?? Messenger.botChat + ":"
        let audience = Handoffs.audience(origin, home: Messenger.envValue("TELEGRAM_HOME_CHANNEL"))
        let parts = Choices.split(Helpers.strip(reply))
        let text = Handoffs.phoneText(items, reply: parts.body, audience: audience, assistant: assistantName)
        sendPhone(text, to: origin, choices: audience == .owner ? parts.choices : [])
        Helpers.log("handoffs \(items.map(\.id).joined(separator: ",")) for \(assistantName): to the phone (\(audience))")
    }

    /// The main assistant by her name, or "chief of staff" (Omar, Dec 2 2026: "There's no bot called Iris").
    func isChief(_ name: String) -> Bool {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'“”‘’"))).lowercased()
        let owner = userName.lowercased()
        let words = [
            assistantName.lowercased(), "chief of staff", "the chief of staff", "your chief of staff", "the main assistant",
            "\(owner)'s chief of staff",
        ]
        return !n.isEmpty && words.contains(n)
    }
    /// A handoff to the main assistant: kept whole, picked up at once, a flagged line with the whole job in her next note
    /// and in his main chat, a private room's too (his own chat; Omar, Dec 29 2026). Her cross-room notes get a private
    /// room's as a headline only. The same job again from the same sender within half an hour is the one already filed:
    /// no second line, no second turn. Returns the sender's line.
    func handoffToChief(from h: Helper, job: String, due: Date?, now: Date) -> String {
        let priv = h.bot.map(Bots.isPrivate) ?? false
        var all = Handoffs.load()
        if let first = all.last(where: {
            $0.toHelper == "main" && $0.failed == nil && $0.fromHelper == h.id.uuidString && Handoffs.same($0.job, job)
                && now.timeIntervalSince($0.made) < Handoffs.loopWindow
        }) {
            Helpers.log("handoff from \(h.title) to \(assistantName): the same job as \(first.id) again; not filed twice")
            return "Already with \(assistantName): you handed her this at \(Activity.time(first.made)). Nothing new went."
        }
        var ho = Handoff(
            id: Handoffs.newID(), from: h.title, fromHelper: h.id.uuidString, fromRoom: h.bot?.room, fromPrivate: priv, to: assistantName,
            toHelper: "main", job: job, due: due, made: now)
        ho.picked = now
        let own = isChief(h.title)  // her own line to herself is never acted on: it would go round
        if own { ho.acted = now }
        all.append(ho)
        Handoffs.save(all, now: now)
        let what =
            priv
            ? "⚑ handed you a job; it's whole in the main chat (a private room: a headline anywhere else)"
            : "⚑ handed you this; act on it or raise it: \(job)"
        Activity.add(
            [
                Activity.Line(
                    at: now, who: priv ? "A private room's bot" : h.title, room: priv ? Bots.roomShown(h.bot!) : h.bot?.room, kind: "handoff",
                    what: what, from: "said", helper: priv ? nil : h.id.uuidString, hash: Handoffs.chiefHash(ho.id))
            ], now: now)
        let room = h.bot.map { " (\(Bots.roomShown($0))\(priv ? ", private" : ""))" } ?? ""
        enqueue(.line(bubble: "**⚑ \(h.title)\(room) handed you this**\n\n\(job)", spoken: "\(h.title) handed you something."))
        if !own { wakeChief() }  // after the flagged line: he sees the job, then her turn on it (never her answer first)
        Helpers.log("handoff \(ho.id): \(h.title) → \(assistantName)")
        return "Delivered to \(assistantName) at \(Activity.time(now)); it's flagged in the main chat."
    }

    /// The bot a handoff names: an active bot (any room) by its exact name, never the sender itself.
    func handoffReceiver(_ name: String, not sender: UUID?) -> Helper? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return (bots + presidents).first { $0.id != sender && $0.title.lowercased() == n }
    }

    /// Files one handoff and wakes the receiver in its own chat with the job (nothing of the sender's room goes with it).
    @discardableResult
    func fileHandoff(from sender: Helper?, name: String, to: Helper, job: String, due: Date?, via: String, now: Date) -> Handoff {
        let ho = Handoff(
            id: Handoffs.newID(), from: name, fromHelper: sender?.id.uuidString, fromRoom: sender?.bot?.room,
            fromPrivate: sender?.bot.map(Bots.isPrivate) ?? false, to: to.title, toHelper: to.id.uuidString, job: job, due: due, made: now,
            via: via)
        var all = Handoffs.load()
        all.append(ho)
        Handoffs.save(all, now: now)
        // Straight into its line of messages, the way typing in its chat does, but without ending a step it waits on.
        followUps.append(FollowUp(c: Handoffs.message(ho, assistant: assistantName), helper: to.id, hidden: false))
        pumpFollowUps()
        nextUpForHelper(to.id)
        Activity.add([handoffLine(ho, now: now)], now: now)
        Helpers.log("handoff \(ho.id): \(name) → \(to.title) (\(via))")
        return ho
    }

    /// A message to a bot went into its turn: every handoff it carries is picked up now, once. The sender's chat and
    /// Iris's note get the receipt with the time.
    func handoffTaken(_ engine: String, now: Date = Date()) {
        botPickedUp(engine, now: now)  // a message passed from the phone chat, picked up too (BotPickup.swift)
        let ids = Handoffs.ids(in: engine)
        guard !ids.isEmpty else { return }
        var all = Handoffs.load()
        var done: [Handoff] = []
        for k in all.indices where ids.contains(all[k].id) && all[k].picked == nil {
            all[k].picked = now
            done.append(all[k])
        }
        guard !done.isEmpty else { return }
        Handoffs.save(all, now: now)
        for ho in done {
            if let s = ho.fromHelper.flatMap(UUID.init(uuidString:)) { handoffToChat(s, Handoffs.receipt(ho), now: now) }
            Activity.add([handoffLine(ho, now: now)], now: now)
        }
    }

    /// A line in the sender's own chat (and its kept chat file).
    func handoffToChat(_ id: UUID, _ entry: String, now: Date) {
        guard let h = helpers.first(where: { $0.id == id }) else { return }
        update(id) { $0.log = Array((($0.log ?? []) + [entry]).suffix($0.bot == nil ? 10_000 : 40)) }
        if h.bot != nil { BotChat.add(h, entry: entry, at: now) }  // a helper's chat is its log
        saveHelpers()
    }

    /// For Iris: "<sender> handed … to <receiver> · picked up <time>"; a private room's sender as a headline only.
    func handoffLine(_ ho: Handoff, now: Date) -> Activity.Line {
        if ho.fromPrivate {
            return Activity.Line(
                at: now, room: ho.fromRoom, priv: true, kind: "handoff", from: "said", helper: ho.fromHelper,
                hash: Activity.digest(ho.id + (ho.picked == nil ? "|filed" : "|picked")))
        }
        return Activity.Line(
            at: now, who: ho.from, room: ho.fromRoom, kind: "handoff", what: Handoffs.said(ho), place: "", from: "said", helper: ho.fromHelper)
    }

    /// The flagged line Iris gets when a handoff isn't picked up (or can't be). Never the job of a private room's bot.
    func handoffFlag(from sender: Helper?, to: String, job: String, made: Date, why: String, now: Date, delivered: Bool = true) -> Activity.Line {
        let priv = sender?.bot.map(Bots.isPrivate) ?? false
        let who = priv ? "A bot in the private room \(sender?.bot?.room ?? "")" : (sender?.title ?? "The request board")
        let ask = "raise it with \(userName.isEmpty ? "them" : userName)"
        let what: String
        if !delivered {
            what =
                priv
                ? "⚑ its message for \(to) was not delivered (\(why)); \(ask)"
                : "⚑ its message for \(to) was not delivered (\(why)): \(job) (\(Activity.time(made))); pass it on with [tell-helper: \(to) | …] or \(ask)"
        } else {
            what =
                priv
                ? "⚑ its handoff to \(to) is not picked up (\(why)), filed \(Activity.time(made)); \(ask)"
                : "⚑ handoff to \(to) not picked up (\(why)), filed \(Activity.time(made)); \(ask): \(job)"
        }
        return Activity.Line(at: now, who: who, room: priv ? nil : sender?.bot?.room, kind: "handoff", what: what, place: "", from: "said")
    }

    /// Every minute or so (from `tendRoutines`): new request-board rows naming a bot become handoffs, and a handoff
    /// that's an hour old (or past due) without being picked up gets one flag.
    func tendHandoffs(now: Date = Date(), rooms: [URL]? = nil, force: Bool = false) {
        if !force {
            guard onboarded, !Env.commandLine, now.timeIntervalSince(Self.handoffsTended) > 60 else { return }
            Self.handoffsTended = now
        }
        readBoards(rooms ?? Bots.rooms().map { URL(fileURLWithPath: $0.path, isDirectory: true) }, now: now)
        var all = Handoffs.load()
        // One restarted before her turn took them: they still go.
        if !Handoffs.forChief(all, now: now).isEmpty && !outboxRunning { wakeChief() }
        let due = Handoffs.overdue(all, now: now)
        guard !due.isEmpty else { return }
        var flags: [Activity.Line] = []
        for k in all.indices where due.contains(all[k].id) {
            all[k].flagged = now
            let ho = all[k]
            let late = ho.due.map { now >= $0 } ?? false
            let why = late ? "it was due \(Activity.time(ho.due!))" : "an hour and nothing"
            let sender = ho.fromHelper.flatMap(UUID.init(uuidString:)).flatMap { id in helpers.first { $0.id == id } }
            flags.append(handoffFlag(from: sender, to: ho.to, job: ho.job, made: ho.made, why: why, now: now))
        }
        Handoffs.save(all, now: now)
        Activity.add(flags, now: now)
    }
    nonisolated(unsafe) static var handoffsTended = Date.distantPast

    /// Each room's `vault/requests/board.md`: a row that names a bot and wasn't there before wakes that bot.
    func readBoards(_ rooms: [URL], now: Date) {
        var st = Handoffs.boards()
        if st.routing != Handoffs.routing {  // rows are routed differently now: read every board afresh, waking nobody
            st.boards = []
            st.routing = Handoffs.routing
        }
        let names = (bots + presidents).map(\.title)
        var changed = false
        for r in rooms {
            let board = r.appendingPathComponent("vault/requests/board.md")
            guard let text = try? String(contentsOf: board, encoding: .utf8) else { continue }
            let first = !st.boards.contains(board.path)
            if first {
                st.boards.append(board.path)
                changed = true
            }
            let president = presidents.first { $0.bot?.roomPath == r.path }?.title
            for row in Handoffs.rows(text) where Handoffs.open(row) {
                for to in Handoffs.owner(row, names: names, president: president).map({ [$0] }) ?? [] {
                    let seen = Handoffs.seenKey(row, to: to)
                    let sent = Handoffs.sentKey(row, to: to)
                    guard !st.seen.contains(seen) else { continue }
                    st.seen.append(seen)
                    changed = true
                    guard !first, !st.sent.contains(sent), let receiver = handoffReceiver(to, not: nil) else {
                        if first { st.sent.append(sent) }
                        continue
                    }
                    st.sent.append(sent)
                    let sender = Handoffs.named(row.from, names: names).first.flatMap { n in handoffReceiver(n, not: receiver.id) }
                    let job =
                        row.what + (row.by.isEmpty ? "" : " (by \(row.by))") + " [a row on the request board in \(Bots.pretty(r.lastPathComponent))]"
                    let ho = fileHandoff(
                        from: sender, name: sender?.title ?? row.from, to: receiver, job: job, due: Handoffs.due(row.by), via: "board", now: now)
                    if let s = sender { handoffToChat(s.id, Handoffs.receipt(ho), now: now) }
                }
            }
        }
        if changed { Handoffs.save(st) }
    }
}
