// Part of Barbeat, by Ichiro Ashihara (@IchiroA). MIT License.
import Foundation
import simd

/// A spotlight as the shaders see it.
struct ClubSpot {
    /// Position, and brightness in w.
    var position = SIMD4<Float>()
    /// Direction, and the cosine of the beam's half angle in w.
    var direction = SIMD4<Float>(0, -1, 0, 0.99)
    /// Color, and how long the visible beam is in w (0: no visible beam).
    var color = SIMD4<Float>()
}

/// A glowing line: a laser, a tube on the wall, a glow stick.
struct ClubLine {
    /// Ends, with the half-width at each in w.
    var a = SIMD4<Float>()
    var b = SIMD4<Float>()
    var color = SIMD4<Float>()
}

/// Things you can fire by hand for as long as a button is down. (The dances last at least two bars, and a backflip is
/// always finished.)
enum ClubHold: String, CaseIterable, Identifiable {
    case co2, laser, haze, hands, flip, elaine, possessed
    var id: String { rawValue }
}

/// A round bounce mirror as the shaders see it.
struct ClubMirror {
    /// Position, and radius in w.
    var center = SIMD4<Float>()
    var normal = SIMD4<Float>(0, 0, 1, 0)
    /// The laser light landing on it.
    var color = SIMD4<Float>()
}

/// One point on the far edge of a solid sheet of laser light.
struct ClubSheetPoint {
    var from = SIMD4<Float>()
    /// Where it ends.
    var to = SIMD4<Float>()
    var color = SIMD4<Float>()
}

/// The lighting desk: moving heads on the ceiling and the columns, washes behind the DJ, strobes, lasers, wall tubes
/// and CO2 jets, run by the music. The special things stay special: strobes, lasers and CO2 are mostly off.
/// Heads have motors: they glide to where they're told at a real fixture's speed instead of jumping.
final class ClubLights {
    /// The first `ceiling` heads hang from the trusses; the rest are on the columns, two on each, pointing across the room.
    static let ceiling = 12, heads = 24, washes = 4, strobes = 2
    /// The lamps over the bar and along the far wall.
    static let lamps = 2
    /// One white light high behind the DJ, then heads on the stage floor around the booth, pointing up and out.
    static let backlight = heads + washes + strobes + lamps, floor = 10
    /// Follow spots from the front truss, one for each podium.
    static let follow = backlight + 1, follows = 4
    /// The spots that light people and walls. (The floor heads' beams only show in the haze.)
    static let litCount = follow + follows
    static let spotCount = litCount + floor
    /// Every spot with a body and a visible beam.
    static let fixtures = Array(0..<heads) + Array(backlight..<spotCount)

    /// What the heads do together. Each is a rule for where head `i` points and how bright it is.
    enum Look: CaseIterable {
        case sweep, fan, cross, circle, chase, gather, sky
    }
    /// What the heads on the columns do.
    enum SideLook: CaseIterable {
        case straight, scissor, wave, snap, gather, sky
    }
    /// What the heads on the stage floor do.
    enum FloorLook: String, CaseIterable {
        case off, burst, pillars, wave, scissor, gather
    }
    /// What the LED wall shows: the spectrum, a swirl, a tunnel, arrows running outward, or ribbons.
    enum WallLook: Int, CaseIterable {
        case bars, swirl, tunnel, arrows, ribbons
    }
    /// How the colors are used: both, the whole room in one, one with the columns and floor in white,
    /// or one overhead against another from the sides and the floor.
    enum Scheme { case both, one, oneAndWhite, bold }
    /// What the lasers draw. The music picks: heavy bass, fast hi-hats, a lead line, a voice (or a breakdown), a build-up,
    /// a fast full beat. `roll`, `sheet` and `sweep` are solid sheets of light, the others are beams; `corners` comes
    /// down over the crowd from high on both sides.
    enum LaserLook: String, CaseIterable {
        case punch, chop, roll, sheet, gather, sweep, corners
    }
    /// What the two side lasers do, one on each balcony rail, firing at each other: straight fans, scissoring blades,
    /// a net woven over the crowd, or two cones that make a turning tunnel.
    enum CrossfireLook: String, CaseIterable {
        case duel, scissor, web, cone
    }
    enum LaserColors: CaseIterable {
        /// The show's two colors; a red, a green and a blue projector; every color along the fan; all green, like it's 1999.
        case show, rgb, rainbow, green
    }

    private(set) var spots = [ClubSpot](repeating: ClubSpot(), count: ClubLights.spotCount)
    private(set) var lines: [ClubLine] = []
    /// Solid sheets: `sheetPoints` points each, side by side.
    static let sheetPoints = 64, mostSheets = 3
    private(set) var sheets: [ClubSheetPoint] = []
    /// The two colors in use (they change every few bars).
    private(set) var colorA = SIMD3<Float>(0, 0.9, 1), colorB = SIMD3<Float>(1, 0.2, 0.75)
    /// How lit the haze is overall.
    private(set) var hazeColor = SIMD3<Float>()
    private(set) var look = Look.sweep
    private(set) var sideLook = SideLook.straight
    private(set) var floorLook = FloorLook.off
    private(set) var wallLook = WallLook.bars
    private(set) var scheme = Scheme.both
    private var white: Float = 0
    /// Lasers are on in this phrase.
    private(set) var lasersOn = false
    /// Seconds since the CO2 last went off (large: never), and how many times it has.
    private(set) var co2Age: Float = 1000
    private(set) var co2Count = 0
    /// CO2 puffs in the air, for the shader: age in seconds, which jet, and a random seed.
    static let jets = 6, mostPuffs = 6 * 160
    private(set) var puffs: [SIMD4<Float>] = []
    private var puffsOwed: Float = 0
    private var puffSeed: Float = 0
    /// How far the haze machine has filled the room: 1 after a second or two of holding the button; clears slowly.
    private(set) var extraHaze: Float = 0
    private var laserHeld = false

    /// The side lasers: the right one (the left one is its mirror image), and whether they're on in this phrase.
    static let crossfire = SIMD3<Float>(7.55, 3.75, 12.5)
    private(set) var crossfireOn = false
    private(set) var crossfireLook = CrossfireLook.duel
    private(set) var crossfireLevel: Float = 0
    private var crossfireScore: Float = 0, crossfireUsed: Float = -1, crossfireShare: Float = 0
    /// Its own dice, so the rest of the show is the same with or without it.
    private var crossDice = Dice(1138)

    /// Where the bounce mirrors hang: balcony rails, trusses and column tops. The slider puts them up in this order.
    static let mirrorSpots: [SIMD3<Float>] = [
        SIMD3(-7.5, 3.6, 14.4), SIMD3(7.5, 3.6, 8.4), SIMD3(0, 6.55, 10.5), SIMD3(-7.5, 5.9, 9.5), SIMD3(7.5, 5.9, 15.5), SIMD3(-7.5, 3.6, 5.6),
        SIMD3(7.5, 3.6, 16.6), SIMD3(-3.6, 6.55, 15.5), SIMD3(3.6, 6.55, 5.5), SIMD3(7.5, 3.6, 5.6), SIMD3(-7.5, 3.6, 16.6), SIMD3(7.5, 5.9, 9.5),
        SIMD3(-7.5, 5.9, 15.5), SIMD3(-3.6, 6.55, 5.5), SIMD3(3.6, 6.55, 15.5), SIMD3(7.5, 3.6, 14.4), SIMD3(-7.5, 3.6, 8.4), SIMD3(7.5, 5.9, 3.5),
        SIMD3(-7.5, 5.9, 3.5), SIMD3(3.6, 6.55, 10.5), SIMD3(-3.6, 6.55, 10.5), SIMD3(-7.5, 3.6, 2.6), SIMD3(7.5, 3.6, 2.6), SIMD3(0, 6.55, 15.5),
    ]
    private(set) var mirrors: [ClubMirror] = []
    private var mirrorAim = ClubLights.mirrorSpots.map { simd_normalize(SIMD3<Float>(0, 2.5, 10.5) - $0) }

