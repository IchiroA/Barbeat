// Barbeat, a light show for the Mac's menu bar · @IchiroA · MIT License
import Foundation

// The light show: turns the music and Barbeat's colors into a color and brightness for every light.
// Foundation only, so scripts/tune-analyzer can run it offline on real songs.

/// How the lights move with the music.
enum LightMode: String, CaseIterable, Identifiable, Codable {
    case auto, pulse, stereo, bands, mirror
    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .pulse: return "Pulse"
        case .stereo: return "Stereo"
        case .bands: return "Bands"
        case .mirror: return "Mirror"
        }
    }

    var subtitle: String {
        switch self {
        case .auto: return "Barbeat picks for each device: Pulse for 1 light, Stereo for 2, Bands for 3–9, Mirror for strips."
        case .pulse: return "Every light pulses together with the beat, like the Pulse style."
        case .stereo: return "Lights on the left follow the left channel, lights on the right the right channel."
        case .bands: return "A room-sized EQ: bass on the left, treble on the right. Every kick also punches the whole room."
        case .mirror: return "Each light shows the menu bar at the same spot, so a strip becomes a copy of the bars."
        }
    }

    /// What Auto picks for this many lights.
    static func automatic(lightCount: Int) -> LightMode {
        switch lightCount {
        case ...1: return .pulse
        case 2: return .stereo
        case 3...9: return .bands
        default: return .mirror
        }
    }

    func resolved(lightCount: Int) -> LightMode {
        self == .auto ? .automatic(lightCount: lightCount) : self
    }
}

/// Moments: a short light pattern that takes over the lights once in a while, then hands back to the music.
enum LightMoment: String, CaseIterable, Identifiable, Codable {
    case chase, bounce, ripple, alternate, wave, rainbow
    var id: String { rawValue }

    var title: String {
        switch self {
        case .chase: return "Chase"
        case .bounce: return "Bounce"
        case .ripple: return "Ripple"
        case .alternate: return "Alternate"
        case .wave: return "Wave"
        case .rainbow: return "Rainbow"
        }
    }

    var help: String {
        switch self {
        case .chase: return "A bright spot with a tail runs from left to right."
        case .bounce: return "A bright spot sweeps back and forth."
        case .ripple: return "Rings of light spread out from the middle."
        case .alternate: return "Every other light swaps on and off."
        case .wave: return "A soft wave of brightness rolls across."
        case .rainbow: return "A rainbow slides across the lights."
        }
    }

    /// The fewest lights it looks right on.
    var minimumLights: Int {
        switch self {
        case .chase, .bounce, .ripple, .wave: return 3
        case .alternate: return 2
        case .rainbow: return 1
        }
    }
}

/// The color of Moments and of the Quiet glow.
enum LightAccentColor: String, CaseIterable, Identifiable, Codable {
    case palette, white, warm
    var id: String { rawValue }

    var title: String {
        switch self {
        case .palette: return "Palette"
        case .white: return "White"
        case .warm: return "Warm white"
        }
    }

    static let whiteRGB = SIMD3<Float>(1, 1, 1)
    static let warmRGB = SIMD3<Float>(1, 0.66, 0.36)
}

/// One light's output: a full-strength sRGB color plus how bright to show it (0...1, perceptual).
struct LightColor: Equatable {
    var r: Float, g: Float, b: Float
    var brightness: Float

    static let off = LightColor(r: 0, g: 0, b: 0, brightness: 0)
    static let white = LightColor(r: 1, g: 1, b: 1, brightness: 1)

    /// The color as it looks (color × brightness), still sRGB-encoded. For previews and RGB outputs.
    var shown: SIMD3<Float> { SIMD3(r, g, b) * brightness }

    var hex: String {
        let s = shown
        func byte(_ v: Float) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(s.x), byte(s.y), byte(s.z))
    }
}

/// One light Barbeat controls (a bulb, a Gradient segment or a pixel), placed from left (-1) to right (+1).
struct LightSlot: Equatable {
    var channel: Int
    var x: Double
    var y: Double = 0

    /// `count` lights spread evenly from left to right.
    static func row(_ count: Int, reversed: Bool = false) -> [LightSlot] {
        (0..<count).map { i in
            let t = count > 1 ? Double(i) / Double(count - 1) : 0.5
            return LightSlot(channel: i, x: (reversed ? 1 - t : t) * 2 - 1)
        }
    }
}

/// The colors Barbeat is drawing this frame, in a form the light show can use without AppKit.
struct LightPalette {
    var stops: [(t: Float, color: SIMD3<Float>)]
    /// True: colors go by frequency (bass = first color), like Neon. False: by loudness (quiet = first color), like Classic.
    var byFrequency: Bool
    /// Screen › Ambient light: the colors along the top of the screen, left to right.
    var ambient: [SIMD3<Float>]?
    /// Screen colors' light beams along the screen, left to right: the beam's color (rgb) and how strongly it
    /// lights that spot (w, 0...1). Nil when beams don't go to the lights.
    var beams: [SIMD4<Float>]? = nil

