// Barbeat · Ichiro Ashihara (@IchiroA) · MIT License
import Foundation

/// How the screen edge glow is drawn.
enum EdgeGlowLook: String, CaseIterable, Identifiable {
    case soft, neon, comets
    var id: String { rawValue }

    var title: String {
        switch self {
        case .soft: return "Soft"
        case .neon: return "Neon frame"
        case .comets: return "Comets"
        }
    }

    var subtitle: String {
        switch self {
        case .soft: return "A haze that fades in from the edges, brighter where the music is."
        case .neon: return "A bright tube of light just inside the edges, like an LED strip, glowing with the music."
        case .comets: return "Lights race up the sides from the bottom, leaving tails. With a steady beat they surge on every beat."
        }
    }

    var shaderIndex: Int {
        switch self {
        case .soft: return 0
        case .neon: return 1
        case .comets: return 2
        }
    }
}

/// Where the edge glow takes its colors from.
enum EdgeGlowColors: String, CaseIterable, Identifiable {
    /// The menu bar's colors (Screen colors included, when they're on).
    case bars
    /// A palette of its own.
    case palette
    /// One color.
    case single
    var id: String { rawValue }

    var title: String {
        switch self {
        case .bars: return "Same as the bars"
        case .palette: return "Own palette"
        case .single: return "One color"
        }
    }
}

/// What picks the color at each spot of the edge glow.
enum EdgeGlowColorBy: String, CaseIterable, Identifiable {
    /// The palette decides, as in the menu bar: by height (Classic, Fire…) or by frequency (Neon, Spectrum).
    case auto
    /// The place along the edge (bass at the bottom middle, treble at the top corners).
    case place
    /// How loud it is there.
    case loudness
    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Automatic"
        case .place: return "Along the edge"
        case .loudness: return "Loudness"
        }
    }
}

/// Comets: how far they are on their way up the sides (0...1 of a lap, from the bottom middle to the top middle).
/// Shared by every edge window and screen, so a comet carries on from one window into the next.
/// With the beat clock sure of the beat, each beat moves them an eighth of a lap, most of it right after the beat;
/// without a steady beat they glide at a speed that follows the loudness.
final class EdgeGlowMotion {
    static let shared = EdgeGlowMotion()

    /// Where the comets are, 0...1 of a lap.
    private(set) var progress: Double = 0
    /// Beats for one lap. With two comets a side, one passes each spot every half lap.
    static let beatsPerLap = 8.0
    private var lastPhase: Float = 0

    func update(tempo: BeatTracker, loudness: Float, dt: Double) {
        if tempo.confidence >= BeatTracker.sure, tempo.bpm > 0 {
            var step = Double(Self.surge(tempo.phase) - Self.surge(lastPhase))
            // The phase starts again at each beat; a small step back is the clock nudging into line, not a beat.
            if tempo.phase < lastPhase - 0.5 { step += 1 }
            progress += min(max(step, 0), 0.5) / Self.beatsPerLap
        } else {
            progress += dt * Double(0.04 + 0.22 * min(1, max(0, loudness)))
        }
        lastPhase = tempo.phase
        progress = progress.truncatingRemainder(dividingBy: 1)
    }

    /// How much of one beat's move is done at `phase`: quick right after the beat, easing off before the next.
    private static func surge(_ phase: Float) -> Float {
        let p = min(1, max(0, phase))
        let eased = 1 - (1 - p) * (1 - p) * (1 - p)
        return 0.35 * p + 0.65 * eased
    }
}
