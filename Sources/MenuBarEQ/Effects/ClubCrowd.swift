// Part of Barbeat, by Ichiro Ashihara (@IchiroA). MIT License.
import Foundation
import simd

/// The club's floor plan, in meters: x across, y up, z from the back wall to the DJ.
enum ClubRoom {
    static let halfWidth: Float = 9.5, depth: Float = 23, height: Float = 7.5
    static let floorX: ClosedRange<Float> = -6.4...6.4
    static let floorZ: ClosedRange<Float> = 3.2...17
    static let balconyY: Float = 3.3, balconyX: Float = 7.7
    static let djZ: Float = 20.2, stageY: Float = 0.9
}

/// One person: who they are never changes; what they're doing does.
struct Dancer {
    // Who they are.
    let home: SIMD3<Float>
    let height: Float
    let broad: Float
    let quirk: SIMD4<Float>
    /// Who `ClubBodies` draws: its lists of outfits and hairstyles for women and men. And a glow stick.
    let woman: Bool
    let outfit: Int
    let hair: Int
    let glowStick: Bool
    /// What they dance to: bass, mids, highs, the singer.
    let ear: SIMD4<Float>
    /// Early or late on the beat (beats), how big they move, and how much it takes to get them going.
    let lag: Float
    let size: Float
    let shy: Float
    let halfTime: Bool
    let heading: Float
    /// How much they like each move.
    let taste: [Float]
    /// The same for the kinds of recorded dance, and whether they do them left to right.
    let clipTaste: [Float]
    let mirrored: Bool
    let isDJ: Bool
    let role: ClubRole

    // What they're doing.
    var drive: Float = 0
    var move = DanceMove.idle
    /// The recorded dance they're doing instead, if any, and how many beats into it they came in.
    var clip: Int?
    var clipStart: Float = 0
    var lastBeat: Float = 0
    /// Seconds since the last change of move. The body glides over from `carry`, how far it then was from the new move.
    var sinceChange: Float = 10
    var carry = PoseGoal.zero
    var shown = PoseGoal()
    /// How far a build-up has lifted their hands. (The DJ: how free their right hand is.)
    var lift: Float = 0
    /// The beat their backflip starts on, and how far into the Elaine and the possession they are.
    var flipAt = -1000.0
    var elaine: Float = 0
    var haunt: Float = 0
    /// Whole turns they've danced through, so those two don't unwind them.
    var turns: Float = 0
    /// How far into a kiss they are.
    var close: Float = 0
    var slow = false                   // dancing at half time now
    var until: Double = 0              // beat to pick another
    var turning: Float = 0
    var reactAt: Double = .infinity    // time a change in the music reaches them
    var dice: Dice

    var skeleton = Skeleton(PoseGoal(), place: .zero, heading: 0, height: 1.7, broad: 1)
}

/// Everyone in the club. Each person listens, decides and moves on their own.
final class ClubCrowd {
    /// The most people in the crowd, then the extras (see `ClubRole`) after them in `people`.
    static let most = 480, extras = 4 + 8 + 2 + 5 + 6, all = most + extras
    private(set) var people: [Dancer] = []
    /// Who is here right now.
    private(set) var present: [Int] = []
    /// How far up the podiums are, 0...1.
    private(set) var stageUp: Float = 0
    private var bigUntil = -1.0
    /// What each pair on the podiums is dancing.
    private var stageDance: [(clip: Int, start: Float)] = [(0, 0), (0, 0)]
    private var stageNext = 0.0, stageSection = MusicSection.calm
    /// Which couples are kissing, and the beat each may change its mind.
    private var kissing = [Bool](repeating: false, count: ClubRoom.couples.count)
    private var kissNext = [Double](repeating: 0, count: ClubRoom.couples.count)
    /// Who has ended up against the wall. It only changes when the camera cuts, and there are more as the night goes on.
    private var sitting = [Bool](repeating: false, count: 6)
    private var sittingAt = -1000.0, began: Double?, cutsSeen = 0
    private var luck: Dice
    /// For tests: the same night every time, and as late in it as it gets.
    static var seed = Int.random(in: 1...1_000_000)
    static var late = false
    /// Whether the wall camera has anyone to look at (the last two sitters are out of its sight).
    var anyoneSitting: Bool { sitting.prefix(4).contains(true) }
    private var section = MusicSection.calm
    private var drops = 0
    private var dropBeat = -1000.0
    /// How many of `people` are here. (The DJ is always the first.)
    private(set) var count = 0
    private let clips = DanceClip.all
    /// For tests: one person alone on the floor, doing this recording (-1 = the written moves).
    static var solo: Int?
    static var soloPerson = 1
    private static var swapped = false