    static let neon = LightPalette(stops: [(0, SIMD3(0, 0.9, 1)), (0.5, SIMD3(0.55, 0.35, 1)), (1, SIMD3(1, 0.2, 0.75))],
                                   byFrequency: true, ambient: nil)

    func color(at t: Float) -> SIMD3<Float> {
        let t = min(1, max(0, t))
        guard var previous = stops.first else { return SIMD3(1, 1, 1) }
        for stop in stops.dropFirst() {
            if t <= stop.t {
                let span = stop.t - previous.t
                let f = span > 0 ? (t - previous.t) / span : 0
                return previous.color + (stop.color - previous.color) * f
            }
            previous = stop
        }
        return previous.color
    }

    /// The strongest light beam around `u` (0 = left edge, 1 = right edge), if any.
    func beam(at u: Float) -> SIMD4<Float>? {
        guard let beams, !beams.isEmpty else { return nil }
        let n = beams.count
        let center = min(Float(n - 1), max(0, u * Float(n - 1)))
        let i0 = max(0, Int(center) - 1), i1 = min(n - 1, Int(center) + 1)
        var best = beams[i0]
        for i in i0...i1 where beams[i].w > best.w { best = beams[i] }
        return best.w > 0.01 ? best : nil
    }

    /// Ambient light: the average screen color around `u` (0 = left edge, 1 = right edge).
    func ambient(at u: Float) -> SIMD3<Float>? {
        guard let ambient, !ambient.isEmpty else { return nil }
        let n = ambient.count
        let center = min(Float(n - 1), max(0, u * Float(n - 1)))
        let i0 = max(0, Int(center) - 2), i1 = min(n - 1, Int(center) + 2)
        var sum = SIMD3<Float>(repeating: 0)
        for i in i0...i1 { sum += ambient[i] }
        return sum / Float(i1 - i0 + 1)
    }
}

/// What the lights react to, copied from the analyzer once per frame.
struct LightSignals {
    struct Channel {
        /// Beat-driven intensity (the Pulse style's), 0...1.
        var pulse: Float = 0
        /// 0 = bassy ... 1 = bright.
        var tone: Float = 0.5
        /// How hard the latest bass hit was.
        var kick: Float = 0
        /// Bar heights, bass first, 0...1.
        var levels: [Float] = []
    }

    var mid = Channel(), left = Channel(), right = Channel()
    /// The voice right now (0...1), and how hard a word starts this frame (else 0).
    var voice: Float = 0
    var word: Float = 0
    /// Seconds since anything was heard.
    var silence: Double = .infinity
    /// How loud the music is right now (RMS of the samples, 0...1).
    var level: Float = 0
    /// The menu bar splits left/right around the notch (Stereo layout), so Mirror does too.
    var stereoLayout = false
}

/// The light show for one device. Keeps a little state per light (envelopes, flashes) between frames.
final class LightShow {
    struct Options: Equatable {
        var mode: LightMode = .auto
        /// Lowest brightness while music plays, so the room never goes dark.
        var baseGlow: Float = 0.25
        /// How hard beats punch above the music's level.
        var beatFlash: Float = 0.6
        var maxBrightness: Float = 1
        /// macOS "Reduce motion": softer flashes.
        var reduceFlashing = false
        /// The two halves match, mirrored around the middle (Bands, Mirror and the sparkles).
        var mirror = false
        /// Mirror with bass at both ends and treble in the middle (else bass in the middle).
        var mirrorFromEnds = false
        /// White sparkles on random lights with every beat.
        var sparkles = false
        /// The most sparkles showing at once (a mirrored pair counts as one).
        var maxSparkles = 3
        /// Seconds a sparkle takes to fade out.
        var sparkleFade: Float = 0.4
        /// Voice: how far `voiceColor` spreads out from the middle lights while someone sings (0 = off, 1 = all).
        var voiceTint: Float = 0
        var voiceColor = SIMD3<Float>(1, 0.8, 0.3)
        /// Voice: the lights' brightness follows the singer instead of the music.
        var followVoice = false
        /// Voice: sparkles on words (with the same Max sparkles and Fade).
        var wordSparkles = false
        /// Screen colors' light beams flash the lights next to them, in the beam's color (0 = off, 1 = full).
        var beamFlash: Float = 0

        /// Moments: a pattern takes over the lights every `momentEveryMin` to `momentEveryMax` seconds (at random),
        /// or, with `momentAutomatic`, when the music changes (but never closer than the min, never longer than the max).
        var moments = false
        var momentKinds: Set<LightMoment> = Set(LightMoment.allCases)
        var momentEveryMin: Float = 30
        var momentEveryMax: Float = 60
        var momentAutomatic = false
        /// Seconds one lasts.
        var momentLength: Float = 4
        /// 1 = normal; 2 = twice as fast.
        var momentSpeed: Float = 1
        /// How much it covers the music (1 = all).
        var momentStrength: Float = 0.85
        var momentColor = LightAccentColor.palette
        /// Waits for the next beat to start.
        var momentOnBeat = true
        /// Start this one now (from `MomentScheduler`, Try in the Lights window, or the Light Pad).
        var forceMoment: LightMoment?
        /// The forced Moment speeds up as it goes (a build-up).
        var forceRamp = false
        /// Light Pad: this Moment's pad is held down, so it keeps going until it's let go.
        var heldMoment: LightMoment?
        /// Light Pad: end the running Moment now (Stop, or a held pad let go).
        var endMoment = false
        /// Light Pad: one white hit on every light.
        var padFlash = false
        /// Light Pad: lights dark while held.
        var blackout = false
        /// Light Pad: the Quiet glow while held, whatever the music does.
        var glowNow = false

