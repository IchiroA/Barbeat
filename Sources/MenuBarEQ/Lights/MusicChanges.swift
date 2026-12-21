// Barbeat · Ichiro Ashihara (@IchiroA) · MIT License
import Foundation

/// A change in the music worth marking with a Moment (Automatic timing).
enum MusicChange: String {
    /// Loudness and the highs climb for a few seconds (a riser, a snare roll, a crescendo).
    case buildUp = "build-up"
    /// The bass and the energy come crashing back in, after a build-up or a breakdown, or out of nowhere.
    case drop
    /// The bass and the kick drop out while the music goes on.
    case breakdown
    /// The tempo settles on a new BPM.
    case tempoShift = "tempo shift"

    /// Which Moments suit it, best first.
    var moments: [LightMoment] {
        switch self {
        case .buildUp: return [.chase, .wave, .bounce]
        case .drop: return [.ripple, .rainbow, .alternate]
        case .breakdown: return [.wave, .alternate, .rainbow]
        case .tempoShift: return [.bounce, .chase, .alternate]
        }
    }

    /// Build-ups speed up as they go, like the music.
    var ramps: Bool { self == .buildUp }
}

/// Listens for the big changes in a song: build-ups, drops, breakdowns and tempo shifts.
///
/// Every frame it takes the bar heights (bass first), the loudness and the beat clock. It keeps a 16 s history at
/// 10 samples a second of loudness (dB), bass and highs, and compares the last moment with the bars before it:
/// - Breakdown: the bass over the last 1.5 s falls under 40% of what it was over the 4 to 12 s before.
/// - Drop: the bass over the last 0.5 s is at least twice the 3 s before it, and the music got louder (or was
///   just in a breakdown or a build-up).
/// - Build-up: loudness has risen steadily for 6 s (fitted slope) and the highs rose with it.
/// - Tempo shift: a sure tempo more than 4% away from the one held for 20 s (other readings of the same beat
///   ignored), heard in the last 8 beats (see `tempoChange`).
///
/// It only reports a change once, and re-arms when the music settles. Foundation only, for the tuning harness.
final class MusicChangeDetector {
    private static let rate = 10.0                  // history samples per second
    private static let seconds = 16.0
    private let length = Int(MusicChangeDetector.rate * MusicChangeDetector.seconds)
    private var loud: [Float]                         // dB
    private var bass: [Float]
    private var highs: [Float]
    private var head = 0
    private var filled = 0
    private var pending: Double = 0
    private var sumLoud: Float = 0, sumBass: Float = 0, sumHighs: Float = 0, count: Float = 0

    // States, so each change is reported once.
    private var inBreakdown = false
    private var breakdownHold: Double = 0
    private var building = false
    private var buildHold: Double = 0
    private var sinceBuild: Double = .infinity       // seconds since a build-up or breakdown ended or was seen
    private var sinceDrop: Double = .infinity
    private var heldBPM: Float = 0
    private var newBPMTime: Double = 0
    private var playingTime: Double = 0
    private var heldTime: Double = 0                 // how long the held tempo has held
    private var quickTime: Double = 0                // how long the quick reading has stood at a new tempo
    private var quickCandidate: Float = 0
    private var sinceQuickShift: Double = .infinity  // the clock is still catching up with a quick call

    /// What it measured last (for the tuning harness and the log).
    private(set) var debug = ""

    init() {
        loud = [Float](repeating: -60, count: length)
        bass = [Float](repeating: 0, count: length)
        highs = [Float](repeating: 0, count: length)
    }

    func reset() {
        loud = [Float](repeating: -60, count: length)
        bass = [Float](repeating: 0, count: length)
        highs = [Float](repeating: 0, count: length)
        head = 0; filled = 0; pending = 0
        sumLoud = 0; sumBass = 0; sumHighs = 0; count = 0
        inBreakdown = false; breakdownHold = 0; building = false; buildHold = 0
        sinceBuild = .infinity; sinceDrop = .infinity; heldBPM = 0; newBPMTime = 0; playingTime = 0; heldTime = 0
        quickTime = 0; quickCandidate = 0; sinceQuickShift = .infinity
    }