    init() {
        luck = Dice(Self.seed)
        var dice = Dice(1999)
        people.append(Self.person(at: SIMD3(0, ClubRoom.stageY, ClubRoom.djZ), heading: .pi, dj: true, seed: 0))
        // Good spacing at any crowd size: each newcomer takes the roomiest of a few spots, with friends in pairs.
        // (The couples keep a little room to themselves.)
        var spots: [SIMD2<Float>] = ClubRoom.couples.flatMap { [$0, $0 + SIMD2(0.35, 0), $0 - SIMD2(0.35, 0)] }
        while people.count < Self.most {
            if people.count % 9 == 8 {
                let side: Float = dice.chance(0.5) ? 1 : -1
                let z = dice.next(4...17)
                people.append(Self.person(at: SIMD3(side * dice.next(7.95...8.25), ClubRoom.balconyY, z),
                                          heading: -side * 1.25 + dice.next(-0.4...0.4), dj: false, seed: people.count))
                continue
            }
            var best = SIMD2<Float>(), room: Float = -1
            for _ in 0..<14 {
                let p = SIMD2(dice.next(ClubRoom.floorX), dice.next(ClubRoom.floorZ))
                // A little fuller near the DJ.
                let near = spots.map { simd_distance_squared($0, p) }.min() ?? 9
                let score = near * (0.75 + 0.35 * (p.y - 3) / 14)
                if score > room { room = score; best = p }
            }
            spots.append(best)
            let pair = dice.chance(0.16)
            people.append(Self.person(at: SIMD3(best.x, 0, best.y),
                                      heading: pair ? (dice.chance(0.5) ? 1.4 : -1.4) + dice.next(-0.3...0.3) : dice.next(-0.45...0.45),
                                      dj: false, seed: people.count))
        }
        addExtras()
    }