        /// Quiet glow: when the music stays below `quietThresholdDB` for `quietHold` seconds, the lights settle to a
        /// steady `quietBrightness`, gliding there over `quietFade` seconds. Music above the line brings them back at once.
        var quiet = false
        var quietThresholdDB: Float = -40
        var quietHold: Float = 2
        var quietBrightness: Float = 0.05
        var quietFade: Float = 1.5
        var quietColor = LightAccentColor.palette
    }

    /// The mode in use (what Auto picked).
    private(set) var mode: LightMode = .pulse

    private var count = 0
    private var rank: [Int] = []          // each slot's place from left to right
    private var spot: [Float] = []        // each slot's place from left (0) to right (1)
    private var sliceAverage: [Float] = []
    private var sliceCeiling: [Float] = []
    private var sliceFloor: [Float] = []
    private var envelope: [Float] = []
    private var flash: [Float] = []
    private var brightness: [Float] = []
    private var color: [SIMD3<Float>] = []
    private var lows: [Float] = []        // each light's brightness where it last bottomed out
    private var rises: [[Double]] = []    // times of each light's large flashes in the last second (safety cap)
    private var byRank: [Int] = []        // the slot at each place from left to right
    private var sparkle: [Float] = []     // each light's white sparkle, 1 = just lit, fading to 0
    private var beatArmed = true          // the bass dropped since the last beat (sparkles fire on the rise)
    private var sparkleCooldown: Float = 0
    private var clock: Double = 0
    private var rest: Float = 1           // 0 = music playing, 1 = resting glow
    // Quiet glow
    private var levelPower: Float = 0     // smoothed loudness (mean square)
    private var belowFor: Double = 0      // seconds the music has been under the Quiet line
    private var quiet: Float = 0          // 0 = following the music, 1 = steady dim glow
    private var slowColor: [SIMD3<Float>] = []
    // Moments
    private var moment: LightMoment?
    private var momentAsked: LightMoment?  // what was asked for (a small device may play something else)
    private var momentTime: Float = 0
    // Light Pad
    private var padFlash: Float = 0
    private var blackout: Float = 0
    private var momentLength: Float = 4
    private var momentRamp = false

    /// Never more than this many large flashes a second (the photosensitive-seizure guideline).
    static let maxFlashesPerSecond = 3
    /// How big a jump in brightness counts as a flash.
    static let flashSize: Float = 0.3
    /// How fast brightness may fall, per second. Stops lights from snapping fully off between beats.
    static let maxFall: Float = 2.6