    /// One frame. `levels`: bar heights, bass first. `rms`: loudness of the samples. Returns a change heard now.
    /// `quickBPM`/`quickSure`: the beat clock's quick reading of the last 8 beats (0 = none).
    func update(levels: [Float], rms: Float, bpm: Float, tempoSure: Bool, quickBPM: Float = 0, quickSure: Float = 0,
                playing: Bool, dt: Double) -> MusicChange? {
        guard playing, levels.count >= 6 else {
            // A pause between songs: start over, so the next song's start isn't a "drop".
            if playingTime > 0 { reset() }
            return nil
        }
        playingTime += dt
        sinceBuild += dt
        sinceDrop += dt

        let n = levels.count
        let low = max(1, n / 6)
        var b: Float = 0
        for i in 0..<low { b += levels[i] }
        var h: Float = 0
        for i in (n - n / 3)..<n { h += levels[i] }
        sumBass += b / Float(low)
        sumHighs += h / Float(n / 3)
        sumLoud += 20 * log10(max(rms, 1e-5))
        count += 1
        pending += dt
        var change: MusicChange?
        while pending >= 1 / Self.rate {
            pending -= 1 / Self.rate
            push(loud: sumLoud / count, bass: sumBass / count, highs: sumHighs / count)
            if change == nil { change = judge(dt: 1 / Self.rate) }
        }
        // In a breakdown or build-up the beat clock is guessing (no kick), so its tempo isn't news.
        let steady = !inBreakdown && !building && sinceBuild > 4
        if let tempo = tempoChange(bpm: bpm, sure: tempoSure && steady, quickBPM: quickBPM,
                                   quickSure: steady ? quickSure : 0, dt: dt), change == nil { change = tempo }
        return change
    }

    private func push(loud l: Float, bass b: Float, highs h: Float) {
        loud[head] = l; bass[head] = b; highs[head] = h
        head = (head + 1) % length
        filled = min(length, filled + 1)
        sumLoud = 0; sumBass = 0; sumHighs = 0; count = 0
    }

    /// The mean of samples from `from` to `to` seconds ago.
    private func mean(_ values: [Float], from: Double, to: Double) -> Float {
        let a = Int(from * Self.rate), z = min(filled, Int(to * Self.rate))
        guard z > a else { return 0 }
        var sum: Float = 0
        for k in a..<z { sum += values[(head - 1 - k + length * 2) % length] }
        return sum / Float(z - a)
    }

    /// Fitted slope (per second) of the last `seconds`.
    private func slope(_ values: [Float], seconds: Double) -> Float {
        let m = min(filled, Int(seconds * Self.rate))
        guard m >= 10 else { return 0 }
        var sx: Float = 0, sy: Float = 0, sxx: Float = 0, sxy: Float = 0
        for k in 0..<m {
            let x = -Float(k) / Float(Self.rate)
            let y = values[(head - 1 - k + length * 2) % length]
            sx += x; sy += y; sxx += x * x; sxy += x * y
        }
        let fm = Float(m)
        let d = fm * sxx - sx * sx
        return d == 0 ? 0 : (fm * sxy - sx * sy) / d
    }

    private func judge(dt: Double) -> MusicChange? {
        // Needs some of the song first, to know what "normal" is.
        guard filled >= Int(6 * Self.rate) else { return nil }
        let bassNow = mean(bass, from: 0, to: 1.5)
        let bassBefore = mean(bass, from: 4, to: 12)
        let bassBurst = mean(bass, from: 0, to: 0.5)
        let bassJustBefore = mean(bass, from: 0.5, to: 3.5)
        let loudBurst = mean(loud, from: 0, to: 0.5)
        let loudJustBefore = mean(loud, from: 0.5, to: 3.5)
        let loudSlope = slope(loud, seconds: 6)
        let highSlope = slope(highs, seconds: 6)
        debug = String(format: "bass %.2f/%.2f burst %.2f/%.2f loud %+.1f dB slope %+.2f dB/s highs %+.3f/s",
                       bassNow, bassBefore, bassBurst, bassJustBefore, loudBurst - loudJustBefore, loudSlope, highSlope)

        // Drop: the bass comes back hard. After a breakdown or build-up it needs less to count.
        let primed = inBreakdown || building || sinceBuild < 6 || breakdownHold > 0.5
        let jump = bassBurst > max(0.25, bassJustBefore * (primed ? 1.6 : 2.2))
            && loudBurst - loudJustBefore > (primed ? 1.5 : 4)
        // …or the whole band lifts at once (a chorus coming in): much louder, with more bass.
        let lift = loudBurst - loudJustBefore > 5 && bassBurst > max(0.2, bassJustBefore * 1.25)
        if jump || lift, sinceDrop > 8 {
            inBreakdown = false
            building = false
            buildHold = 0
            breakdownHold = 0
            sinceDrop = 0
            sinceBuild = .infinity
            return .drop
        }

        // Breakdown: the bass falls away for a while, after a stretch that had it.
        if !inBreakdown {
            if bassBefore > 0.2, bassNow < bassBefore * 0.4 {
                breakdownHold += dt
                // 2.5 s, so a one-bar stop before the band comes back in counts as a drop, not a breakdown.
                if breakdownHold >= 2.5, sinceDrop > 6 {
                    inBreakdown = true
                    sinceBuild = 0
                    return .breakdown
                }
            } else {
                breakdownHold = 0
            }
        } else {
            sinceBuild = 0
            if bassNow > bassBefore * 0.7 || bassNow > 0.35 { inBreakdown = false }
        }

        // Build-up: getting steadily louder and brighter.
        if !building {
            if loudSlope > 0.7, highSlope > 0.015 {
                buildHold += dt
                if buildHold >= 1.5, sinceDrop > 6 {
                    building = true
                    sinceBuild = 0
                    return .buildUp
                }
            } else {
                buildHold = 0
            }
        } else {
            sinceBuild = 0
            if loudSlope < 0.1 { building = false; buildHold = 0 }
        }
        return nil
    }