    /// How far the possession has taken the room: the lights sink to a deep red.
    private(set) var dread: Float = 0

    private var pan = [Float](repeating: 0, count: ClubLights.spotCount)
    private var tilt = [Float](repeating: 0.4, count: ClubLights.spotCount)
    private var dim = [Float](repeating: 0, count: ClubLights.spotCount)
    private var dice = Dice(42)
    private var phrase = -1
    private var section = MusicSection.calm
    private var drops = 0
    private var colorStep = 0
    private var laserLevel: Float = 0
    private(set) var laserLook = LaserLook.punch
    private var laserColors = LaserColors.show
    /// How much this phrase deserves lasers, the slider when that was decided, and how much of the last two minutes had them.
    private var laserScore: Float = 0
    private var laserUsed: Float = -1
    private var laserShare: Float = 0
    /// Bass, mids, highs and voice over a few seconds, and over the last minute.
    private var recent = SIMD4<Float>(repeating: 0)
    private var usual = SIMD4<Float>(0.4, 0.4, 0.4, 0.2)
    /// 1 on a kick, fading; and the melody's loudness, smoothed.
    private var kick: Float = 0
    private var melody: Float = 0
    /// For tests: hears about every phrase.
    static var log: ((String) -> Void)?
    /// Which heads lead (0 ceiling, 1 columns, 2 all of them) and how bright each group is.
    private var lead = 2
    private var groups = SIMD2<Float>(1, 1)
    /// Set by a drop, until the phrase it starts is over.
    private var freshDrop = false
    /// Beat the current drop hit.
    private var dropBeat = -1000.0
    /// When the song was last building up or broken down.
    private var lastTension = -1000.0
    private var co2At = -1000.0
    private var strobe: Float = 0

    static func position(_ i: Int) -> SIMD3<Float> {
        if i < ceiling { return SIMD3((Float(i % 4) - 1.5) * 3.6, 6.6, [5.5, 10.5, 15.5][i / 4]) }
        if i == backlight { return SIMD3(0, 7.2, 22.5) }
        if i >= follow, i < litCount { return SIMD3(ClubRoom.podiums[i - follow] * 0.8, 6.6, 15.5) }
        if i > backlight { return SIMD3((Float(i - litCount) - Float(floor - 1) / 2) * 0.94, 1.12, 22.1) }
        let j = i - ceiling
        return SIMD3(j % 2 == 0 ? -7.45 : 7.45, j < 6 ? 2.75 : 5.1, 3.5 + Float(j / 2 % 3) * 6)
    }

