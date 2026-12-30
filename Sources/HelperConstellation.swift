import AppKit
import SwiftUI

// MARK: - Helpers around the assistant, with no limit (Claude Design "Helper View Options", option A, picked by Omar)
// Every helper, working or finished, is an orb you can see and tap. As more arrive the orbs get smaller and
// wrap into more rings around the assistant's orb. Orange first (needs your yes, done and not opened yet),
// then working, then done. Never a fixed number of spots and never a "+N more" line.

/// Where each helper sits: orbits (ellipses) around the assistant, in design points (orb centre = 0,0).
/// Checkpoints from the design (handoff/PROMPT.md): 1–4, 5–8, 9–10, 11–15; past 15 one more orbit per ten helpers.
enum HelperRings {
    struct Look {
        let orb: CGFloat  // orb size on the inner orbits
        let label: CGFloat  // label width before it shortens with "…"
        let title: CGFloat  // title font size
        let line: CGFloat  // status line font size
    }
    struct Ring {
        let rx: CGFloat
        let ry: CGFloat
        let angles: [Double]  // degrees, 0 = right, clockwise (90 = down)
        var orb: CGFloat? = nil  // smaller orbs on deep outer orbits
        var fade: Double = 1  // and a little dimmer, for depth
    }
    struct Spot {
        let at: CGPoint
        let orb: CGFloat
        let fade: Double
    }
    struct Layout {
        let look: Look
        let rings: [Ring]
        let spots: [Spot]  // one per helper, in the order given
        var reachX: CGFloat { (rings.map(\.rx).max() ?? 0) + look.label / 2 }
        /// How far helpers reach above or below the assistant (orb on top, its words under it).
        var reachY: CGFloat {
            let up = spots.map { -$0.at.y + $0.orb / 2 }.max() ?? 0
            let down = spots.map { $0.at.y + $0.orb / 2 + 40 }.max() ?? 0
            return max(up, down)
        }
    }

    static func layout(count n: Int) -> Layout {
        var look: Look
        var rings: [Ring]
        if n <= 4 {
            look = Look(orb: 42, label: 132, title: 12, line: 10.5)
            rings = [Ring(rx: 260, ry: 100, angles: [-30, 30, 150, 210])]
        } else if n <= 8 {
            look = Look(orb: 36, label: 122, title: 12, line: 10.5)
            rings = [Ring(rx: 180, ry: 135, angles: [-45, 45, 135, 225]), Ring(rx: 360, ry: 200, angles: [-15, 15, 165, 195])]
        } else if n <= 10 {
            look = Look(orb: 32, label: 150, title: 11.5, line: 10)
            rings = [Ring(rx: 180, ry: 135, angles: [-45, 45, 135, 225]), Ring(rx: 375, ry: 205, angles: [-32, 0, 32, 148, 180, 212])]
        } else {
            // Past 15: one more orbit per ten helpers; every orb shrinks 2 points per extra orbit (never under 22).
            var extra = 0
            var room = 15
            while n > room {
                room += extra % 2 == 0 ? 10 : 8
                extra += 1
            }
            let shrink = CGFloat(2 * extra)
            look = Look(orb: max(22, 28 - shrink), label: 92, title: 11, line: 10)
            rings = [
                Ring(rx: 160, ry: 120, angles: [-45, 45, 135, 225]),
                Ring(rx: 250, ry: 170, angles: [-90, -30, 30, 150, 210]),
                Ring(rx: 400, ry: 250, angles: [-30, 0, 30, 150, 180, 210], orb: max(22, 24 - shrink), fade: 0.8),
            ]
            // Outer orbits sit above and below the third one's side spots, alternating spots so words never meet.
            for k in 0..<extra {
                let even = k % 2 == 0
                let a: [Double] = even ? [-45, 45, 135, 225, -70, 70, 110, 250, -90, 90] : [-57, 57, 123, 237, -80, 80, 100, 260]
                rings.append(Ring(rx: 420, ry: 335 + 110 * CGFloat(k), angles: a, orb: 22, fade: max(0.5, 0.7 - 0.1 * Double(k))))
            }
        }
        var spots: [Spot] = []
        var used: [Ring] = []
        for r in rings where spots.count < n {
            for d in r.angles where spots.count < n {
                let rad = d * .pi / 180
                spots.append(Spot(at: CGPoint(x: r.rx * cos(rad), y: r.ry * sin(rad)), orb: r.orb ?? look.orb, fade: r.fade))
            }
            used.append(r)
        }
        return Layout(look: look, rings: used, spots: spots)
    }