    private func addExtras() {
        func add(_ role: ClubRole, _ at: SIMD3<Float>, _ heading: Float, woman: Bool, outfit: Int, hair: Int, height: Float) {
            people.append(Self.person(at: at, heading: heading, dj: false, seed: people.count + 31, role: role, look: (woman, outfit, hair, height)))
        }
        for (i, x) in ClubRoom.podiums.enumerated() {
            let inner = i == 1 || i == 2
            add(.stage(i), SIMD3(x, 0, ClubRoom.podiumZ), .pi, woman: inner, outfit: inner ? 5 : 3, hair: inner ? 4 : 1, height: inner ? 1.70 : 1.84)
        }
        for (i, c) in ClubRoom.couples.enumerated() {
            let a = 0.7 + Float(i) * 1.9
            let both: [(Bool, Int, Int)] = [[(false, 1, 2), (true, 1, 3)], [(false, 4, 1), (true, 2, 0)], [(true, 0, 1), (true, 3, 4)], [(false, 2, 3), (false, 3, 2)]][i]
            for (j, who) in both.enumerated() {
                add(.couple(i, lead: j == 0), SIMD3(c.x, 0, c.y), a + (j == 0 ? 0 : .pi), woman: who.0, outfit: who.1, hair: who.2,
                    height: j == 0 ? 1.76 : 1.69)
            }
        }
        let bar = ClubRoom.barX, z = ClubRoom.barZ.lowerBound
        add(.bartender(shaking: true), SIMD3(bar - 0.62, 0, z + 1.35), .pi / 2, woman: true, outfit: 1, hair: 4, height: 1.72)
        add(.bartender(shaking: false), SIMD3(bar - 0.62, 0, z + 3.2), .pi / 2, woman: false, outfit: 2, hair: 2, height: 1.80)
        add(.guest(.waiting), SIMD3(bar + 0.60, 0, z + 0.55), -.pi / 2, woman: false, outfit: 1, hair: 3, height: 1.74)
        add(.guest(.chatting), SIMD3(bar + 0.66, 0, z + 1.55), -.pi / 2 + 1.1, woman: true, outfit: 4, hair: 3, height: 1.68)
        add(.guest(.chatting), SIMD3(bar + 0.66, 0, z + 2.25), -.pi / 2 - 1.1, woman: true, outfit: 3, hair: 0, height: 1.66)
        add(.guest(.asleep), SIMD3(bar + 0.70, 0, z + 3.15), -.pi / 2, woman: false, outfit: 4, hair: 1, height: 1.78)
        add(.guest(.watching), SIMD3(bar + 0.42, 0, z + 4.0), .pi / 2, woman: false, outfit: 0, hair: 0, height: 1.83)
        let wall: Float = 9.38
        add(.sitter(.slumped), SIMD3(wall, 0, 11.35), -.pi / 2, woman: true, outfit: 2, hair: 3, height: 1.67)
        add(.sitter(.friend), SIMD3(wall, 0, 10.85), -.pi / 2, woman: true, outfit: 0, hair: 1, height: 1.69)
        add(.sitter(.passedOut), SIMD3(wall, 0, 12.55), -.pi / 2, woman: false, outfit: 1, hair: 2, height: 1.80)
        add(.sitter(.stillDancing), SIMD3(wall, 0, 13.75), -.pi / 2, woman: false, outfit: 3, hair: 0, height: 1.76)
        add(.sitter(.slumped), SIMD3(wall, 0, 7.4), -.pi / 2, woman: false, outfit: 2, hair: 4, height: 1.75)
        add(.sitter(.passedOut), SIMD3(-wall, 0, 7.2), .pi / 2, woman: true, outfit: 1, hair: 2, height: 1.66)
    }

    /// The podiums, the couples and the people by the wall: who is out, and what they're up to.
    private func direct(_ m: MusicFrame, stage: StageDancers, cuts: Int) {
        // Podiums: up from the build-up, through the drop, and for a while after.
        if m.section == .buildUp || m.section == .drop { bigUntil = m.time + 25 }
        let up = stage == .always || (stage == .big && m.time < bigUntil)
        stageUp = min(1, max(0, stageUp + (up ? m.dt : -m.dt) / 2.6))
        if !clips.isEmpty, m.beat >= stageNext || m.section != stageSection {
            stageSection = m.section
            stageNext = (m.beat / 4).rounded(.down) * 4 + 16
            let kinds: [DanceClip.Kind] = m.section == .breakdown || m.section == .calm ? [.low, .medium] : [.high, .freestyle, .medium]
            for i in 0..<2 {
                let choices = clips.indices.filter { kinds.contains(clips[$0].kind) && $0 != stageDance[i].clip }
                guard !choices.isEmpty else { continue }
                stageDance[i] = (choices[Int(luck.next() * Float(choices.count) * 0.999)], (luck.next() * 4).rounded(.down) * 4)
            }
        }
        for i in kissing.indices where m.beat >= kissNext[i] {
            kissing[i] = luck.chance(m.section == .breakdown ? 0.85 : 0.55)
            kissNext[i] = m.beat + Double([24, 32, 48, 64][Int(luck.next() * 3.99)])
        }
        let start = began ?? m.time
        began = start
        if cuts != cutsSeen || sittingAt < 0 {
            cutsSeen = cuts
            if m.time - sittingAt > 100 || sittingAt < 0 {
                sittingAt = m.time
                // The first hour has its casualties too.
                let odds: Float = Self.late ? 1 : 0.35 + 0.5 * min(1, Float((m.time - start) / 1800))
                for i in sitting.indices { sitting[i] = luck.chance(odds) }
                sitting[1] = sitting[0]          // nobody pats the wall
            }
        }
    }