    func frame(slots: [LightSlot], signals s: LightSignals, palette: LightPalette, options o: Options, dt: Double) -> [LightColor] {
        let n = slots.count
        guard n > 0 else { return [] }
        if n != count || spot.count != n { layout(slots) }
        mode = o.mode.resolved(lightCount: n)
        clock += dt
        let dtf = Float(dt)

        // Music stops: glide to a dim resting glow. It comes back the moment sound does.
        let restTarget: Float = s.silence > 1.2 ? 1 : 0
        rest += (restTarget - rest) * Float(1 - exp(-dt / (restTarget > rest ? 0.8 : 0.15)))

        updateQuiet(signals: s, options: o, dt: dt)
        padFlash = o.padFlash ? 1 : padFlash * exp(-dtf / 0.16)
        if padFlash < 0.01 { padFlash = 0 }
        blackout += ((o.blackout ? 1 : 0) - blackout) * (1 - exp(-dtf / (o.blackout ? 0.05 : 0.15)))
        let momentMix = updateMoment(signals: s, options: o, lightCount: n, dt: dtf)

        let flashGain = o.beatFlash * (o.reduceFlashing ? 0.5 : 1)
        let maxFall = Self.maxFall * (o.reduceFlashing ? 0.6 : 1)
        let roomKick = min(1, s.mid.kick * 2.5)

        var out = [LightColor](repeating: .off, count: n)
        var drives = [Float](repeating: 0, count: n)
        var tones = [Float](repeating: 0.5, count: n)      // where the light sits in frequency (for by-frequency palettes)
        var hits = [Float](repeating: 0, count: n)
        var decays = [Float](repeating: 0.3, count: n)
        var smooth = [Bool](repeating: true, count: n)    // false: the drive is already smoothed (bars, pulse)

        switch mode {
        case .auto, .pulse:
            for i in 0..<n {
                drives[i] = s.mid.pulse
                tones[i] = s.mid.tone
                hits[i] = roomKick
                smooth[i] = false
            }
        case .stereo:
            for i in 0..<n {
                let u = spot[i]
                let channel = u < 0.42 ? s.left : (u > 0.58 ? s.right : s.mid)
                drives[i] = channel.pulse
                tones[i] = channel.tone
                hits[i] = min(1, channel.kick * 2.5)
                smooth[i] = false
            }
        case .bands:
            // Mirror: lights pair up around the middle, so half as many slices, each shown twice.
            let places = o.mirror ? (n + 1) / 2 : n
            let slices = sliceLevels(s.mid.levels, count: places, dt: dtf)
            for i in 0..<n {
                var r = rank[i]
                if o.mirror {
                    let out = Int(abs(Float(r) - Float(n - 1) / 2))   // 0 in the middle
                    r = o.mirrorFromEnds ? places - 1 - out : out
                }
                let t: Float = places > 1 ? Float(r) / Float(places - 1) : 0
                drives[i] = slices[r].level
                tones[i] = t
                // Bass lights swell and fade slowly, treble lights sparkle; every light gets some of the kick.
                hits[i] = max(slices[r].hit, roomKick * 0.4)
                decays[i] = 0.45 + (0.12 - 0.45) * t
            }
        case .mirror:
            for i in 0..<n {
                let u = spot[i]
                let channel: LightSignals.Channel
                let p: Float
                if o.mirror {
                    // Both halves show the same bars: from the middle out, or from both ends in.
                    channel = s.mid
                    let out = abs(u - 0.5) * 2
                    p = o.mirrorFromEnds ? 1 - out : out
                } else if s.stereoLayout {
                    channel = u < 0.5 ? s.left : s.right
                    p = abs(u - 0.5) * 2   // bass at the center, like the bars around the notch
                } else {
                    channel = s.mid
                    p = u
                }
                drives[i] = Self.level(channel.levels, at: p)
                tones[i] = p
                hits[i] = roomKick * 0.25
                smooth[i] = false
            }
        }

        if o.followVoice {
            // The singer leads: every light rides the voice, with a little of the music underneath.
            for i in 0..<n {
                drives[i] = max(drives[i] * 0.25, s.voice)
                smooth[i] = false
                hits[i] *= 0.5
            }
        }

        for i in 0..<n {
            // Body: follows the music, rising fast and fading at the light's own pace.
            let drive = drives[i] * (1 - rest)
            if !smooth[i] {
                envelope[i] = drive
            } else if drive > envelope[i] {
                envelope[i] += (drive - envelope[i]) * (1 - pow(0.3, dtf * 60))
            } else {
                envelope[i] = max(drive, envelope[i] - dtf / decays[i])
            }

            // Punch: beats kick the brightness up, then it fades quickly.
            flash[i] *= exp(-dtf / 0.14)
            flash[i] = max(flash[i], hits[i] * flashGain * (1 - rest))

            // Color: Barbeat's palette, by frequency or by loudness, or the screen next to the light.
            var target: SIMD3<Float>
            if let screen = palette.ambient(at: spot[i]) {
                target = screen
            } else if palette.byFrequency {
                target = palette.color(at: tones[i])
            } else {
                let intensity = mode == .pulse || mode == .stereo ? drives[i] : envelope[i]
                target = palette.color(at: intensity + (0.4 - intensity) * rest)
            }
            if color.count != n { color = Array(repeating: target, count: n) }
            color[i] += (target - color[i]) * (1 - pow(0.75, dtf * 60))
            if slowColor.count != n { slowColor = color }
            slowColor[i] += (color[i] - slowColor[i]) * Float(1 - exp(-dt / 3))
        }

        updateSparkles(signals: s, options: o, dt: dtf)
        let sparklePeak: Float = o.reduceFlashing ? 0.6 : 1
        let floor = o.baseGlow * (0.7 + 0.3 * (1 - rest))
        for i in 0..<n {
            var b = floor + (1 - floor) * min(1, envelope[i] * 0.8 + flash[i] * 0.7)
            if b < brightness[i] { b = max(b, brightness[i] - maxFall * dtf) }
            // A Moment: its pattern covers the music by `momentMix`, and the sparkles step aside.
            var momentColor: SIMD3<Float>?
            if momentMix > 0.001, let moment {
                let look = momentLook(moment, light: i, lightCount: n, options: o)
                b += (look.brightness - b) * momentMix
                sparkle[i] *= 1 - momentMix
                momentColor = look.color
            }
            // A sparkle lights the light up in white and fades at its own pace, on top of the music.
            var shown = max(b, sparkle[i] * sparklePeak, padFlash * sparklePeak)
            // A light beam on screen next to this light lights it up too, even in a quiet moment.
            let beam = o.beamFlash > 0 ? palette.beam(at: spot[i]) : nil
            if let beam { shown = max(shown, min(1, beam.w * 1.2) * o.beamFlash * (o.reduceFlashing ? 0.6 : 1)) }
            // Safety: a large flash is a rise of 30 points or more from where the light last bottomed out.
            // A light gets at most 3 a second; beyond that it rises only partway (and drops its sparkle).
            lows[i] = min(lows[i], shown)
            if shown - lows[i] >= Self.flashSize {
                rises[i].removeAll { clock - $0 > 1.05 }
                if rises[i].count >= Self.maxFlashesPerSecond {
                    shown = lows[i] + Self.flashSize - 0.01
                    sparkle[i] = 0
                } else {
                    rises[i].append(clock)
                    lows[i] = shown
                }
            }
            brightness[i] = min(b, shown)
            var c = color[i]
            if o.voiceTint > 0.001 {
                // Voice color, spreading out from the middle lights, keeping each light's own brightness.
                let reach = o.voiceTint * 1.05, d = abs(spot[i] - 0.5) * 2
                let t = min(1, max(0, (d - (reach - 0.15)) / 0.15))
                let cover = 1 - t * t * (3 - 2 * t)
                if cover > 0.001 {
                    let level = max(c.x, c.y, c.z), top = max(0.001, max(o.voiceColor.x, o.voiceColor.y, o.voiceColor.z))
                    c = Self.blendKeepingSaturation(c, o.voiceColor * (level / top), cover)
                }
            }
            if let beam {
                let beamColor = SIMD3(beam.x, beam.y, beam.z)
                c = Self.blendKeepingSaturation(c, beamColor, min(1, beam.w * 1.25 * o.beamFlash))
            }
            if let momentColor { c += (momentColor - c) * momentMix }
            let white = max(sparkle[i], padFlash)
            if white > 0 { c += (SIMD3(repeating: 1) - c) * min(1, white * sparklePeak) }
            var level = min(1, shown)
            if quiet > 0.001 {
                // Quiet glow: a steady dim light, in a slowly changing palette color or a fixed white.
                let calm: SIMD3<Float>
                switch o.quietColor {
                case .palette: calm = Self.saturatedFull(slowColor.count == n ? slowColor[i] : c)
                case .white: calm = LightAccentColor.whiteRGB
                case .warm: calm = LightAccentColor.warmRGB
                }
                level += (o.quietBrightness - level) * quiet
                c += (calm - c) * quiet
            }
            level *= 1 - blackout
            out[i] = LightColor(r: c.x, g: c.y, b: c.z, brightness: level * o.maxBrightness)
        }
        return out
    }