    /// Needs your yes, then done and not opened, then working, then done (stable: oldest first within each).
    static func rank(_ h: Helper) -> Int {
        if h.state == "needsYes" { return 0 }
        if h.waiting { return 1 }
        if h.state == "working" { return 2 }
        return 3
    }
    static func sorted(_ hs: [Helper]) -> [Helper] {
        hs.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }
    static func orbTime(_ t: Double, _ i: Int) -> Double { t + Double(i) * 3.1 }
    /// What the line under a helper says.
    static func status(_ h: Helper) -> String {
        if h.state == "needsYes" { return "Needs your yes" }
        if h.waiting { return "Done · tap to take a look" }
        if h.state == "done" { return "Done" }
        return RepoQueue.line(h) ?? h.line  // waiting its turn on a repo's main (RepoQueue.swift)
    }
}

/// The assistant in the middle and every helper around it, on faint dashed orbits. No limit.
struct HelperConstellation: View {
    @ObservedObject var m: Model
    var still = false  // renders: no motion
    /// A long press on a working helper's orb asks "Stop this helper?" in a pop-up over the window (`HomePopups`).
    var stopAsk: UUID? {
        get { m.stopAsk }
        nonmutating set { m.stopAsk = newValue }
    }
    @State var hover: UUID?
    var pointed: UUID? = nil  // renders: this one shown as if pointed at
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    var body: some View {
        let hs = HelperRings.sorted(m.helpers.filter { $0.bot == nil })  // bots live in the column on the left (BotsColumn.swift)
        let lay = HelperRings.layout(count: hs.count)
        let calm = still || reduceMotion
        GeometryReader { g in
            // A narrow window pulls the orbits in to fit; orbs and words keep their size.
            let k = hs.isEmpty ? 1 : min(1, max(0.55, (g.size.width - 16) / (2 * lay.reachX)))
            // No clock around the whole constellation (it redrew every orb, label and button 30 times a second, so typing
            // and the orbs stuttered, Nov 18 2026): each helper's orb moves on its own clock (`HelperMotion`), its words
            // change once a second, and the orbits and the assistant's orb (its own clock) never redraw for them.
            ZStack {
                if !hs.isEmpty {
                    Canvas { ctx, size in
                        let c = CGPoint(x: size.width / 2, y: size.height / 2)
                        for r in lay.rings {
                            let e = CGRect(x: c.x - r.rx * k, y: c.y - r.ry, width: r.rx * 2 * k, height: r.ry * 2)
                            ctx.stroke(
                                Path(ellipseIn: e), with: .color(WorldLook.cream.opacity(0.075)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        }
                    }
                    .allowsHitTesting(false)
                }
                Orb(size: 92, active: m.thinking || m.gate == .gettingReady)  // the assistant's own orb; it breathes while getting ready
                    .starCalm(radius: 100, feather: 50)  // the galaxy keeps clear of the orb
                    .anchorPreference(key: BotAnchors.self, value: .center) { ["orb": $0] }  // a working bot's thread ends here
                    .opacity(m.openHelper == nil ? 1 : 0.5)
                    .contentShape(Circle())
                    .onTapGesture { if m.openHelper != nil { withAnimation(.easeOut(duration: 0.3)) { m.openHelper = nil } } }
                    .help(m.openHelper == nil ? "" : "Back to \(m.name)")
                    .onHover { inside in if m.openHelper != nil { inside ? NSCursor.pointingHand.push() : NSCursor.pop() } }
                ForEach(Array(hs.enumerated()), id: \.element.id) { i, h in
                    let s = lay.spots[i]
                    spot(h, i: i, calm: calm, look: lay.look, spot: s, at: CGPoint(x: s.at.x * k, y: s.at.y))
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .frame(maxWidth: .infinity)
        .frame(height: hs.isEmpty ? 150 : max(470, lay.reachY * 2 + 20))
        .animation(.spring(response: 0.7, dampingFraction: 0.8), value: m.helpers.map(\.id))
    }

    func spot(_ h: Helper, i: Int, calm: Bool, look: HelperRings.Look, spot: HelperRings.Spot, at p: CGPoint) -> some View {
        let sleeping = m.asleep(h)  // being picked back up: dim, "starting again", can't be tapped (StartupGate.swift)
        let on = (hover == h.id || pointed == h.id) && !sleeping
        let warm = (h.viewState == .needsYes || m.asking(h)) && !sleeping  // its yes, or an ask from the engine (EngineAsks.swift)
        let opened = h.state == "done" && !h.waiting
        let gap: CGFloat = spot.orb >= 40 ? 7 : 5
        let owner = h.ownerBot  // a bot's own helper wears its colour and name (BotHelpers.swift)
        let priv = BotHelpers.isPrivate(h)  // a private room's: a headline only, never its title or steps
        let tagH: CGFloat = look.title * 1.25 + look.line * 1.25 + 7 + (owner != nil && !priv ? look.line * 1.25 : 0)
        let dy: CGFloat = p.y + (gap + tagH) / 2  // centre the orb (not orb + label) on its spot
        let dimmed: Bool = m.openHelper != nil && m.openHelper != h.id
        let alpha: Double = dimmed ? 0.5 : (on ? 1 : spot.fade) * (sleeping ? 0.62 : 1)
        let state = h.viewState
        let fill = h.state == "working" || h.pausedForBudget == true ? Budget.fill(h) : nil
        let line = sleeping ? GateWords.helper : m.progressLine(h, now: HelperProgress.now(Date()), short: true)
        return Button {
            if stopAsk == h.id { return }  // the long press already asked; this is its release
            m.focusHelper(h.id)
        } label: {
            // Its words once a second: the real step, its time, or "No progress for 6 min" (HelperProgress.swift).
            PaceRest(ticker: .second) { date in
                let now = HelperProgress.now(date)
                let words =
                    sleeping
                    ? GateWords.helper
                    : priv ? (h.state == "working" ? "Working" : warm ? "Needs your yes" : "Done") : m.progressLine(h, now: now, short: true)
                let tag = HelperTag(
                    title: priv ? "Private · \(owner.map(Bots.roomShown) ?? "")" : h.title, line: words, look: look, warm: warm,
                    opened: opened, full: on, quiet: !sleeping && !priv && m.seemsStuck(h, now: now), by: priv ? nil : owner?.name,
                    tint: owner.map { Bots.hex($0.color) }, brain: priv ? nil : HelperBrain.badge(h))
                HelperMotion(calm: calm, quick: h.state == "working", seed: Double(i)) { t in
                    HelperFace(
                        state: state, t: calm ? 0.9 : HelperRings.orbTime(t, i), orb: spot.orb, gap: gap, opened: opened, tag: tag,
                        sleeping: sleeping, fill: fill, tint: owner.map { Bots.hex($0.color) })
                }
            }
            .starCalm(pad: 8, feather: 16, floor: 0.15)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(BotHelpers.shown(h)), \(priv ? "" : line)")
        // Nothing on the orb takes it off the screen (Omar lost one to a stray click on an X here): no X, no
        // right-click item, no swipe, no key. Only "Got it" inside its thread, or asking the assistant.
        .onHover { inside in hover = inside ? h.id : (hover == h.id ? nil : hover) }
        .contextMenu {
            if h.state == "working" { Button("Stop") { m.stopHelper(h.id) } }
        }
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.6).onEnded { _ in if h.state == "working" { stopAsk = h.id } })
        .allowsHitTesting(!sleeping)  // not back yet: no tap, no X, no menu, no long press
        .offset(x: p.x, y: dy)
        .zIndex(on ? 5 : 1)
        .opacity(alpha)
        .transition(
            .asymmetric(
                insertion: .scale(scale: 0.2).combined(with: .opacity),
                removal: .offset(x: -p.x, y: -p.y).combined(with: .scale(scale: 0.1)).combined(with: .opacity)))
    }
}

/// A helper's slow float (3 points each way) and its orb's clock, at the screen's full rate. Only the orb and its words
/// redraw for it; the spot it floats around, its star-free zone and its button stay put. Reduce Motion: still.
/// How often the small moving things (helper orbs, bot moons, a bot's travelling light) redraw: nil = every frame the
/// screen shows (120 a second on ProMotion). `--test-smooth --fps N` compares a cap; nothing else sets it.
enum Motion {
    nonisolated(unsafe) static var every: Double? = nil
    /// How many moving pictures were drawn so far (orbs, bot moons, the stars, helpers drifting): `--test-idle` reads it.
    nonisolated(unsafe) static var drawn = 0
    nonisolated(unsafe) static var orbDrawn = 0  // of those, the floating orb's
    @discardableResult static func drew() -> Int {
        drawn += 1
        return drawn
    }
}

struct HelperMotion<Content: View>: View {
    let calm: Bool
    /// It's at work: its circling light moves at full rate. Otherwise it only drifts (Pace.calmFront).
    var quick = false
    let seed: Double
    @ViewBuilder let content: (Double) -> Content
    var body: some View {
        if calm {
            content(21.7)
        } else {
            PaceClock(quick: quick, slow: true) { date in
                let t = date.timeIntervalSince(WorldLook.start)
                let _ = Motion.drew()
                content(t).offset(x: sin(t * 0.23 + seed * 1.9) * 3, y: cos(t * 0.19 + seed * 2.7) * 3)
            }
        }
    }
}

/// A helper's orb with its check (if opened) and its words under it.
struct HelperFace: View {
    let state: HelperState
    let t: Double
    let orb: CGFloat
    let gap: CGFloat
    let opened: Bool
    let tag: HelperTag
    var sleeping = false
    var fill: Double? = nil  // used ÷ budget: the thin arc (Budget.swift)
    var tint: UInt32? = nil  // started by a bot: a ring in its colour (BotHelpers.swift)
    var body: some View {
        VStack(spacing: gap) {
            ZStack(alignment: .bottomTrailing) {
                // Reduce Motion: the orange pulse holds still as a ring (a fixed moment of the pulse).
                if sleeping {
                    SleepingOrb(size: orb, t: t)
                } else {
                    HelperOrb(state: state, t: t, size: orb, check: false).frame(width: orb, height: orb)
                        .overlay { if let f = fill { BudgetArc(fill: f, size: orb * 1.32) } }  // its share of the week (Budget.swift)
                        .overlay {
                            if let c = tint { Circle().strokeBorder(Color(hex: c, 0.85), lineWidth: 2).frame(width: orb * 1.16, height: orb * 1.16) }
                        }
                }
                if opened && !sleeping { HelperTick(size: orb >= 40 ? 15 : orb >= 34 ? 13 : 11).offset(x: 3, y: 3) }
            }
            tag
        }
        .contentShape(Rectangle())
    }
}

/// A helper's title and status under its orb. Long titles end in "…"; pointing at one shows it in full.
struct HelperTag: View {
    let title: String
    let line: String
    let look: HelperRings.Look
    var warm = false
    var opened = false
    var full = false
    var quiet = false  // no progress for a while: its line goes a calm amber
    var by: String? = nil  // the bot that started it, in its colour (BotHelpers.swift)
    var tint: UInt32? = nil
    var brain: String? = nil  // "on Fable 5.2": a brain of its own (HelperBrain.swift)
    var body: some View {
        VStack(spacing: 1) {
            if let by { Text(by).font(.system(size: look.line, weight: .medium)).foregroundStyle(Color(hex: tint ?? 0xF6B46E)) }
            Text(title).font(.system(size: look.title, weight: .semibold))
                .foregroundStyle(warm ? Color(hex: 0xF6B46E) : WorldLook.cream.opacity(opened ? 0.62 : 1))
            Text(RepoQueue.wraps(line) ? RepoQueue.keepTogether(line) : line).font(.system(size: look.line)).lineLimit(RepoQueue.wraps(line) ? 3 : 1)
                .foregroundStyle(
                    warm ? Color(hex: 0xF6B46E, 0.8) : WorldLook.cream.opacity(opened ? 0.36 : 0.52))
            if let brain { Text(brain).font(.system(size: look.line - 0.5)).foregroundStyle(WorldLook.cream.opacity(opened ? 0.3 : 0.42)) }
        }
        .lineLimit(1).truncationMode(.tail).multilineTextAlignment(.center)
        .padding(.horizontal, 7).padding(.vertical, 3)
        .frame(maxWidth: full ? nil : look.label)
        .fixedSize(horizontal: full, vertical: true)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(hex: 0x232326, full ? 1 : 0)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(WorldLook.cream.opacity(full ? 0.08 : 0)))
        .shadow(color: .black.opacity(full ? 0.5 : 0), radius: 10, y: 6)
    }
}

/// The small cream check on a finished helper you've already opened.
struct HelperTick: View {
    let size: CGFloat
    var body: some View {
        Circle().fill(WorldLook.cream).frame(width: size, height: size)
            .overlay(Image(systemName: "checkmark").font(.system(size: size * 0.55, weight: .heavy)).foregroundStyle(WorldLook.bg))
            .overlay(Circle().strokeBorder(WorldLook.bg, lineWidth: 2).padding(-2))
    }
}

/// A tiny still orb: next to the assistant's name and in front of its last reply.
struct MiniOrb: View {
    var size: CGFloat = 14
    var body: some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [Color(hex: 0x4A4845), Color(hex: 0x1C1C1E)], center: UnitPoint(x: 0.4, y: 0.38), startRadius: 0, endRadius: size * 0.6)
            )
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(WorldLook.cream.opacity(0.55), lineWidth: 1.5))
            .shadow(color: Color(hex: 0xFFECD6, 0.25), radius: 4)
    }
}

/// The older helper label (title and status), still used by the render-only helper scenes.
struct HelperLabel: View {
    let title: String
    let line: String
    var warm = false
    var body: some View {
        VStack(spacing: 2) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(warm ? Color(hex: 0xF6B46E) : WorldLook.cream.opacity(0.92))
            Text(line).font(.system(size: 10.5)).foregroundStyle(WorldLook.cream.opacity(warm ? 0.8 : 0.66))
        }.multilineTextAlignment(.center).fixedSize()
    }
}