    private static func person(at home: SIMD3<Float>, heading: Float, dj: Bool, seed: Int, role: ClubRole = .crowd,
                               look: (woman: Bool, outfit: Int, hair: Int, height: Float)? = nil) -> Dancer {
        var d = Dice(seed &* 7919 &+ 17)
        let woman = look?.woman ?? (!dj && d.chance(0.5))
        let balcony = home.y > 2
        return Dancer(home: home, height: look?.height ?? (woman ? d.next(1.55...1.76) : d.next(1.66...1.92)), broad: look == nil ? d.next(0.94...1.08) : 1,
                      quirk: SIMD4(d.next(), d.next(), d.next(), d.next()), woman: woman,
                      outfit: look?.outfit ?? (dj ? 2 : [0, 0, 1, 1, 1, 2, 2, 2, 3, 3, 3, 4, 5, 5][Int(d.next() * 13.99)]), hair: look?.hair ?? (dj ? 1 : Int(d.next() * 4.99)),
                      glowStick: !dj && role == .crowd && d.chance(0.12),
                      ear: SIMD4(d.next(0.4...1.3), d.next(0.1...0.8), d.next(0...0.7), d.next(0...0.8)),
                      lag: d.next(-0.05...0.09), size: d.next(0.6...1.15) * (balcony ? 0.75 : 1), shy: dj ? 0.05 : d.next(0.02...0.5) + (balcony ? 0.12 : 0),
                      halfTime: d.chance(0.2), heading: heading,
                      taste: DanceMove.allCases.map { _ in pow(d.next(), 1.6) + 0.05 },
                      clipTaste: DanceClip.Kind.allCases.map { _ in pow(d.next(), 1.3) + 0.15 }, mirrored: d.chance(0.5), isDJ: dj, role: role, dice: d)
    }

    /// Moves everyone on by one frame. `crowd`: how full it is, 0...1. `held`: the buttons someone is pressing. `eye`: where the camera is.
    /// `cuts`: the camera's so far.
    func update(_ music: MusicFrame, crowd: Float, stage: StageDancers = .off, held: Set<ClubHold> = [], eye: SIMD3<Float> = SIMD3(0, 1.8, 1), cuts: Int = 0,
                wall: Bool = false, reduceMotion: Bool) {
        count = 24 + Int((Float(Self.most - 24) * min(1, max(0, crowd))).rounded())
        let sectionChanged = music.section != section || music.drops != drops
        let dropped = music.drops != drops
        section = music.section
        drops = music.drops
        if dropped { dropBeat = music.beat }
        if Self.solo != nil {
            if !Self.swapped { Self.swapped = true; people.swapAt(1, Self.soloPerson) }
            count = 2
        }
        let bands = SIMD4(music.bass, music.mids, music.highs, music.voice)
        let calm: Float = reduceMotion ? 0.45 : 1
        present = Array(0..<count)
        if Self.solo == nil {
            direct(music, stage: stage, cuts: cuts)
            if wall, !anyoneSitting { sitting[2] = true }     // (someone chose that camera)
            for i in Self.most..<people.count {
                switch people[i].role {
                case .stage where stageUp <= 0: continue
                case .sitter where !sitting[i - (people.count - sitting.count)]: continue
                default: present.append(i)
                }
            }
        }
        handsUp = held.contains(.hands)
        follow(held, music)
        for i in present {
            // A change in the music doesn't reach everyone at once.
            if sectionChanged { people[i].reactAt = music.time + Double(people[i].dice.next(0...(dropped ? 0.35 : 1.6))) }
            step(&people[i], music, bands, calm)
            if people[i].haunt > 0.001 { stare(&people[i], at: eye) }
        }
    }

