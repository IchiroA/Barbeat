// Part of Barbeat, by Ichiro Ashihara (@IchiroA). MIT License.
import Foundation
import simd

/// Where the song is, for effects that tell a story (the club's lights, crowd and cameras).
enum MusicSection: String {
    case calm, groove, buildUp, drop, breakdown
}

/// Everything an effect knows about the music in one frame. Effects never look at the audio themselves.
struct MusicFrame {
    static let bandCount = 32

    /// Seconds since the last frame, and since the show started.
    var dt: Float = 1 / 60
    var time: Double = 0
    /// Beats since the show started. Never runs backwards; a whole number is a beat, and bars start at multiples of 4
    /// (a drop starts a new bar).
    var beat: Double = 0
    var bpm: Float = 120
    /// The beat clock is sure of the tempo (otherwise `beat` coasts along).
    var sure = false

    // How much is going on in each range, 0...1, and overall.
    var bass: Float = 0
    var mids: Float = 0
    var highs: Float = 0
    var loudness: Float = 0
    /// Slow (a few seconds): how big the music is right now.
    var energy: Float = 0
    /// 1 on a hit, fading. At most three a second, whatever the music does: the only thing an effect may flash with.
    var flash: Float = 0
    /// Climbs from 0 to 1 through a build-up.
    var tension: Float = 0
    /// The singer, if the voice effect is on.
    var voice: Float = 0
    /// 1 while something plays, fading to 0 in silence.
    var presence: Float = 0

    var section = MusicSection.calm
    /// Beats since the section started.
    var sectionBeats: Double = 0
    /// Goes up by one at every drop.
    var drops = 0

    /// The spectrum, bass first, and Barbeat's palette.
    var bands = [Float](repeating: 0, count: MusicFrame.bandCount)
    var palette: [SIMD3<Float>] = [SIMD3(0, 0.9, 1), SIMD3(0.3, 0.4, 1), SIMD3(0.7, 0.3, 1), SIMD3(1, 0.2, 0.75)]

    /// 0 at the start of a beat, up to 1.
    var phase: Float { Float(beat - beat.rounded(.down)) }
}

/// Lets a flash through at most three times a second (the usual limit for photosensitive viewers).
struct FlashLimiter {
    static let gap = 0.34
    private var last = -Double.infinity

    mutating func allow(at time: Double) -> Bool {
        guard time - last >= Self.gap else { return false }
        last = time
        return true
    }
}

/// Turns the analyzer, the beat clock and the music changes into `MusicFrame`s.
final class MusicDirector {
    private let changes = MusicChangeDetector()
    private var frame = MusicFrame()
    private var limiter = FlashLimiter()
    private var sectionStart = 0.0
    private var beatOffset = 0.0
    private var position = 0.0
    private var usualBass: Float = 0.4
    private var slowBass: Float = 0.4
    private var lastWhole = 0.0
    private var silence = Double.infinity

    /// The last change heard (for the log).
    private(set) var lastChange: MusicChange?

    func update(bands mid: BandSet, rms: Float, tempo: BeatTracker, voice: Float, palette: [SIMD3<Float>],
                reduceMotion: Bool, dt: Double) -> MusicFrame {
        let d = Float(dt)
        let levels = mid.levels
        silence = rms > 0.0005 ? 0 : silence + dt
        let playing = silence < 1.2
        frame.dt = d
        frame.time += dt
        frame.palette = palette
        frame.voice = voice
        ease(&frame.presence, to: playing ? 1 : 0, up: 0.5, down: 1.2, d)

        // The ranges: quick to rise, slower to fall.
        let n = levels.count
        if n >= 6 {
            func mean(_ from: Int, _ to: Int) -> Float { levels[from..<to].reduce(0, +) / Float(to - from) }
            ease(&frame.bass, to: mean(0, n / 6), up: 0.02, down: 0.16, d)
            ease(&frame.mids, to: mean(n / 6, n * 2 / 3), up: 0.03, down: 0.2, d)
            ease(&frame.highs, to: mean(n * 2 / 3, n), up: 0.02, down: 0.14, d)
            for i in 0..<MusicFrame.bandCount {
                let a = i * n / MusicFrame.bandCount, b = max(a + 1, (i + 1) * n / MusicFrame.bandCount)
                ease(&frame.bands[i], to: levels[a..<min(b, n)].max() ?? 0, up: 0.02, down: 0.12, d)
            }
        }
        ease(&frame.loudness, to: playing ? min(1, mid.pulse) : 0, up: 0.05, down: 0.25, d)

        // The beat: runs at the clock's tempo and leans gently toward its phase, so nothing that dances to it jumps.
        frame.sure = tempo.confidence >= BeatTracker.sure && tempo.bpm > 0
        let goal: Float = tempo.bpm > 0 ? tempo.bpm : 112
        ease(&frame.bpm, to: goal, up: 0.4, down: 0.4, d)
        var step = Double(frame.bpm) / 60 * dt * Double(playing ? 1 : 0.5)
        if frame.sure {
            var off = Double(tempo.phase) - (position - position.rounded(.down))
            off -= off.rounded()
            step = max(step * 0.35, min(step * 2.2, step + off * min(1, dt * 5)))
        }
        position += step

        followSections(mid: mid, rms: rms, tempo: tempo, playing: playing, dt: dt)
        frame.beat = position - beatOffset
        frame.sectionBeats = position - sectionStart

        // Flashes: on beats while the tempo is known, otherwise on bass hits.
        frame.flash *= exp(-d / 0.13)
        let whole = position.rounded(.down)
        let hit = frame.sure ? whole != lastWhole : mid.kick > 0.25
        lastWhole = whole
        if playing, hit, limiter.allow(at: frame.time) {
            frame.flash = max(frame.flash, (0.35 + 0.65 * max(frame.bass, mid.kick)) * (reduceMotion ? 0.3 : 1))
        }
        return frame
    }

