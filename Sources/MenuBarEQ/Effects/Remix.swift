// Part of Barbeat, by Ichiro Ashihara (@IchiroA). MIT License.
import Foundation

/// What in the music can bring an effect in on Remix.
enum RemixTrigger: String, CaseIterable, Identifiable {
    case bass, mids, highs, buildUp, drop, breakdown
    var id: String { rawValue }

    var title: String {
        switch self {
        case .bass: return "Bass"
        case .mids: return "Mids"
        case .highs: return "Highs"
        case .buildUp: return "Build-up"
        case .drop: return "Drop"
        case .breakdown: return "Breakdown"
        }
    }

    var help: String {
        switch self {
        case .bass: return "Kicks and bass hits."
        case .mids: return "Snares, claps, stabs and voices."
        case .highs: return "Hi-hats, cymbals and bright sounds."
        case .buildUp: return "The song winding up to something."
        case .drop: return "Drops. With more sensitivity, smaller lifts too."
        case .breakdown: return "The quiet part after a big one. With more sensitivity, smaller dips too."
        }
    }

    /// A single hit, rather than a part of the song.
    var isHit: Bool { self == .bass || self == .mids || self == .highs }
}

/// One effect's place in Remix: whether it's in, what brings it in, how easily, and how long it keeps the screen.
struct RemixSlot {
    var kind: EffectKind
    var on = true
    var trigger = RemixTrigger.bass
    /// 0 never ... 1 at the slightest sign.
    var sense: Float = 0.5
    /// 0...1: one beat up to 8 bars (see `beats`).
    var stay: Float = 0.4

    /// Beats it stays before another can take over: 1, 2, 4, 8, 16 or 32.
    var beats: Double { Self.beats(Double(stay)) }
    static func beats(_ stay: Double) -> Double { exp2((stay * 5).rounded()) }
    static func label(_ stay: Double) -> String {
        let beats = Int(Self.beats(stay))
        return beats < 4 ? "\(beats) beat\(beats == 1 ? "" : "s")" : "\(beats / 4) bar\(beats == 4 ? "" : "s")"
    }

    /// What can be mixed (everything but Remix itself), and how each starts out.
    static let starts: [RemixSlot] = [
        RemixSlot(kind: .kaleidoscope, trigger: .bass, sense: 0.3, stay: 0.6),
        RemixSlot(kind: .liquid, trigger: .breakdown, sense: 0.6, stay: 0.8),
        RemixSlot(kind: .club, trigger: .drop, sense: 0.4, stay: 1),
        RemixSlot(kind: .mosaic, trigger: .buildUp, sense: 0.7, stay: 0.6),
        RemixSlot(kind: .neon, trigger: .highs, sense: 0.5, stay: 0.6),
        RemixSlot(kind: .comic, trigger: .mids, sense: 0.5, stay: 0.4),
        RemixSlot(kind: .glass, trigger: .bass, sense: 0.4, stay: 0.2),
        RemixSlot(kind: .echo, trigger: .mids, sense: 0.4, stay: 0.6),
    ]
}

/// Everything set for Remix.
struct RemixPlan {
    var slots = RemixSlot.starts
    /// 0 off; otherwise the effect unseen the longest also gets a turn every 16 bars at the lowest, every 2 at the highest.
    var timed: Float = 0.5

    var ticked: [EffectKind] { slots.filter(\.on).map(\.kind) }
    var timedBeats: Double? { timed < 0.02 ? nil : Double((16 - 14 * min(1, timed)).rounded()) * 4 }
}

/// Listens to the music and says when Remix should change, and to what.
final class RemixMixer {
    struct Change {
        var kind: EffectKind
        /// Seconds the crossfade takes.
        var fade: Float
        /// What brought it in (nil: the time was up), for the log.
        var trigger: RemixTrigger?
    }

    /// How strongly each trigger is heard right now, 0...1.
    private(set) var signals: [RemixTrigger: Float] = [:]
    private var usual = [Float](repeating: 0, count: 3), peak = [Float](repeating: 0.1, count: 3)
    private var fast: Float = 0, slow: Float = 0
    private var drops: Int?, dropBeat = -1000.0
    private var armed: Set<EffectKind> = []
    private var lastShown: [EffectKind: Double] = [:]
    private var showing: EffectKind?, began = 0.0, beganTime = 0.0, turn = -1.0