    private var handsUp = false
    private var buttons: Set<ClubHold> = []
    /// The beat the latest wave of backflips starts on, and the beats the two dances end on.
    private var flipStart = -1000.0, elaineUntil = -1000.0, hauntedUntil = -1000.0
    private var elaineOn = false
    /// Everyone is possessed.
    private(set) var haunted = false

    /// The dance buttons. A tap is good for two bars; holding goes on for as long as you like.
    private func follow(_ held: Set<ClubHold>, _ m: MusicFrame) {
        let pressed = held.subtracting(buttons)
        buttons = held
        if pressed.contains(.elaine) { elaineUntil = m.beat + 8; hauntedUntil = -1000 }
        if pressed.contains(.possessed) { hauntedUntil = m.beat + 8; elaineUntil = -1000 }
        if held.contains(.elaine) { elaineUntil = max(elaineUntil, m.beat + 0.5) }
        if held.contains(.possessed) { hauntedUntil = max(hauntedUntil, m.beat + 0.5) }
        elaineOn = m.beat < elaineUntil
        haunted = m.beat < hauntedUntil
        if pressed.contains(.flip) || (held.contains(.flip) && m.beat >= flipStart + 4) { flipStart = m.beat.rounded(.up) }
    }

    /// Their head comes round to the camera, wherever it is and whichever way they're standing.
    private func stare(_ p: inout Dancer, at eye: SIMD3<Float>) {
        let to = simd_normalize(eye - p.skeleton.head), face = p.skeleton.face
        let from = atan2(face.x, face.z), yaw = from + remainder(atan2(to.x, to.z) - from, 2 * .pi) * p.haunt
        let y = min(0.85, max(-0.85, face.y + (to.y - face.y) * p.haunt)), flat = (1 - y * y).squareRoot()
        p.skeleton.face = SIMD3(sin(yaw) * flat, y, cos(yaw) * flat)
    }