    /// Quiet glow: follows how loud the music is and glides between the show and the steady dim glow.
    private func updateQuiet(signals s: LightSignals, options o: Options, dt: Double) {
        let power = s.silence > 0.05 ? 0 : s.level * s.level
        levelPower += (power - levelPower) * Float(1 - exp(-dt / 0.35))
        if o.glowNow {
            quiet += (1 - quiet) * Float(1 - exp(-dt / 0.15))
            return
        }
        guard o.quiet else {
            belowFor = 0
            quiet += (0 - quiet) * Float(1 - exp(-dt / 0.15))
            return
        }
        let db = 10 * log10(max(levelPower, 1e-12))
        belowFor = db < o.quietThresholdDB ? belowFor + dt : 0
        let target: Float = belowFor >= Double(o.quietHold) ? 1 : 0
        // In: over the Fade time. Out: right away, so the first beat back isn't swallowed.
        let tau = target > quiet ? Double(max(0.1, o.quietFade)) / 3 : 0.12
        quiet += (target - quiet) * Float(1 - exp(-dt / tau))
    }

    /// The loudness Quiet glow compares with its line, in dB (for the meter in the Lights window).
    var levelDB: Float { 10 * log10(max(levelPower, 1e-12)) }
    var isQuiet: Bool { quiet > 0.5 }

    /// Moments: starts the one the scheduler (or Try) asks for and runs it. Returns how much it covers the music now (0...1).
    private func updateMoment(signals s: LightSignals, options o: Options, lightCount n: Int, dt: Float) -> Float {
        if let asked = o.forceMoment {
            // Too few lights for it here: the closest thing that works on this device.
            start(n >= asked.minimumLights ? asked : (n >= 2 ? .alternate : .rainbow), options: o)
            momentAsked = asked
            momentRamp = o.forceRamp
        }
        guard moment != nil else { return 0 }
        momentTime += dt
        if o.endMoment {
            momentLength = min(momentLength, momentTime + 0.3)
        } else if let held = o.heldMoment, held == momentAsked {
            // Held: never reaches its end while the pad is down.
            momentLength = max(momentLength, momentTime + 0.5)
        }
        if momentTime >= momentLength {
            moment = nil
            momentAsked = nil
            return 0
        }
        // Fades in over a quarter second and out over the last 0.4 s.
        let fadeIn = min(1, momentTime / 0.25)
        let fadeOut = min(1, (momentLength - momentTime) / 0.4)
        let shape = min(fadeIn, fadeOut)
        return o.momentStrength * shape * shape * (3 - 2 * shape)
    }

    /// The Moment running now, as it was asked for (for the Light Pad).
    var runningMoment: LightMoment? { momentAsked }

    /// The music is playing and loud enough for a Moment (not resting, not in the Quiet glow).
    var isPlaying: Bool { rest < 0.5 && quiet < 0.5 }