    /// At least this long between changes, so they never add up to flicker.
    private static let gap = 0.36

    func reset() {
        showing = nil
        armed = []
        lastShown = [:]
        drops = nil
        dropBeat = -1000
        turn = -1
    }

    private func listen(_ m: MusicFrame) {
        // Starting in the middle of a loud song isn't a drop.
        if drops == nil { usual = [m.bass, m.mids, m.highs]; fast = m.loudness; slow = m.loudness }
        // Hits: how far each range jumps above where it usually sits, against the biggest jumps of the last while.
        for (i, trigger) in [RemixTrigger.bass, .mids, .highs].enumerated() {
            let level = [m.bass, m.mids, m.highs][i], rise = max(0, level - usual[i])
            ease(&usual[i], to: level, up: 0.35, down: 0.35, m.dt)
            peak[i] = max(rise, 0.05, peak[i] * exp(-m.dt / 12))
            signals[trigger] = rise / peak[i]
        }
        ease(&fast, to: m.loudness, up: 0.6, down: 0.6, m.dt)
        ease(&slow, to: m.loudness, up: 8, down: 8, m.dt)
        if let drops, m.drops != drops { dropBeat = m.beat }
        drops = m.drops
        signals[.buildUp] = m.tension
        signals[.drop] = m.beat - dropBeat < 2 ? 1 : min(0.8, max(0, (fast - slow) * 2.5))
        signals[.breakdown] = m.section == .breakdown ? min(1, 0.35 + Float(m.sectionBeats) / 12) : min(0.8, max(0, (slow - fast) * 2.5))
    }

    /// Call once a frame with what's showing. Returns the change to make now, if any.
    func update(_ m: MusicFrame, plan: RemixPlan, current: EffectKind, ready: (EffectKind) -> Bool, reduceMotion: Bool) -> Change? {
        listen(m)
        if showing != current { showing = current; began = m.beat; beganTime = m.time }
        lastShown[current] = m.time
        if turn < 0 { turn = m.beat }
        let slots = plan.slots.filter { $0.on && ($0.kind == current || ready($0.kind)) }
        let on = slots.first { $0.kind == current }
        let stay = max(on?.beats ?? 0, reduceMotion ? 4 : 0)
        let settled = m.time - beganTime >= Self.gap
        let free = settled && m.beat - began >= stay - 0.1
        func age(_ kind: EffectKind) -> Double { lastShown[kind] ?? -1 }

        var called: [RemixSlot] = []
        for slot in slots {
            let strength = signals[slot.trigger] ?? 0, needed = 1 - 0.9 * slot.sense
            if strength < needed * 0.7 { armed.insert(slot.kind) }
            guard slot.sense > 0.01, strength >= needed, armed.contains(slot.kind) else { continue }
            if slot.kind == current { armed.remove(slot.kind); continue }
            // A real drop doesn't wait its turn. A part of the song does; a hit that comes too soon is gone.
            if free || (settled && slot.trigger == .drop && strength >= 1) { called.append(slot) }
            if slot.trigger.isHit { armed.remove(slot.kind) }
        }
        if m.presence > 0.3, let pick = called.min(by: { a, b in
            a.trigger.isHit != b.trigger.isHit ? !a.trigger.isHit : age(a.kind) < age(b.kind)      // the longest unseen
        }) {
            if !pick.trigger.isHit { turn = m.beat }
            // One moment brings in one effect, however many listen for it.
            for slot in slots where slot.kind == pick.kind || (!pick.trigger.isHit && slot.trigger == pick.trigger) { armed.remove(slot.kind) }
            return Change(kind: pick.kind, fade: reduceMotion ? 0.8 : pick.trigger.isHit ? 0.12 : pick.trigger == .drop ? 0.1 : 0.6, trigger: pick.trigger)
        }
        // Unticked while showing, or time for another one's turn (on the bar). Hits don't put that off, or an effect that
        // waits for a rare moment would hardly ever be seen.
        let due = plan.timedBeats.map { m.beat - turn >= $0 - 0.1 && m.beat.truncatingRemainder(dividingBy: 4) < 0.5 } ?? false
        guard on == nil || (due && free), let next = slots.filter({ $0.kind != current }).min(by: { age($0.kind) < age($1.kind) }) else { return nil }
        turn = m.beat
        return Change(kind: next.kind, fade: 0.6, trigger: nil)
    }
}