    private func step(_ p: inout Dancer, _ m: MusicFrame, _ bands: SIMD4<Float>, _ calm: Float) {
        let reduceMotion = calm < 1
        // How moved they are: what they hear of what they like, against how shy they are.
        let heard = simd_dot(bands, p.ear) / max(0.5, p.ear.x + p.ear.y + p.ear.z + (m.voice > 0.05 ? p.ear.w : 0))
        let wants = max(0, (0.45 * heard + 0.75 * m.energy) * 1.25 - p.shy * (1 - 0.7 * m.energy)) * m.presence
        ease(&p.drive, to: min(1.25, wants), up: 0.35, down: 0.9, m.dt)

        var onStage = false
        if case .stage(let i) = p.role { stepStage(&p, i); onStage = true }
        let react = m.time >= p.reactAt
        if react || m.beat >= p.until {
            p.reactAt = .infinity
            choose(&p, m, reacting: react)
        }

        // Their own beat: a touch early or late, never quite the same twice.
        let wobble = 0.018 * Float(sin(m.time * 0.6 + Double(p.quirk.x) * 40))
        var beat = Float((m.beat + 4096).truncatingRemainder(dividingBy: 4096)) + (onStage ? 0 : p.lag + wobble)     // (the podiums dance in step)
        // The recordings are at 120 BPM: fine up to about 160, then every other beat.
        let slow = p.clip == nil ? p.halfTime && m.section != .drop : m.bpm > 162
        if slow { beat /= 2 }
        let size = min(1.3, (0.35 + 0.85 * p.drive) * p.size) * calm * (p.drive > 0.02 ? 1 : 0.4)
        var goal: PoseGoal
        let posed = p.role.goal(beat: beat, m, quirk: p.quirk, hands: p.lift * p.lift * (3 - 2 * p.lift), calm: calm)
        if let posed {
            goal = posed
        } else if let clip = p.clip {
            goal = clips[clip].goal(at: beat + p.clipStart)
            if p.mirrored { goal = goal.mirrored }
            if reduceMotion { goal = .mix(PoseGoal(), goal, 0.4) }
            if beat < p.lastBeat - 100 { p.sinceChange = 0 }     // the beat count started over
        } else {
            goal = p.move.goal(beat: beat, size: size, quirk: p.quirk)
        }
        p.lastBeat = beat
        if slow != p.slow { p.slow = slow; p.sinceChange = 0 }
        if p.sinceChange == 0 {
            p.carry = p.shown - goal
            p.carry.turn = remainder(p.carry.turn, 2 * .pi)
        }
        p.sinceChange += m.dt
        let glide = min(1, p.sinceChange / 0.7)
        if glide < 1 { goal = goal + p.carry * (1 - glide * glide * glide * (glide * (glide * 6 - 15) + 10)) }
        p.shown = goal
        // A build-up lifts the hands, one person after another.
        var raise: Float = p.isDJ ? (m.section == .drop ? 1 : 0) : min(1, max(0, (m.tension - p.shy * 1.1 - 0.15) * 2.2)) * 0.9
        if posed != nil { raise = m.section == .drop && m.beat < dropBeat + 6 ? 1 : 0 }
        // Hands up! One after another, but nobody takes long.
        if handsUp { raise = 1 }
        ease(&p.lift, to: raise, up: handsUp ? 0.08 + 0.22 * p.quirk.z : 0.3, down: 0.3 + 0.5 * p.quirk.x, m.dt)
        let lift = p.lift * p.lift * (3 - 2 * p.lift)
        if lift > 0.001, !p.isDJ, posed == nil {
            let up = DanceMove.handsUp.goal(beat: beat, size: 0.5 + 0.5 * max(m.tension, handsUp ? 1 : 0), quirk: p.quirk)
            if p.clip == nil { goal = .mix(goal, up, lift) } else {
                // Only the arms go up: the rest keeps dancing.
                let all = PoseGoal.mix(goal, up, lift), off = (goal.hips - PoseGoal().hips) * lift
                goal.handL = all.handL + off; goal.handR = all.handR + off
                goal.elbowL = all.elbowL; goal.elbowR = all.elbowR
            }
        }
        if p.isDJ {
            // Hands on the decks, one up for the big moments.
            goal.handL = SIMD3(-0.16 + 0.02 * sin(beat * 1.1), 0.60, 0.24)
            let deck = SIMD3<Float>(0.15 + 0.03 * sin(beat * 0.7), 0.60 + 0.01 * sin(beat * .pi), 0.24)
            goal.handR = simd_mix(deck, goal.handR, SIMD3(repeating: lift))
            goal.footL.y = 0.042; goal.footR.y = 0.042
            goal.jump = 0
        }
        // The dance buttons.
        ease(&p.elaine, to: elaineOn ? 1 : 0, up: 0.10 + 0.25 * p.quirk.z, down: 0.25, m.dt)
        ease(&p.haunt, to: haunted ? 1 : 0, up: 0.07 + 0.10 * p.quirk.z, down: 0.25, m.dt)
        if posed != nil { settle(&p, goal); return }
        if max(p.elaine, p.haunt) < 0.001 || max(p.elaine, p.haunt) > 0.999 { p.turns = (goal.turn / (2 * .pi)).rounded() * 2 * .pi }
        for (much, pose) in [(p.elaine, PartyTrick.elaine), (p.haunt, .possessed)] where much > 0.001 {
            var trick = pose.goal(beat: Float((m.beat + 4096).truncatingRemainder(dividingBy: 4096)), time: Float(m.time.truncatingRemainder(dividingBy: 1000)),
                                  quirk: p.quirk, calm: calm)
            trick.turn += p.turns
            goal = .mix(goal, trick, much)
        }
        let flip = backflip(&p, &goal, m, reduceMotion)
        if case .couple(let i, let lead) = p.role { stepCouple(&p, i, lead, goal, flip, m); return }
        if onStage {
            goal.footL.y = max(0.04, goal.footL.y); goal.footR.y = max(0.04, goal.footR.y)
            settle(&p, goal, flip); return
        }
        if p.home.y > 2, flip == 0 { goal.jump *= 0.3 }
        goal.jump = max(0, goal.jump)
        goal.footL.y = max(0.04, goal.footL.y); goal.footR.y = max(0.04, goal.footR.y)

        // They drift about a little and look around, now and then turning to someone.
        let t = Float(m.time)
        let drift = SIMD3(sin(t * 0.13 + p.quirk.x * 20), 0, sin(t * 0.11 + p.quirk.y * 20)) * (p.isDJ || p.home.y > 2 ? 0.08 : 0.22)
        let look = 0.22 * sin(t * 0.21 + p.quirk.z * 20) + 0.12 * sin(t * 0.47 + p.quirk.w * 20)
        goal.head.x += 0.012 * sin(t * 0.8 + p.quirk.y * 9)
        ease(&p.turning, to: m.section == .drop || m.tension > 0.4 ? 0 : 1, up: 1.5, down: 0.8, m.dt)
        let heading = p.isDJ ? p.heading + look * 0.4 : p.home.y > 2 ? p.heading + look : p.heading * p.turning + look
        if Self.solo != nil, !p.isDJ {
            p.skeleton = Skeleton(goal, place: SIMD3(0, 0, 9), heading: .pi, height: p.height, broad: p.broad, flip: flip, after: p.skeleton)
            return
        }
        p.skeleton = Skeleton(goal, place: p.home + drift, heading: heading, height: p.height, broad: p.broad, flip: flip, after: p.skeleton)
    }