    /// `lasers` and `co2` are how often those get used, 0 (never) to 1.
    /// `held` is what someone is firing by hand; it comes on top of what the music does.
    /// `side` is how often the side lasers are on, `mirrors` how many of the bounce mirrors are up (0...1).
    func update(_ m: MusicFrame, lasers laserUse: Float, side: Float = 0, mirrors mirrorUse: Float = 0, co2 co2Use: Float, held: Set<ClubHold> = [],
                stage: Float = 0, haunted: Bool = false, reduceMotion: Bool) {
        // A new look every 4 bars, and at every turn in the song.
        let now = Int((m.beat / 16).rounded(.down))
        if now != phrase || m.section != section || m.drops != drops {
            let turned = m.section != section || m.drops != drops
            let dropped = m.drops != drops
            if dropped { dropBeat = m.beat; fireCO2(m, use: co2Use) }
            freshDrop = dropped
            phrase = now; section = m.section; drops = m.drops
            let choices: [Look]
            switch section {
            case .calm: choices = [.sky]
            case .groove: choices = [.sweep, .cross, .circle, .chase]
            case .buildUp: choices = [.gather]
            case .drop: choices = [.fan, .chase, .cross, .circle]
            case .breakdown: choices = [.sky, .sweep]
            }
            look = choices[Int(dice.next() * Float(choices.count) * 0.999)]
            let sides: [SideLook]
            switch section {
            case .calm: sides = [.sky]
            case .groove: sides = [.straight, .scissor, .wave, .snap]
            case .buildUp: sides = [.gather]
            case .drop: sides = [.straight, .scissor, .wave, .snap]
            case .breakdown: sides = [.sky, .wave]
            }
            sideLook = sides[Int(dice.next() * Float(sides.count) * 0.999)]
            lead = section == .drop || section == .buildUp ? 2 : Int(dice.next() * 1.999)
            // The floor heads are for the big moments, and now and then in a groove.
            let floors: [FloorLook]
            switch section {
            case .calm, .breakdown: floors = [.off]
            case .groove: floors = [.off, .off, .off, .pillars, .wave, .scissor]
            case .buildUp: floors = [.gather]
            case .drop: floors = freshDrop ? [.burst] : [.burst, .wave, .scissor, .pillars]
            }
            floorLook = floors[Int(dice.next() * Float(floors.count) * 0.999)]
            let walls: [WallLook]
            switch section {
            case .calm: walls = [.bars]
            case .groove: walls = [.bars, .bars, .arrows, .tunnel, .ribbons]
            case .buildUp: walls = [.tunnel, .arrows]
            case .drop: walls = [.swirl, .swirl, .bars, .arrows]
            case .breakdown: walls = [.ribbons]
            }
            wallLook = walls[Int(dice.next() * Float(walls.count) * 0.999)]
            laserLook = pickLaserLook(m)
            let mood = dice.next()
            scheme = mood < 0.25 ? .both : mood < 0.5 ? .one : mood < 0.75 ? .oneAndWhite : .bold
            let c = dice.next()
            laserColors = c < 0.4 ? .show : c < 0.65 ? .rgb : c < 0.85 ? .rainbow : .green
            // How good a moment this is for lasers: a fresh drop is the best there is.
            let worth: Float
            switch section {
            case .calm: worth = -10
            case .groove: worth = m.sure && m.bpm >= 124 && m.energy > 0.5 ? 0.5 : 0.25
            case .buildUp: worth = 0.6
            case .drop: worth = freshDrop ? 1.2 : 0.55
            case .breakdown: worth = 0.4
            }
            laserScore = worth + (dice.next() - 0.5) * 0.3
            laserUsed = -1
            // The side lasers make up their own mind, so the two sets come and go on their own.
            let crossWorth: Float
            switch section {
            case .calm: crossWorth = -10
            case .groove: crossWorth = m.sure && m.bpm >= 124 && m.energy > 0.5 ? 0.5 : 0.3
            case .buildUp: crossWorth = 0.45
            case .drop: crossWorth = freshDrop ? 1.1 : 0.6
            case .breakdown: crossWorth = 0.3
            }
            crossfireScore = crossWorth + (crossDice.next() - 0.5) * 0.4
            crossfireUsed = -1
            let crosses = CrossfireLook.allCases.filter { $0 != crossfireLook }
            if crossfireLevel < 0.05 || turned || now % 2 == 0 {
                crossfireLook = freshDrop ? .duel : crosses[Int(crossDice.next() * Float(crosses.count) * 0.999)]
            }
            if turned || now % 2 == 0 { colorStep += 1 }
        }
        if section == .buildUp || section == .breakdown { lastTension = m.time }
        co2Age = Float(min(1000, m.time - co2At))
        blow(open: held.contains(.co2) || co2Age < 1.3, m.dt)
        ease(&extraHaze, to: held.contains(.haze) ? 1 : 0, up: 0.6, down: 3.5, m.dt)
        listen(m)
        // The slider is the share of the time lasers are on. The best moments get them first; having had a lot of
        // them lately raises the bar, and having had few lowers it.
        if abs(laserUse - laserUsed) > 0.01 {
            let newPhrase = laserUsed < 0
            laserUsed = laserUse
            let bar = 1 - laserUse - (laserUse - laserShare) * 2
            lasersOn = section != .calm && laserUse > 0.01 && (laserScore > bar || laserUse > 0.99)
            if newPhrase { Self.log?(String(format: "lasers %.2f %@ %@ %@", m.time, section.rawValue, lasersOn ? "on" : "off", laserLook.rawValue) + " floor=\(floorLook) wall=\(wallLook) \(scheme)") }
        }
        if m.presence > 0.3 { laserShare += ((lasersOn ? 1 : 0) - laserShare) * (1 - exp(-m.dt / 60)) }
        if abs(side - crossfireUsed) > 0.01 {
            crossfireUsed = side
            crossfireOn = section != .calm && side > 0.01 && (crossfireScore > 1 - side - (side - crossfireShare) * 2 || side > 0.99)
        }
        if m.presence > 0.3 { crossfireShare += ((crossfireOn ? 1 : 0) - crossfireShare) * (1 - exp(-m.dt / 60)) }
        // By hand: on at once, with the design that suits what's playing.
        if held.contains(.laser), !laserHeld, laserLevel < 0.05 { laserLook = pickLaserLook(m) }
        laserHeld = held.contains(.laser)
        ease(&crossfireLevel, to: laserHeld && side > 0.01 ? 1 : crossfireOn ? (section == .buildUp ? 0.4 + 0.6 * m.tension : 0.9) * m.presence : 0,
             up: 0.08, down: 0.35, m.dt)
        ease(&dread, to: haunted ? 1 : 0, up: 0.12, down: 0.5, m.dt)
        // Strobes: the first four bars of a drop and the very top of a build-up. `flash` never comes more than three times a second.
        let strobing = !reduceMotion && ((section == .drop && m.beat - dropBeat < 16) || (section == .buildUp && m.tension > 0.75))
        strobe = strobing ? m.flash * m.flash * m.flash * m.presence * (1 - dread) : 0
        let target = lead == 0 ? SIMD2<Float>(1, 0.18) : lead == 1 ? SIMD2<Float>(0.25, 1) : SIMD2<Float>(1, 1)
        groups += (target - groups) * (1 - exp(-m.dt / 0.4))

        let n = m.palette.count
        let blend = 1 - exp(-m.dt / 0.35)
        colorA += (vivid(m.palette[colorStep % n]) - colorA) * blend
        colorB += (vivid(m.palette[(colorStep + (scheme == .both || scheme == .bold ? 2 : 0)) % n]) - colorB) * blend
        white += ((scheme == .oneAndWhite ? 1 : 0) - white) * blend

        let calm: Float = reduceMotion ? 0.35 : 1
        moveHeads(m, calm)
        washes(m)
        strobes()
        moveFloor(m, calm)
        followSpots(m, stage)
        lines.removeAll(keepingCapacity: true)
        podiums(m, stage)
        bar(m)
        sheets.removeAll(keepingCapacity: true)
        lasers(m, calm)
        crossfire(m, calm)
        bounce(m, count: Int((mirrorUse * Float(Self.mirrorSpots.count)).rounded()), calm)
        tubes(m)
        if dread > 0.002 { possess() }

        var haze = SIMD3<Float>(repeating: 0)
        // (The columns' beams are too thin to light the haze much.)
        for i in 0..<Self.ceiling { haze += SIMD3(spots[i].color.x, spots[i].color.y, spots[i].color.z) * spots[i].position.w }
        hazeColor += (haze / Float(Self.ceiling) * 0.30 + SIMD3(repeating: strobe * 0.10) - hazeColor) * (1 - exp(-m.dt / 0.15))
    }

    /// Full-strength color, however pale or dark the palette's is.
    private func vivid(_ c: SIMD3<Float>) -> SIMD3<Float> {
        let top = max(c.x, max(c.y, c.z)), low = min(c.x, min(c.y, c.z))
        guard top > 0.02 else { return SIMD3(0.5, 0.5, 1) }
        return (c - SIMD3(repeating: low * 0.7)) / max(0.05, top - low * 0.7)
    }