    private func followSections(mid: BandSet, rms: Float, tempo: BeatTracker, playing: Bool, dt: Double) {
        let d = Float(dt)
        ease(&slowBass, to: frame.bass, up: 0.8, down: 0.8, d)
        if frame.section != .breakdown, playing { ease(&usualBass, to: slowBass, up: 4, down: 12, d) }

        let change = changes.update(levels: mid.levels, rms: rms, bpm: tempo.bpm, tempoSure: frame.sure,
                                    quickBPM: tempo.quickBPM, quickSure: tempo.quickSure, playing: playing, dt: dt)
        if let change { lastChange = change }
        let age = position - sectionStart
        switch change {
        case .drop:
            // The drop is the "one": bars count from here.
            beatOffset = position - ((position - beatOffset) / 4).rounded(.up) * 4
            frame.drops += 1
            enter(.drop)
        case .buildUp where frame.section != .drop || age > 8: enter(.buildUp)
        case .breakdown: enter(.breakdown)
        default:
            switch frame.section {
            case .drop where age > 32: enter(.groove)
            case .buildUp where age > 32: enter(.groove)
            // The bass is back without a proper drop.
            case .breakdown where age > 4 && slowBass > usualBass * 0.75: enter(.groove)
            case .calm where playing && frame.loudness > 0.12 && age > 2: enter(.groove)
            case .groove where !playing: enter(.calm)
            case .drop where !playing, .buildUp where !playing, .breakdown where !playing: enter(.calm)
            default: break
            }
        }
        let tension: Float = frame.section == .buildUp ? min(1, Float((position - sectionStart) / 16)) : 0
        ease(&frame.tension, to: tension, up: 0.3, down: 0.25, d)

        let base = min(1, 0.55 * slowBass + 0.35 * frame.mids + 0.45 * frame.loudness)
        let goal: Float
        switch frame.section {
        case .calm: goal = base * 0.4
        case .groove: goal = base
        case .buildUp: goal = max(base, 0.45 + 0.45 * frame.tension)
        case .drop: goal = max(0.8, base * 1.25)
        case .breakdown: goal = base * 0.55
        }
        ease(&frame.energy, to: min(1, goal) * frame.presence, up: frame.section == .drop ? 0.25 : 1.2, down: 1.6, d)
    }

    private func enter(_ section: MusicSection) {
        frame.section = section
        sectionStart = position
    }
}

/// Moves `value` toward `goal`, with separate times (in seconds) for rising and falling.
@inline(__always)
func ease(_ value: inout Float, to goal: Float, up: Float, down: Float, _ dt: Float) {
    value += (goal - value) * (1 - exp(-dt / (goal > value ? up : down)))
}

/// Small repeatable random numbers, so the same crowd turns up every night.
struct Dice {
    private var state: UInt64
    init(_ seed: Int) { state = UInt64(truncatingIfNeeded: seed) &* 0x9E37_79B9_7F4A_7C15 &+ 0x1234_5678_9ABC_DEF1 }

    mutating func next() -> Float {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Float((z ^ (z >> 31)) >> 40) / Float(1 << 24)
    }
    mutating func next(_ range: ClosedRange<Float>) -> Float { range.lowerBound + (range.upperBound - range.lowerBound) * next() }
    mutating func chance(_ p: Float) -> Bool { next() < p }
}