    /// One backflip, landing two beats after it starts. It runs through the room from the DJ to the back like a wave.
    /// Returns how far round they are.
    private func backflip(_ p: inout Dancer, _ goal: inout PoseGoal, _ m: MusicFrame, _ reduceMotion: Bool) -> Float {
        let speed: Double = m.bpm > 150 ? 0.5 : 1           // (half time, or nobody would leave the ground)
        let mine = flipStart + Double(((17 - min(17, max(3, p.home.z))) / 14 * 4).rounded()) / 2
        if mine != p.flipAt, m.beat < mine + 0.1, (m.beat - p.flipAt) * speed > Double(PartyTrick.flipBeats), p.close < 0.3 { p.flipAt = mine }
        let x = Float((m.beat - p.flipAt) * speed)
        guard x >= 0, x < PartyTrick.flipBeats else { return 0 }
        let (pose, much, round) = PartyTrick.backflip(x, quirk: p.quirk)
        var trick = pose
        trick.turn = goal.turn
        if reduceMotion { trick.jump *= 0.25 }
        goal = .mix(goal, trick, much)
        return reduceMotion ? 0 : round
    }

    private func settle(_ p: inout Dancer, _ goal: PoseGoal, _ flip: Float = 0) {
        var at = p.home
        if case .stage = p.role {
            let up = stageUp * stageUp * (3 - 2 * stageUp)
            at.y = ClubRoom.podiumDown + (ClubRoom.podiumUp - ClubRoom.podiumDown) * up
        }
        p.skeleton = Skeleton(goal, place: at, heading: p.heading, height: p.height, broad: p.broad, flip: flip, after: p.skeleton)
    }

    /// The pair's dance, one of them in a mirror.
    private func stepStage(_ p: inout Dancer, _ i: Int) {
        p.drive = max(p.drive, section == .breakdown || section == .calm ? 0.35 : 0.95)
        p.until = .infinity
        p.reactAt = .infinity
        guard !clips.isEmpty else { p.until = 0; return }      // (the written moves then)
        let dance = stageDance[i == 1 || i == 2 ? 0 : 1]
        if p.clip != dance.clip || p.clipStart != dance.start { p.clip = dance.clip; p.clipStart = dance.start; p.sinceChange = 0 }
    }