    private func moveHeads(_ m: MusicFrame, _ calm: Float) {
        let b = Float((m.beat + 4096).truncatingRemainder(dividingBy: 4096))
        let whole = Float.pi * 2
        for i in 0..<Self.ceiling {
            let row = i / 4, col = i % 4
            let u = (Float(col) - 1.5) / 1.5          // -1 left ... 1 right
            let k = Float(i)
            // Pan: left and right. Tilt: 0 straight down, + toward the DJ, - toward the back.
            var p: Float = 0, t: Float = 0, level: Float = 0
            switch look {
            case .sweep:
                p = 0.75 * sin(b * whole / 16 + k * 0.5); t = 0.5 * sin(b * whole / 16 * 0.7 + Float(row) * 1.3)
                level = 0.5 + 0.25 * sin(b * whole / 8 + k * 0.8)
            case .fan:
                let open = 0.55 + 0.35 * sin(b * whole / 8)
                p = u * open; t = -0.25 + 0.5 * sin(b * whole / 16 + Float(row) * 0.9)
                level = 0.95
            case .cross:
                p = -u * (0.65 + 0.25 * sin(b * whole / 8)); t = 0.35 * sin(b * whole / 8 + Float(row) * 2.1)
                level = 0.75
            case .circle:
                let a = b * whole / 8 + k * whole / 4
                p = 0.55 * sin(a); t = 0.5 * cos(a)
                level = 0.7
            case .chase:
                // One column after another lights on each beat; heads step to new spots every 2 beats.
                let s = (b / 2).rounded(.down)
                p = 0.7 * sin(s * 2.4 + k * 1.7); t = 0.55 * sin(s * 1.9 + k * 2.3)
                let turn = (Int(b.rounded(.down)) + col + row) % 2 == 0
                level = turn ? 1 : 0.22
            case .gather:
                // All to the middle of the floor, closing in and quivering faster as it builds.
                let to = SIMD3<Float>(0, 0, 11) - Self.position(i)
                let wide = 1 - 0.8 * m.tension
                p = atan2(to.x, 6.6) + wide * 0.5 * sin(b * whole / 8 + k)
                t = atan2(to.z, 6.6) + wide * 0.4 * cos(b * whole / 8 + k)
                level = 0.25 + 0.75 * m.tension
            case .sky:
                p = u * 0.5 + 0.35 * sin(b * whole / 32 + k); t = 1.25 + 0.12 * sin(b * whole / 32 + k * 0.7)
                level = 0.28
            }
            drive(i, pan: p * calm, tilt: t, level: level * groups.x, m, calm)
            let direction = SIMD3(sin(pan[i]) * cos(tilt[i]), -cos(pan[i]) * cos(tilt[i]), sin(tilt[i]))
            shine(i, direction, scheme == .bold || (i + row) % 2 == 0 ? colorA : colorB, m)
        }
        for i in Self.ceiling..<Self.heads {
            let j = i - Self.ceiling, side: Float = j % 2 == 0 ? -1 : 1
            let row = Float(j / 2 % 3), high: Float = j < 6 ? 0 : 1, k = Float(j)
            // Pan: 0 straight across the room, + toward the DJ. Tilt: + up.
            var p: Float = 0, t: Float = 0, level: Float = 0
            switch sideLook {
            case .straight:
                // Bars of light across the room that climb and fall together.
                p = 0.10 * sin(b * whole / 16 + row); t = 0.16 - 0.24 * high + 0.14 * sin(b * whole / 16 + row * 0.9)
                level = 0.85
            case .scissor:
                p = (row - 1) * -0.25 + 0.6 * sin(b * whole / 8 + high * whole / 2)
                t = 0.12 - 0.22 * high + 0.10 * cos(b * whole / 8)
                level = 0.8
            case .wave:
                // Runs down the room from the DJ, both sides together.
                p = 0.45 * sin(b * whole / 16 + row * 0.8); t = 0.10 - 0.15 * high + 0.42 * sin(b * whole / 8 + row * 1.5 + high * 0.6)
                level = 0.55 + 0.4 * sin(b * whole / 8 + row * 1.5)
            case .snap:
                // Left and right answer each other, stepping to a new spot every 2 beats.
                let s = (b / 2).rounded(.down)
                p = 0.65 * sin(s * 2.1 + k * 1.3); t = 0.10 - 0.18 * high + 0.35 * sin(s * 1.6 + k * 2.2)
                level = (Int(b.rounded(.down)) + j) % 2 == 0 ? 1 : 0.15
            case .gather:
                let to = SIMD3<Float>(0, 1.2, 11) - Self.position(i)
                let wide = 1 - 0.8 * m.tension
                p = atan2(to.z, abs(to.x)) + wide * 0.4 * sin(b * whole / 8 + k)
                t = atan2(to.y, simd_length(SIMD2(to.x, to.z))) + wide * 0.3 * cos(b * whole / 8 + k)
                level = 0.15 + 0.85 * m.tension
            case .sky:
                p = (row - 1) * 0.3 + 0.3 * sin(b * whole / 32 + k); t = 0.55 + 0.15 * sin(b * whole / 32 + k * 0.7)
                level = 0.3
            }
            drive(i, pan: p * calm, tilt: t, level: level * groups.y, m, calm)
            let direction = SIMD3(-side * cos(pan[i]) * cos(tilt[i]), sin(tilt[i]), sin(pan[i]) * cos(tilt[i]))
            let color = scheme == .bold || (Int(row) + Int(high)) % 2 == 0 ? colorB : colorA
            shine(i, direction, color + (SIMD3(0.85, 0.9, 1) - color) * white, m)
        }
    }

    /// The stage floor: beams that burst up and out around the DJ. And in a breakdown, one white light from behind.
    private func moveFloor(_ m: MusicFrame, _ calm: Float) {
        let b = Float((m.beat + 4096).truncatingRemainder(dividingBy: 4096)), whole = Float.pi * 2
        let opened = 1 - exp(-Float(max(0, m.beat - dropBeat)) * 2.5)
        for j in 0..<Self.floor {
            let i = Self.litCount + j, u = (Float(j) / Float(Self.floor - 1)) * 2 - 1
            // Pan: 0 straight up, + right. Tilt: + toward the crowd.
            var p: Float = 0, t: Float = 0.3, level: Float = 0
            switch floorLook {
            case .off:
                p = u * 0.4
            case .burst:
                p = u * (0.95 + 0.20 * sin(b * whole / 16) * calm) * opened; t = 0.62 + 0.22 * sin(b * whole / 8 + abs(u) * 1.5) * calm
                level = 0.7 + 0.4 * kick
            case .pillars:
                p = u * 0.12; t = 0.12
                level = 0.15 + 1.1 * m.bands[min(MusicFrame.bandCount - 1, Int(abs(u) * 26))]
            case .wave:
                p = u * 0.55; t = 0.50 + 0.42 * sin(b * whole / 8 + abs(u) * 2.6) * calm
                level = 0.75
            case .scissor:
                p = (j % 2 == 0 ? 1 : -1) * (0.15 + 0.60 * sin(b * whole / 16)) * calm; t = 0.45 + 0.15 * sin(b * whole / 16)
                level = 0.75
            case .gather:
                // From wide open to straight up, ready to burst.
                p = u * 0.9 * (1 - m.tension); t = 0.35 * (1 - m.tension) + 0.06
                level = 0.10 + 0.80 * m.tension
            }
            drive(i, pan: p, tilt: t, level: level, m, calm)
            let direction = SIMD3(sin(pan[i]) * cos(tilt[i]), cos(pan[i]) * cos(tilt[i]), -sin(tilt[i]))
            let color = scheme == .one ? colorA : colorB
            shine(i, direction, color + (SIMD3(0.85, 0.9, 1) - color) * white, m)
        }
        let i = Self.backlight
        ease(&dim[i], to: section == .breakdown ? 2.0 * m.presence : section == .calm ? 0.7 * m.presence : 0, up: 0.8, down: 0.25, m.dt)
        shine(i, SIMD3(0, 1.5, ClubRoom.djZ - 0.2) - Self.position(i), SIMD3(0.86, 0.93, 1), m)
    }

    /// Motors: quick, but never instant. Brightness breathes with the bass; the flash is shared by all and limited to three a second.
    private func drive(_ i: Int, pan p: Float, tilt t: Float, level: Float, _ m: MusicFrame, _ calm: Float) {
        let most = (m.section == .drop ? 5.5 : 3.2) * calm * m.dt, near = min(1, m.dt * 9)
        pan[i] += min(most, max(-most, (p - pan[i]) * near))
        tilt[i] += min(most, max(-most, (t - tilt[i]) * near))
        let sound = 0.35 + 0.5 * m.bass + 0.25 * m.flash
        ease(&dim[i], to: level * sound * (0.35 + 0.85 * m.energy) * (0.12 + 0.88 * m.presence), up: 0.05, down: 0.16, m.dt)
    }

    /// Sets a head's light, with a visible beam that ends at the floor or a wall.
    private func shine(_ i: Int, _ aim: SIMD3<Float>, _ color: SIMD3<Float>, _ m: MusicFrame) {
        let direction = simd_normalize(aim), from = Self.position(i)
        var length: Float = 30
        func stop(_ d: Float, _ p: Float, _ low: Float, _ high: Float) {
            if d > 0.01 { length = min(length, (high - p) / d) } else if d < -0.01 { length = min(length, (low - p) / d) }
        }
        stop(direction.x, from.x, -ClubRoom.halfWidth, ClubRoom.halfWidth)
        stop(direction.y, from.y, 0, ClubRoom.height + 1)
        stop(direction.z, from.z, -2, ClubRoom.depth)
        // The column heads are tight beams; the ceiling's are a little wider.
        let wide = i < Self.ceiling || i == Self.backlight
        let half: Float = i == Self.backlight ? 0.21 : i >= Self.follow && i < Self.litCount ? 0.10 : wide ? 0.105 + 0.03 * m.energy : 0.024 + 0.006 * m.energy
        spots[i] = ClubSpot(position: SIMD4(from, dim[i] * (wide ? 2.2 : 3.0)), direction: SIMD4(direction, cos(half)), color: SIMD4(color, length))
    }