    /// Half, double, 2/3, 3/2, 3/4 and 4/3 time are the same beat read another way (the clock flips between them on
    /// live and busy songs), not a new tempo.
    private static func isNewTempo(_ ratio: Float) -> Bool {
        let readings: [Float] = [2, 0.5, 1.5, 2.0 / 3, 0.75, 4.0 / 3]
        return abs(ratio - 1) > 0.04 && abs(ratio - 1) < 0.3 && !readings.contains { abs(ratio / $0 - 1) < 0.025 }
    }

    /// Two ways to hear a new tempo, whichever is first:
    /// - Quick: the clock's reading of the last 8 beats stands at a new tempo for 4 beats (of the old tempo, 1.2 to
    ///   4 s). Counted in beats, so fast music answers sooner: about 4 s from 140 BPM, 7 s from 80 BPM.
    /// - Slow (the most it takes, about 10 s): the clock itself settles on the new tempo and keeps it for 4 s.
    private func tempoChange(bpm: Float, sure: Bool, quickBPM: Float, quickSure: Float, dt: Double) -> MusicChange? {
        sinceQuickShift += dt
        if heldBPM > 0, heldTime > 20, playingTime > 20, quickSure >= 0.6, quickBPM > 0,
           Self.isNewTempo(quickBPM / heldBPM) {
            if quickCandidate > 0, abs(quickBPM / quickCandidate - 1) < 0.03 {
                quickTime += dt
            } else {
                quickCandidate = quickBPM
                quickTime = 0
            }
            if quickTime >= Double(min(4, max(1.2, 4 * 60 / heldBPM))) {
                heldBPM = quickBPM
                heldTime = 0
                quickTime = 0
                quickCandidate = 0
                newBPMTime = 0
                sinceQuickShift = 0
                return .tempoShift
            }
        } else {
            quickTime = 0
            quickCandidate = 0
        }
        // After a quick call the clock still reads the old tempo for a few seconds: that's not a change back.
        guard sinceQuickShift > 12 else {
            if sure, bpm > 0, abs(bpm / heldBPM - 1) <= 0.04 { heldTime += dt }
            return nil
        }
        guard sure, bpm > 0 else { newBPMTime = 0; return nil }
        // Coming back from a breakdown: whatever the tempo is now is the song's tempo.
        if heldBPM > 0, sinceBuild.isFinite, sinceBuild < 8 { heldBPM = bpm; heldTime = 0; return nil }
        guard heldBPM > 0 else { heldBPM = bpm; heldTime = 0; return nil }
        let ratio = bpm / heldBPM
        if Self.isNewTempo(ratio) {
            newBPMTime += dt
            if newBPMTime >= 4 {
                // Only news if the old tempo held a good while (not a clock still making up its mind).
                let news = heldTime > 20 && playingTime > 20
                heldBPM = bpm
                heldTime = 0
                newBPMTime = 0
                return news ? .tempoShift : nil
            }
        } else if abs(ratio - 1) <= 0.04 {
            newBPMTime = 0
            heldTime += dt
            heldBPM += (bpm - heldBPM) * Float(min(1, dt / 4))
        } else {
            // A far-off or flipped reading: the clock isn't sure what it hears, so the held tempo isn't proven either.
            newBPMTime = 0
            heldTime = max(0, heldTime - dt * 2)
        }
        return nil
    }
}