    private func start(_ kind: LightMoment, options o: Options) {
        moment = kind
        momentTime = 0
        momentLength = max(0.8, o.momentLength)
    }

    /// One light's brightness and color in a Moment.
    private func momentLook(_ kind: LightMoment, light i: Int, lightCount n: Int, options o: Options)
        -> (brightness: Float, color: SIMD3<Float>) {
        let u = spot[i]
        // Slower with Reduce motion.
        let speed = o.momentSpeed * (o.reduceFlashing ? 0.6 : 1)
        // A build-up's Moment ends twice as fast as it starts (p is the integral of the rising speed).
        let p = momentRamp ? speed * (momentTime + momentTime * momentTime / (2 * max(0.5, momentLength)))
                           : momentTime * speed
        let low: Float = 0.04
        if kind == .rainbow {
            return (max(brightness[i], 0.75), Self.hue(Self.rainbowHue(at: u, time: p)))
        }
        let v = Self.momentValue(kind, at: u, rank: rank[i], lightCount: n, time: p)
        let tint: SIMD3<Float>
        switch o.momentColor {
        case .palette: tint = Self.saturatedFull(color.count == n ? color[i] : SIMD3(1, 1, 1))
        case .white: tint = LightAccentColor.whiteRGB
        case .warm: tint = LightAccentColor.warmRGB
        }
        return (low + (1 - low) * v, tint)
    }

    /// How bright a Moment's pattern is (0...1) at `u` (0 = left, 1 = right) for the light at place `rank`,
    /// `time` seconds in at normal speed. Shared by the lights and the Light Pad's animated buttons.
    static func momentValue(_ kind: LightMoment, at u: Float, rank: Int, lightCount n: Int, time p: Float) -> Float {
        // A spot about one light wide, never thinner than a tenth of the row.
        let width = max(0.1, 0.9 / Float(max(1, n - 1)))
        func spotLight(_ center: Float) -> Float {
            let d = (u - center) / width
            return exp(-d * d)
        }
        switch kind {
        case .chase:
            // Enters on the left, leaves on the right, a pass every 1.25 s, with a short tail behind it.
            let travel = 1 + 2 * width
            let head = (p * 0.8).truncatingRemainder(dividingBy: 1) * travel - width
            let behind = head - u
            return max(spotLight(head), behind > 0 ? exp(-behind / 0.22) * 0.7 : 0)
        case .bounce:
            return spotLight(0.5 - 0.5 * cos(Float.pi * p * 0.8))
        case .ripple:
            let d = abs(u - 0.5) * 2
            let wave = 0.5 + 0.5 * cos(2 * Float.pi * (d * 0.9 - p * 0.9))
            return wave * wave * wave
        case .alternate:
            // Swaps twice a second at normal speed.
            return (rank + Int(p * 2)) % 2 == 0 ? 1 : 0
        case .wave:
            return 0.5 + 0.5 * sin(2 * Float.pi * (u - p * 0.5))
        case .rainbow:
            return 1
        }
    }

    /// Rainbow's hue (0...1) at `u`, `time` seconds in at normal speed.
    static func rainbowHue(at u: Float, time p: Float) -> Float {
        (u * 0.8 + p * 0.3).truncatingRemainder(dividingBy: 1)
    }

    /// A fully saturated rainbow color for `h` (0...1).
    static func hue(_ h: Float) -> SIMD3<Float> {
        let x = h * 6
        let r = min(1, max(0, abs(x - 3) - 1))
        let g = min(1, max(0, 2 - abs(x - 2)))
        let b = min(1, max(0, 2 - abs(x - 4)))
        return SIMD3(r, g, b)
    }

    /// The same color at full strength (its brightest channel at 1), so a dim color isn't shown dimmer twice.
    static func saturatedFull(_ c: SIMD3<Float>) -> SIMD3<Float> {
        let top = c.max()
        return top > 0.001 ? c / top : SIMD3(1, 1, 1)
    }