    /// A pool of light on each podium dancer, white with a little of the show's color.
    private func followSpots(_ m: MusicFrame, _ stage: Float) {
        for j in 0..<Self.follows {
            let i = Self.follow + j, x = ClubRoom.podiums[j]
            let level: Float = stage * (section == .breakdown ? 0.35 : 0.62) * (0.75 + 0.25 * m.bass) * (0.2 + 0.8 * m.presence)
            ease(&dim[i], to: level, up: 0.3, down: 0.4, m.dt)
            let color = j == 1 || j == 2 ? colorA : colorB
            shine(i, SIMD3(x, 2.2, ClubRoom.podiumZ) - Self.position(i), simd_mix(SIMD3(0.9, 0.93, 1), color, SIMD3(repeating: 0.45)), m)
        }
        // The bar is warm, and so (barely) is the wall opposite.
        for (j, lamp) in [(SIMD3<Float>(-7.6, 2.95, 12.6), SIMD3<Float>(-8.6, 0.8, 12.6), Float(0.55)),
                          (SIMD3<Float>(7.9, 2.9, 12.0), SIMD3<Float>(9.2, 0.3, 12.0), Float(1.3))].enumerated() {
            spots[Self.heads + Self.washes + Self.strobes + j] = ClubSpot(position: SIMD4(lamp.0, lamp.2 * (0.35 + 0.65 * m.presence)),
                                                                          direction: SIMD4(simd_normalize(lamp.1 - lamp.0), cos(1.25)), color: SIMD4(1, 0.62, 0.28, 0))
        }
    }

    /// The glowing edges of the podiums.
    private func podiums(_ m: MusicFrame, _ stage: Float) {
        guard stage > 0.01 else { return }
        let up = stage * stage * (3 - 2 * stage), y = ClubRoom.podiumDown + (ClubRoom.podiumUp - ClubRoom.podiumDown) * up
        guard y > ClubRoom.stageY else { return }
        for (i, x) in ClubRoom.podiums.enumerated() {
            let color = (i == 1 || i == 2 ? colorA : colorB) * (0.35 + 0.9 * m.bass) * (0.25 + 0.75 * m.presence), h: Float = 0.45, z = ClubRoom.podiumZ
            for (a, b) in [(SIMD2<Float>(-h, -h), SIMD2<Float>(h, -h)), (SIMD2(-h, -h), SIMD2(-h, h)), (SIMD2(h, -h), SIMD2(h, h))] {
                lines.append(ClubLine(a: SIMD4(x + a.x, y - 0.02, z + a.y, 0.018), b: SIMD4(x + b.x, y - 0.02, z + b.y, 0.018), color: SIMD4(color, 0)))
            }
        }
    }

    /// The neon sign, as strokes in letter widths and heights.
    private static let sign: [(SIMD2<Float>, SIMD2<Float>)] = {
        let b: [(Float, Float, Float, Float)] = [(0, 0, 0, 1), (0, 1, 0.5, 0.95), (0.5, 0.95, 0.55, 0.6), (0.55, 0.6, 0.45, 0.52), (0, 0.52, 0.45, 0.52), (0.45, 0.52, 0.62, 0.38), (0.62, 0.38, 0.6, 0.07), (0.6, 0.07, 0, 0)]
        let a: [(Float, Float, Float, Float)] = [(0, 0, 0.33, 1), (0.33, 1, 0.66, 0), (0.12, 0.36, 0.54, 0.36)]
        let r: [(Float, Float, Float, Float)] = [(0, 0, 0, 1), (0, 1, 0.55, 0.92), (0.55, 0.92, 0.55, 0.58), (0.55, 0.58, 0, 0.5), (0.2, 0.5, 0.62, 0)]
        return [b, a, r].enumerated().flatMap { i, letter in
            letter.map { (SIMD2($0.0 + Float(i) * 0.95, $0.1), SIMD2($0.2 + Float(i) * 0.95, $0.3)) }
        }
    }()

    /// EXIT, over the people who should be using it.
    private static let exit: [(SIMD2<Float>, SIMD2<Float>)] = [
        (0, 0, 0, 1), (0, 1, 0.5, 1), (0, 0.5, 0.42, 0.5), (0, 0, 0.5, 0), (0.8, 0, 1.35, 1), (0.8, 1, 1.35, 0), (1.65, 0, 1.65, 1), (1.95, 1, 2.55, 1), (2.25, 1, 2.25, 0),
    ].map { (SIMD2($0.0, $0.1), SIMD2($0.2, $0.3)) }

    /// The bar's sign, its bottles, and the glow under the counter.
    private func bar(_ m: MusicFrame) {
        let on = 0.35 + 0.65 * m.presence, z = ClubRoom.barZ, x = ClubRoom.barX
        let middle = (z.lowerBound + z.upperBound) / 2
        for (a, b) in Self.sign {
            func at(_ p: SIMD2<Float>) -> SIMD4<Float> { SIMD4(-9.42, 2.18 + p.y * 0.52, middle + (p.x - 1.26) * 0.52, 0.016) }
            lines.append(ClubLine(a: at(a), b: at(b), color: SIMD4(SIMD3(1, 0.16, 0.42) * 1.1 * on, 0)))
        }
        for (a, b) in Self.exit {
            func at(_ p: SIMD2<Float>) -> SIMD4<Float> { SIMD4(9.44, 2.2 + p.y * 0.22, 12.4 - p.x * 0.24, 0.010) }
            lines.append(ClubLine(a: at(a), b: at(b), color: SIMD4(0.1, 0.75, 0.25, 0)))
        }
        let glass: [SIMD3<Float>] = [SIMD3(1, 0.45, 0.08), SIMD3(0.15, 0.7, 0.35), SIMD3(0.9, 0.75, 0.45), SIMD3(0.2, 0.5, 1), SIMD3(0.9, 0.2, 0.15)]
        for row in 0..<2 {
            for i in 0..<20 {
                let k = (i * 7 + row * 3) % 11, y: Float = 1.27 + Float(row) * 0.42, tall: Float = 0.12 + 0.012 * Float(k)
                let at = z.lowerBound + 0.15 + Float(i) * (z.upperBound - z.lowerBound - 0.3) / 19
                lines.append(ClubLine(a: SIMD4(-9.24, y, at, 0.030), b: SIMD4(-9.24, y + tall, at, 0.016), color: SIMD4(glass[k % 5] * 0.20 * on, 0)))
            }
        }
        lines.append(ClubLine(a: SIMD4(x + 0.27, ClubRoom.barTop - 0.09, z.lowerBound, 0.016), b: SIMD4(x + 0.27, ClubRoom.barTop - 0.09, z.upperBound, 0.016),
                              color: SIMD4(SIMD3(1, 0.5, 0.15) * (0.5 + 0.3 * m.bass) * on, 0)))
    }

    /// Two white strobes over the floor: wide, no beam of their own.
    private func strobes() {
        for j in 0..<Self.strobes {
            let from = SIMD3<Float>(j == 0 ? -3 : 3, 7, 18), to = SIMD3<Float>(0, 0.5, 8)
            spots[Self.heads + Self.washes + j] = ClubSpot(position: SIMD4(from, strobe * 1.6), direction: SIMD4(simd_normalize(to - from), cos(0.9)),
                                                           color: SIMD4(1, 1, 1, 0))
        }
    }