    /// Two people who dance facing each other, and then don't.
    private func stepCouple(_ p: inout Dancer, _ i: Int, _ lead: Bool, _ dance: PoseGoal, _ flip: Float, _ m: MusicFrame) {
        p.close = min(1, max(0, p.close + (kissing[i] ? m.dt : -m.dt) / 1.6))
        let k = p.close * p.close * (3 - 2 * p.close), t = Float(m.time)
        // The recorded dances turn; while kissing they stay face to face.
        var goal = ClubRole.kiss(dance, lead: lead, k, time: t, quirk: Float(i) * 0.3)
        goal.turn = remainder(dance.turn, 2 * .pi) * (1 - k)
        goal.jump *= 1 - k
        goal.footL.y = max(0.04, goal.footL.y); goal.footR.y = max(0.04, goal.footR.y)
        let turning = p.heading + 0.12 * sin(t * 0.23 + Float(i) * 2)
        let apart: Float = 0.46 + (0.190 - 0.46) * k
        let at = p.home - SIMD3(sin(turning), 0, cos(turning)) * apart
        p.skeleton = Skeleton(goal, place: at, heading: turning, height: p.height, broad: p.broad, flip: flip, after: p.skeleton)
    }

    /// Picks the next move: what suits the music, times what they like, times luck.
    private func choose(_ p: inout Dancer, _ m: MusicFrame, reacting: Bool) {
        let e = m.section == .drop ? max(0.8, p.drive) : m.section == .breakdown ? min(0.2, p.drive * 0.4) : p.drive
        defer {
            // Stay with it for two to eight bars.
            p.until = (m.beat / 4).rounded(.up) * 4 + Double([8, 8, 16, 16, 32][Int(p.dice.next() * 4.99)])
        }
        let quiet = max(0, 1 - e / 0.4), big = min(1, max(0, (e - 0.5) / 0.35)), mid = max(0, 1 - quiet - big)
        if !p.isDJ, !clips.isEmpty, Self.solo != -1 {
            let weights = clips.indices.map { i -> Float in
                let k = clips[i].kind
                return simd_dot(k.fits, SIMD3(quiet, mid, big)) * p.clipTaste[k.rawValue] / Float(clips.filter { $0.kind == k }.count).squareRoot() * (i == p.clip ? 0.3 : 1)
            }
            var pick = p.dice.next() * weights.reduce(0, +), chosen = 0
            for (i, w) in weights.enumerated() where w > 0 { pick -= w; chosen = i; if pick <= 0 { break } }
            if let solo = Self.solo { chosen = min(solo, clips.count - 1) }
            // Friends doing the same dance are never in the same place in it.
            if chosen != p.clip {
                p.clip = chosen
                p.clipStart = (p.dice.next() * clips[chosen].beats).rounded(.down)
                p.sinceChange = 0
            }
            return
        }
        var total: Float = 0
        var weights = [Float](repeating: 0, count: DanceMove.allCases.count)
        for (i, move) in DanceMove.allCases.enumerated() {
            var w = simd_dot(move.fits, SIMD3(quiet, mid, big)) * p.taste[i]
            if move == .idle, p.drive > 0.08 { w = 0 }
            if move == p.move { w *= 0.4 }
            if p.isDJ, ![.idle, .nod, .bounce, .groove, .fistPump].contains(move) { w = 0 }
            weights[i] = w
            total += w
        }
        var pick = p.dice.next() * total
        var chosen = DanceMove.nod
        if p.drive < 0.03 { chosen = .idle } else {
            for (i, w) in weights.enumerated() where w > 0 { pick -= w; chosen = DanceMove(rawValue: i) ?? .nod; if pick <= 0 { break } }
        }
        if chosen != p.move {
            p.move = chosen
            p.sinceChange = 0
        }
    }
}