    /// White sparkles: on each beat a few random lights flash white, then fade out over `sparkleFade` seconds.
    /// Harder beats light more of them, never more than `maxSparkles` at once. With Mirror they come in pairs.
    private func updateSparkles(signals s: LightSignals, options o: Options, dt: Float) {
        let n = count
        let fade = exp(-dt * 3 / max(0.05, o.sparkleFade))   // about 95% gone after the fade time
        for i in 0..<n {
            sparkle[i] *= fade
            if sparkle[i] < 0.02 { sparkle[i] = 0 }
        }

        // A beat: the bass jumps above its recent level. Fires once per hit, on the way up.
        sparkleCooldown -= dt
        let kick = s.mid.kick
        if kick < 0.04 { beatArmed = true }
        guard sparkleCooldown <= 0, rest < 0.5 else { return }
        var strength: Float = 0
        if o.sparkles, beatArmed, kick > 0.05 {
            beatArmed = false
            strength = min(1, kick * 2.5)
        }
        // Voice: a word starting lights sparkles too.
        if o.wordSparkles, s.word > 0 { strength = max(strength, s.word) }
        guard strength > 0 else { return }
        sparkleCooldown = 0.12

        // Places that can sparkle: single lights, or with Mirror the same place counted from both ends.
        let places = o.mirror ? (n + 1) / 2 : n
        func lights(at place: Int) -> [Int] {
            guard o.mirror else { return [byRank[place]] }
            let a = byRank[place], b = byRank[n - 1 - place]
            return a == b ? [a] : [a, b]
        }
        func atFlashLimit(_ light: Int) -> Bool {
            rises[light].filter { clock - $0 <= 1.05 }.count >= Self.maxFlashesPerSecond
        }
        var showing = 0
        var free: [Int] = []
        for place in 0..<places {
            let group = lights(at: place)
            if group.contains(where: { sparkle[$0] > 0.2 }) {
                showing += 1
            } else if !group.contains(where: atFlashLimit) {   // skip lights that already flashed 3 times this second
                free.append(place)
            }
        }
        let limit = min(places, max(1, o.maxSparkles))
        let wanted = max(1, Int((Float(limit) * (0.4 + 0.6 * strength)).rounded()))
        let new = min(free.count, wanted, limit - showing)
        guard new > 0 else { return }
        for place in free.shuffled().prefix(new) {
            for light in lights(at: place) { sparkle[light] = 1 }
        }
    }

    /// Orders the lights from left to right (ties go front to back), and spreads them over the whole width.
    private func layout(_ slots: [LightSlot]) {
        let n = slots.count
        count = n
        let order = slots.indices.sorted { a, b in
            slots[a].x != slots[b].x ? slots[a].x < slots[b].x : slots[a].y < slots[b].y
        }
        rank = Array(repeating: 0, count: n)
        for (r, i) in order.enumerated() { rank[i] = r }
        byRank = order
        sparkle = Array(repeating: 0, count: n)
        let xs = slots.map(\.x)
        let lo = xs.min() ?? -1, hi = xs.max() ?? 1
        spot = slots.map { hi - lo > 0.05 ? Float(($0.x - lo) / (hi - lo)) : 0.5 }
        sliceAverage = Array(repeating: 0, count: n)
        sliceCeiling = Array(repeating: 0.35, count: n)
        sliceFloor = Array(repeating: 0, count: n)
        lows = Array(repeating: 1, count: n)
        rises = Array(repeating: [], count: n)
        envelope = Array(repeating: 0, count: n)
        flash = Array(repeating: 0, count: n)
        brightness = Array(repeating: 0, count: n)
        color = []
        slowColor = []
    }

    /// Splits the bars into `count` frequency slices (bass first). Each slice keeps its own range (its recent
    /// quietest to loudest), so treble lights move as much as bass lights even under a steady wash of sound,
    /// and reports a "hit" when it jumps above its recent level.
    private func sliceLevels(_ levels: [Float], count: Int, dt: Float) -> [(level: Float, hit: Float)] {
        let bands = levels.count
        return (0..<count).map { k in
            guard bands > 0 else { return (0, 0) }
            let i0 = min(bands - 1, k * bands / count)
            let i1 = max(i0 + 1, min(bands, (k + 1) * bands / count))
            var sum: Float = 0, top: Float = 0
            for i in i0..<i1 { sum += levels[i]; top = max(top, levels[i]) }
            let value = 0.5 * sum / Float(i1 - i0) + 0.5 * top
            // Loudest: jumps up with hits, drifts down over several seconds.
            sliceCeiling[k] = max(0.3, max(value, sliceCeiling[k] - 0.06 * dt))
            // Quietest: drops right away, creeps back up over a few seconds.
            sliceFloor[k] = value < sliceFloor[k] ? value : sliceFloor[k] + (value - sliceFloor[k]) * (1 - pow(0.995, dt * 60))
            let span = max(0.2, sliceCeiling[k] - sliceFloor[k])
            let level = pow(min(1, max(0, (value - sliceFloor[k]) / span)), 1.2)
            let hit = min(1, max(0, (level - sliceAverage[k] - 0.05) * 3))
            sliceAverage[k] += (level - sliceAverage[k]) * (1 - pow(0.9, dt * 60))
            return (level, hit)
        }
    }