    /// CO2 is the rare one. It wants a real drop, one the song built up to, and a rest since the last time; the slider
    /// shortens the rest from about four minutes to none. Lesser drops need three times the rest.
    private func fireCO2(_ m: MusicFrame, use: Float) {
        guard use > 0.01 else { return }
        let rest = 240 * Double((1 - use) * (1 - use)) + 8
        let earned = m.time - lastTension < 8
        let since = co2Count == 0 ? (earned ? 1000 : m.time) : m.time - co2At
        guard since >= (earned ? rest : rest * 3) || use > 0.99 else { return }
        co2At = m.time
        co2Count += 1
    }

    /// Soft light from behind the DJ: it's what draws the bright edge around everyone.
    private func washes(_ m: MusicFrame) {
        for j in 0..<Self.washes {
            let x = (Float(j) - 1.5) * 5
            let from = SIMD3<Float>(x, 5.4, 21.5), to = SIMD3<Float>(x * 0.4, 0.8, 7)
            let level = (0.25 + 0.9 * m.energy + 0.4 * m.bass) * (0.15 + 0.85 * m.presence)
            spots[Self.heads + j] = ClubSpot(position: SIMD4(from, level * 1.5),
                                             direction: SIMD4(simd_normalize(to - from), cos(0.62)),
                                             color: SIMD4(j % 2 == 0 ? colorB : colorA, 0))
        }
    }

    private func laserColor(_ s: Int, _ u: Float, _ b: Float) -> SIMD3<Float> {
        switch laserColors {
        case .show: return pure(s == 1 ? colorB : colorA)
        case .rgb: return [SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0.05, 1)][(s + colorStep) % 3]
        case .rainbow: return Self.hue(u + b / 16 + Float(s) / 3)
        case .green: return SIMD3(0, 1, 0.05)
        }
    }

    /// Sheets of light: the beam runs along the fan so fast that it fills in, and the smoke swirls through it.
    private func solidLasers(_ m: MusicFrame, _ b: Float, _ calm: Float) {
        guard [.roll, .sheet, .sweep].contains(laserLook) else { return }
        let whole = Float.pi * 2
        for (s, x) in [Float(-5.2), 0, 5.2].enumerated() {
            let from = SIMD3<Float>(x, s == 1 ? 5.9 : 4.7, 22), k = Float(s)
            for i in 0..<Self.sheetPoints {
                let u = Float(i) / Float(Self.sheetPoints - 1), v = u * 2 - 1
                var across: Float, up: Float, level: Float
                switch laserLook {
                case .sheet:
                    // Liquid sky: slow swells overhead that rise with the singer (or the melody).
                    let swell = max(m.voice, melody * 0.6)
                    across = v * 0.85
                    up = -0.055 + 0.022 * k * (s == 2 ? 0.5 : 1) + (0.025 + 0.045 * swell) * sin(v * 3.2 + b * whole / 16 + k * 2)
                        + 0.018 * sin(v * 7 - b * whole / 12) + 0.03 * sin(b * whole / 32 + k)
                    level = 0.35 + 0.65 * swell
                case .roll:
                    // A solid wave that rolls along with the lead, as tall as the lead is loud.
                    let tall: Float = 0.035 + 0.15 * melody
                    across = v * 0.75; up = -0.045 + tall * sin(v * 5 - b * whole / 8 + k * 1.2)
                    level = 0.5 + 0.7 * melody
                default:
                    if s == 1 {
                        // A flat ceiling of light that comes down over the crowd and lifts again.
                        across = v * 0.8; up = -0.10 + 0.17 * sin(b * whole / 8) * calm + 0.05 * v * sin(b * whole / 16)
                    } else {
                        // Upright blades that sweep the room and cross in the middle.
                        let swing = (s == 0 ? 1 : -1) * (0.12 + 0.52 * sin(b * whole / 8 + 0.8) * calm)
                        across = swing + v * 0.05; up = -0.08 + v * 0.24
                    }
                    level = 0.55 + 0.5 * m.bass
                }
                let direction = simd_normalize(SIMD3(across, up, -1))
                sheets.append(ClubSheetPoint(from: SIMD4(from, 1), to: SIMD4(from + direction * 26, 1),
                                             color: SIMD4(laserColor(s, u, b) * level * laserLevel, 0)))
            }
        }
    }

    /// Moves the puffs on, and lets new ones out while the valves are open.
    private func blow(open: Bool, _ dt: Float) {
        for i in puffs.indices { puffs[i].x += dt }
        puffs.removeAll { $0.x > 5 }
        guard open else { puffsOwed = 0; return }
        puffsOwed += dt * 43
        while puffsOwed >= 1 {
            puffsOwed -= 1
            for jet in 0..<Self.jets {
                puffSeed = (puffSeed + 1).truncatingRemainder(dividingBy: 4096)
                puffs.append(SIMD4(puffsOwed / 43, Float(jet), puffSeed, 0))
            }
        }
        if puffs.count > Self.mostPuffs { puffs.removeFirst(puffs.count - Self.mostPuffs) }
    }

    /// Keeps track of what the song is made of right now, compared with its usual self.
    private func listen(_ m: MusicFrame) {
        let now = SIMD4(m.bass, m.mids, m.highs, m.voice)
        recent += (now - recent) * (1 - exp(-m.dt / 2.5))
        if m.presence > 0.3 { usual += (now - usual) * (1 - exp(-m.dt / 60)) }
        ease(&kick, to: min(1, max(0, (m.bass - recent.x) * 3)), up: 0.03, down: 0.22, m.dt)
        ease(&melody, to: m.mids, up: 0.12, down: 0.35, m.dt)
    }

    /// The design that suits what's playing. A little chance keeps one song from looking the same twice in a row.
    private func pickLaserLook(_ m: MusicFrame) -> LaserLook {
        switch m.section {
        case .buildUp: return .gather
        case .breakdown: return dice.next() < 0.35 ? .corners : .sheet
        case .calm: return .sheet
        case .drop where freshDrop: return .punch      // bursts open
        default: break
        }
        if recent.w > 0.35 { return .sheet }
        let more = recent / simd_max(usual, SIMD4(repeating: 0.08))
        let fast: Float = m.sure && m.bpm >= 124 ? 0.08 : 0
        var scores: [(LaserLook, Float)] = [(.punch, more.x), (.roll, more.y), (.chop, more.z + fast), (.corners, (more.y + more.z) / 2 + fast / 2),
                                            (.sweep, (more.x + more.z) / 2 + fast * 1.5 + 0.06 * m.energy)]
        for i in scores.indices {
            scores[i].1 += (dice.next() - 0.5) * 0.12
            if scores[i].0 == laserLook { scores[i].1 -= 0.10 }
        }
        return scores.max { $0.1 < $1.1 }!.0
    }

    /// A color with nothing pale left in it, as a laser would have it.
    private func pure(_ c: SIMD3<Float>) -> SIMD3<Float> {
        let top = max(c.x, max(c.y, c.z)), low = min(c.x, min(c.y, c.z))
        return top - low > 0.02 ? (c - SIMD3(repeating: low)) / (top - low) : c
    }

    private static func hue(_ h: Float) -> SIMD3<Float> {
        let k = SIMD3<Float>(0, 2.0 / 3, 1.0 / 3) + SIMD3(repeating: h)
        let f = simd_abs((k - k.rounded(.down)) * 6 - SIMD3(repeating: 3)) - SIMD3(repeating: 1)
        return simd_clamp(f, SIMD3(repeating: 0), SIMD3(repeating: 1))
    }

    private func lasers(_ m: MusicFrame, _ calm: Float) {
        var want: Float = 0
        if lasersOn {
            switch m.section {
            case .calm: want = 0
            case .groove: want = 0.75
            case .buildUp: want = 0.4 + 0.6 * m.tension
            case .drop: want = 1
            case .breakdown: want = 0.6
            }
        }
        ease(&laserLevel, to: laserHeld ? 1 : want * m.presence, up: 0.08, down: 0.35, m.dt)
        guard laserLevel > 0.02 else { return }
        let b = Float((m.beat + 4096).truncatingRemainder(dividingBy: 4096)), whole = Float.pi * 2
        solidLasers(m, b, calm)
        if laserLook == .corners { cornerLasers(m, b, calm); return }
        let rays = 30
        // On a drop the fans burst open from the point the build-up closed them to.
        let burst = 1 - exp(-Float(max(0, m.beat - dropBeat)) * 3)
        for (s, x) in [Float(-5.2), 0, 5.2].enumerated() {
            let from = SIMD3<Float>(x, s == 1 ? 5.9 : 4.7, 22)
            for r in 0..<rays {
                let v = (Float(r) / Float(rays - 1) - 0.5) * 2
                var across: Float, up: Float, level: Float = 1
                // The spectrum runs along the rays.
                let band = m.bands[min(MusicFrame.bandCount - 1, 12 + r * 18 / rays)]
                switch laserLook {
                case .punch:
                    // Wide fans that open on the kick.
                    let open: Float = (0.26 + 0.42 * kick * calm) * burst
                    across = v * open + 0.22 * sin(b * whole / 16 + Float(s)); up = -0.08 + 0.09 * sin(b * whole / 16 + Float(s) * 2)
                    level = 0.35 + 0.55 * kick + 0.3 * band
                case .chop:
                    // Thin beams in groups that chase along the fan, two steps a beat. As many are always lit.
                    let step = Int((b * 2).rounded(.down))
                    across = v * 0.62 + 0.10 * sin(b * whole / 8 + Float(s)); up = -0.09 - 0.07 * abs(v)
                    level = (r / 3 + step + s) % 3 == 0 ? 0.75 + 1.1 * m.highs : 0.03
                case .roll, .sheet, .sweep, .corners: continue   // drawn on their own
                case .gather:
                    // All three fans close to one point over the middle of the floor as it builds.
                    let to = SIMD3<Float>(0, 3.2, 10) - from, close = 0.97 * max(0, m.tension).squareRoot(), wide = 1 - close
                    let point = SIMD2(to.x, to.y) / -to.z
                    across = point.x * close + v * 0.6 * wide; up = point.y * close - 0.06 * wide + 0.05 * wide * sin(v * 4 + b * whole / 8)
                    level = (0.30 + 0.30 * band) * (1 - 0.6 * close)   // (they add up where they meet)
                }
                let color = laserColor(s, Float(r) / Float(rays), b)
                let direction = simd_normalize(SIMD3(across, up * calm, -1))
                var length: Float = 24
                if direction.y < -0.02 { length = min(length, -from.y / direction.y) }
                let to = from + direction * length
                lines.append(ClubLine(a: SIMD4(from, 0.008), b: SIMD4(to, 0.015),
                                      color: SIMD4(color * level * laserLevel * 1.25, 1)))
            }
        }
    }

    /// Two projectors high on either side that fan down over the crowd, crossing in the middle and swinging slowly.
    private func cornerLasers(_ m: MusicFrame, _ b: Float, _ calm: Float) {
        let whole = Float.pi * 2, rays = 20
        for (s, side) in [Float(-1), 1].enumerated() {
            let from = SIMD3<Float>(side * 7.2, 6.7, 19.2)
            let swing = sin(b * whole / 16 + (side > 0 ? whole / 2 : 0)) * calm
            for r in 0..<rays {
                let u = Float(r) / Float(rays - 1), band = m.bands[min(MusicFrame.bandCount - 1, 10 + r)]
                let low: Float = 1.2 + 1.6 * (0.5 + 0.5 * sin(b * whole / 32))
                let to = SIMD3<Float>(side * (5.5 - 13 * u) + swing * 2.2, low * u, 3 + 6 * u - 2 * swing)
                let direction = simd_normalize(to - from)
                var length: Float = 26
                if direction.y < -0.02 { length = min(length, -from.y / direction.y) }
                if direction.z < -0.02 { length = min(length, (-2 - from.z) / direction.z) }
                lines.append(ClubLine(a: SIMD4(from, 0.008), b: SIMD4(from + direction * length, 0.015),
                                      color: SIMD4(laserColor(s, u, b) * (0.45 + 0.8 * band + 0.35 * melody) * laserLevel * 1.35, 1)))
            }
        }
    }

    /// Where a beam from `from` ends: the far rail, the floor, the ceiling or a wall.
    private static func end(_ from: SIMD3<Float>, _ d: SIMD3<Float>) -> SIMD3<Float> {
        let low = SIMD3<Float>(-7.6, 0, -1.9), high = SIMD3<Float>(7.6, 8.4, 22.9)
        var length: Float = 40
        for k in 0..<3 where abs(d[k]) > 1e-4 { length = min(length, max(0, ((d[k] > 0 ? high[k] : low[k]) - from[k]) / d[k])) }
        return from + d * length
    }

    /// Two lasers on the balcony rails, pointing at each other across the room.
    private func crossfire(_ m: MusicFrame, _ calm: Float) {
        guard crossfireLevel > 0.02 else { return }
        let b = Float((m.beat + 4096).truncatingRemainder(dividingBy: 4096)), whole = Float.pi * 2, rays = 18
        for (s, side) in [Float(-1), 1].enumerated() {
            let from = SIMD3(side * Self.crossfire.x, Self.crossfire.y, Self.crossfire.z)
            for r in 0..<rays {
                let u = Float(r) / Float(rays - 1), v = u * 2 - 1, band = m.bands[min(MusicFrame.bandCount - 1, 4 + r)]
                var up: Float, along: Float, level = 0.45 + 0.7 * band
                switch crossfireLook {
                case .duel:
                    // Upright fans, straight at each other, that open on the kick.
                    up = v * (0.07 + 0.13 * kick * calm); along = 0.05 * side * sin(b * whole / 16)
                    level = 0.4 + 0.5 * kick + 0.4 * band
                case .scissor:
                    // Leaning blades that sweep the room in opposite directions and cut through each other.
                    let swing = side * 0.55 * sin(b * whole / 8) * calm
                    up = v * 0.15; along = swing + v * 0.12 * side
                case .web:
                    // Two flat fans that weave a net over everyone's heads.
                    up = 0.015 + 0.05 * sin(b * whole / 16 + v * 1.5) * calm; along = v * (0.55 + 0.12 * sin(b * whole / 8))
                case .cone:
                    // Two cones, mouth to mouth: a tunnel that turns.
                    let a = u * whole * Float(rays - 1) / Float(rays) + side * b * whole / 16 * calm, wide: Float = 0.13 + 0.06 * sin(b * whole / 8) + 0.05 * kick
                    up = 0.02 + wide * sin(a); along = wide * 1.5 * cos(a)
                }
                let to = Self.end(from, simd_normalize(SIMD3(-side, up, along)))
                lines.append(ClubLine(a: SIMD4(from, 0.010), b: SIMD4(to, 0.016), color: SIMD4(laserColor(s, u, b) * level * crossfireLevel * 1.2, 1)))
            }
        }
    }

    /// Beams that go from mirror to mirror and criss-cross the room. Each mirror tilts to pass its beam on to the next.
    private func bounce(_ m: MusicFrame, count: Int, _ calm: Float) {
        let spots = Self.mirrorSpots
        mirrors = (0..<count).map { ClubMirror(center: SIMD4(spots[$0], 0.21)) }
        guard count > 0 else { return }
        // Which way each one should tilt. Those with nothing to do sway about the middle of the room.
        var aims = (0..<count).map { i -> SIMD3<Float> in
            let t = Float(m.time.truncatingRemainder(dividingBy: 1000)) * 0.4 + Float(i) * 1.7
            return simd_normalize(SIMD3<Float>(2.5 * sin(t) * calm, 2.2, 9.5 + 3 * cos(t * 0.8) * calm) - spots[i])
        }
        // Two beams from each side laser, and one from each outer projector behind the DJ.
        var sources: [(at: SIMD3<Float>, color: Int, level: Float)] = []
        if crossfireLevel > 0.02 {
            for k in 0..<4 { sources.append((SIMD3(k % 2 == 0 ? -Self.crossfire.x : Self.crossfire.x, Self.crossfire.y, Self.crossfire.z), k % 2, crossfireLevel)) }
        }
        if laserLevel > 0.02 { for k in 0..<2 { sources.append((SIMD3(k == 0 ? -5.2 : 5.2, 4.7, 22), k * 2, laserLevel)) } }
        let step = (m.beat / 8).rounded(.down), into = Float(m.beat - step * 8), b = Float((m.beat + 4096).truncatingRemainder(dividingBy: 4096))
        // A new path every two bars: out, tilt, and in again.
        let shown = min(1, into / 0.35) * min(1, (8 - into) / 0.35)
        let hops = min(count, 2 + count / 5)
        for (k, source) in sources.enumerated() {
            var pick = Dice(Int(step) &* 97 &+ k &* 13 &+ 5), at = source.at, used: Set<Int> = [], from = SIMD3<Float>()
            // Light runs down the path, once every two beats.
            let front = (b / 2 - (b / 2).rounded(.down)) * Float(hops + 2) - 0.5
            for h in 0...hops {
                let left = (0..<count).filter { !used.contains($0) && simd_distance(spots[$0], at) > 5 }
                // The far side of the room makes the best zigzag.
                let across = left.filter { abs(spots[$0].x - at.x) > 5 }
                let next = h == hops || left.isEmpty ? nil : (across.isEmpty ? left : across)[Int(pick.next() * Float((across.isEmpty ? left : across).count) * 0.999)]
                let to: SIMD3<Float>
                if let next { to = spots[next] } else {
                    to = Self.end(at, simd_normalize(SIMD3(pick.next(-5...5), pick.next(0...6), pick.next(1...16)) - at))
                }
                let d = simd_normalize(to - at)
                // The mirror it just left faces halfway between where the light came from and where it goes.
                if h > 0, let i = spots.firstIndex(of: at) { aims[i] = simd_normalize(d - simd_normalize(at - from)) }
                let run = exp(-(front - Float(h)) * (front - Float(h)) * 1.2)
                let color = laserColor(source.color, Float(h) / Float(hops + 1), b) * (0.5 + 0.9 * run) * pow(0.9, Float(h)) * source.level * shown
                lines.append(ClubLine(a: SIMD4(at, 0.012), b: SIMD4(to, 0.014), color: SIMD4(color * 1.5, 1)))
                guard let next else { break }
                mirrors[next].color += SIMD4(color, 0)
                let up = SIMD3<Float>(0, 0.02, 0), glint = to - d * 0.06
                lines.append(ClubLine(a: SIMD4(glint - up, 0.09), b: SIMD4(glint + up, 0.09), color: SIMD4(color * 1.1, 0)))
                used.insert(next)
                from = at
                at = to
            }
        }
        for i in 0..<count {
            let mixed = mirrorAim[i] + (aims[i] - mirrorAim[i]) * (1 - exp(-m.dt / 0.12))
            mirrorAim[i] = simd_length_squared(mixed) > 1e-4 ? simd_normalize(mixed) : aims[i]
            mirrors[i].normal = SIMD4(mirrorAim[i], 0)
        }
    }

    /// Everything goes dim and red.
    private func possess() {
        func red(_ c: SIMD4<Float>, _ keep: Float) -> SIMD4<Float> {
            let bright = max(c.x, max(c.y, c.z)) * keep
            return simd_mix(c, SIMD4(bright, bright * 0.03, bright * 0.02, c.w), SIMD4(repeating: dread))
        }
        for i in spots.indices {
            spots[i].color = red(spots[i].color, 1)
            spots[i].position.w *= 1 - 0.55 * dread
        }
        for i in lines.indices { lines[i].color = red(lines[i].color, 0.5) }
        for i in sheets.indices { sheets[i].color = red(sheets[i].color, 0.5) }
        for i in mirrors.indices { mirrors[i].color = red(mirrors[i].color, 0.5) }
    }

    /// Light tubes up the side walls and along the balconies; each column follows its own part of the spectrum.
    private func tubes(_ m: MusicFrame) {
        for side in [Float(-1), 1] {
            for i in 0..<6 {
                let z = 3 + Float(i) * 3.4
                let band = m.bands[i * 5]
                let h: Float = 0.3 + 3.6 * band * (0.3 + 0.7 * m.presence)
                let color = (i % 2 == 0 ? colorA : colorB) * (0.25 + 1.1 * band)
                lines.append(ClubLine(a: SIMD4(side * 9.3, 3.9, z, 0.045), b: SIMD4(side * 9.3, 3.9 + h * 0.85, z, 0.045), color: SIMD4(color, 0)))
            }
            lines.append(ClubLine(a: SIMD4(side * ClubRoom.balconyX, ClubRoom.balconyY - 0.06, 1, 0.035),
                                  b: SIMD4(side * ClubRoom.balconyX, ClubRoom.balconyY - 0.06, 18.5, 0.035),
                                  color: SIMD4(colorA * (0.3 + 0.7 * m.bass) * (0.2 + 0.8 * m.presence), 0)))
        }
        // The strobe bars themselves, on the last truss.
        if strobe > 0.02 {
            for x in [Float(-5), -1.7, 1.7, 5] {
                lines.append(ClubLine(a: SIMD4(x - 0.45, 6.6, 15.4, 0.06), b: SIMD4(x + 0.45, 6.6, 15.4, 0.06), color: SIMD4(SIMD3(repeating: strobe * 3), 0)))
            }
        }
        lines.append(ClubLine(a: SIMD4(-1.9, 1.95, 19.6, 0.035), b: SIMD4(1.9, 1.95, 19.6, 0.035),
                              color: SIMD4(colorB * (0.4 + 0.8 * m.bass) * (0.2 + 0.8 * m.presence), 0)))
    }

    /// Adds a line for this frame (the crowd's glow sticks).
    func add(_ line: ClubLine) { lines.append(line) }
}