    /// Blends two colors without passing through grey (teal to gold, say): keeps the blend's hue and brightness
    /// and puts back the saturation the two colors have between them.
    static func blendKeepingSaturation(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> {
        func saturation(_ c: SIMD3<Float>) -> Float {
            let v = c.max()
            return v > 0.0001 ? (v - c.min()) / v : 0
        }
        let mixed = a + (b - a) * t
        let v = mixed.max(), s = saturation(mixed)
        guard v > 0.0001, s > 0.0001 else { return mixed }
        let want = saturation(a) + (saturation(b) - saturation(a)) * t
        let out = SIMD3<Float>(repeating: v) - (SIMD3<Float>(repeating: v) - mixed) * (want / s)
        return out.clamped(lowerBound: SIMD3<Float>(repeating: 0), upperBound: SIMD3<Float>(repeating: v))
    }

    /// A bar height at `p` (0 = bass ... 1 = treble), blended between neighbouring bars.
    static func level(_ levels: [Float], at p: Float) -> Float {
        guard levels.count > 1 else { return levels.first ?? 0 }
        let x = min(1, max(0, p)) * Float(levels.count - 1)
        let i = min(levels.count - 2, Int(x))
        let f = x - Float(i)
        return levels[i] * (1 - f) + levels[i + 1] * f
    }
}

/// Decides when the next Moment comes and which one, once for all devices so they run it together.
final class MomentScheduler {
    private var countdown: Float = 20
    private var waiting: Float = 0
    private var armed = true
    private var last: LightMoment?
    private var since: Float = 0                     // seconds since the last Moment (Automatic)
    private var queued: MusicChange?                 // heard, waiting for a beat
    private var queuedDebug = ""
    /// What the detector measured when it heard `lastChange` (for the log).
    private(set) var lastDebug = ""
    let changes = MusicChangeDetector()
    /// The change that picked the last Moment (for the log), nil for a timed one.
    private(set) var lastChange: MusicChange?
    /// The last Moment speeds up as it goes.
    private(set) var lastRamps = false

    /// Call once a frame. Returns a Moment to start now, if it's time. `lightCount`: the most lights on any device.
    func tick(signals s: LightSignals, options o: Options, lightCount: Int, playing: Bool,
              bpm: Float = 0, tempoSure: Bool = false, quickBPM: Float = 0, quickSure: Float = 0,
              dt: Float) -> LightMoment? {
        let kick = s.mid.kick
        if kick < 0.04 { armed = true }
        let beat = armed && kick > 0.05
        if beat { armed = false }
        let heard = o.moments && o.momentAutomatic
            ? changes.update(levels: s.mid.levels, rms: s.level, bpm: bpm, tempoSure: tempoSure, quickBPM: quickBPM,
                             quickSure: quickSure, playing: s.silence < 1, dt: Double(dt))
            : nil
        guard o.moments, playing, lightCount > 0 else {
            waiting = 0
            queued = nil
            return nil
        }
        let fits = o.momentKinds.filter { lightCount >= $0.minimumLights }
        guard !fits.isEmpty else { return nil }

        if o.momentAutomatic {
            since += dt
            let gap = max(o.momentEveryMin, o.momentLength + 1)
            // A drop after a build-up's or breakdown's Moment is the payoff: it takes over at once (after 1.5 s).
            let payoff = heard == .drop && (lastChange == .buildUp || lastChange == .breakdown) && since >= 1.5
            if let heard, since >= gap || payoff { queued = heard; queuedDebug = changes.debug; waiting = 0 }
            var change = queued
            if change == nil {
                // Nothing happened for the longest wait: one anyway, so the lights never go a whole song without.
                guard since >= max(gap, o.momentEveryMax) else { return nil }
            }
            // Drops and tempo shifts land on a beat; a build-up or breakdown is already under way, so it starts now.
            if change == .drop || change == .tempoShift || change == nil {
                waiting += dt
                guard !o.momentOnBeat || beat || waiting > (change == nil ? 4 : 0.6) else { return nil }
            }
            waiting = 0
            queued = nil
            since = 0
            lastChange = change
            lastDebug = queuedDebug
            lastRamps = change?.ramps ?? false
            var pick: LightMoment?
            if let wanted = change?.moments {
                pick = wanted.first { fits.contains($0) && $0 != last } ?? wanted.first { fits.contains($0) }
            }
            if pick == nil {
                var choices = fits.filter { $0 != last }
                if choices.isEmpty { choices = fits }
                pick = choices.randomElement()
                change = nil
            }
            last = pick
            return pick
        }

        countdown -= dt
        guard countdown <= 0 else { return nil }
        // On a beat if asked (giving up after 4 s of waiting), so it lands with the music.
        waiting += dt
        guard !o.momentOnBeat || beat || waiting > 4 else { return nil }
        waiting = 0
        countdown = max(o.momentLength + 2, Float.random(in: o.momentEveryMin...max(o.momentEveryMin, o.momentEveryMax)))
        var choices = fits.filter { $0 != last }
        if choices.isEmpty { choices = fits }
        last = choices.randomElement()
        lastChange = nil
        lastRamps = false
        return last
    }

    /// Try: pushes the next automatic one back, so they don't come right after each other.
    func tried(_ o: Options) {
        countdown = max(countdown, o.momentLength + o.momentEveryMin)
        since = 0
    }

    typealias Options = LightShow.Options
}

extension LightSignals {
    /// Copies what the lights need from the analyzer (call on the render loop's thread).
    init(analyzer: SpectrumAnalyzer, silence: Double, stereoLayout: Bool) {
        func channel(_ set: BandSet) -> Channel {
            Channel(pulse: set.pulse, tone: set.tone, kick: set.kick, levels: set.levels)
        }
        self.init(mid: channel(analyzer.mid), left: channel(analyzer.left), right: channel(analyzer.right),
                  silence: silence, level: analyzer.rms, stereoLayout: stereoLayout)
    }
}
