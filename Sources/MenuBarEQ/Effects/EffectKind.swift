// Part of Barbeat, by Ichiro Ashihara (@IchiroA). MIT License.
import Foundation
import Metal

/// The effects on the Effects Pad, in order (keys 1, 2, …).
enum EffectKind: String, CaseIterable, Identifiable {
    case kaleidoscope, liquid, club
    var id: String { rawValue }

    var title: String {
        switch self {
        case .kaleidoscope: return "Kaleidoscope"
        case .liquid: return "Liquid"
        case .club: return "Club"
        }
    }

    var help: String {
        switch self {
        case .kaleidoscope: return "Your screen in mirrors that turn with the music."
        case .liquid: return "Your screen turns to water, and every beat drops a ripple in it."
        case .club: return "A nightclub where the crowd, the lights and the cameras follow the music."
        }
    }

    /// Bends what's on the screen (and so needs Screen Recording).
    var usesScreen: Bool { self != .club }

    /// How much its bright parts glow.
    var glow: Float { self == .club ? 0.55 : 0 }

    struct Slider: Identifiable {
        let id: String
        let title: String
        let start: Double
        let help: String
    }

    /// Its sliders, 0...1. (The kaleidoscope has its own.)
    var sliders: [Slider] {
        switch self {
        case .kaleidoscope: return []
        case .liquid: return [
            Slider(id: "ripples", title: "Beat ripples", start: 0.6, help: "How hard each beat hits the water."),
            Slider(id: "waves", title: "Waves", start: 0.5, help: "How wavy the water is between beats."),
            Slider(id: "speed", title: "Speed", start: 0.4, help: "How fast the waves run."),
        ]
        case .club: return [
            Slider(id: "crowd", title: "Crowd", start: 0.5, help: "How many people came out tonight."),
            Slider(id: "haze", title: "Haze", start: 0.5, help: "How thick the smoke is, so how solid the beams look."),
            Slider(id: "lasers", title: "Lasers", start: 0.35, help: "How much of the time the lasers are on. Drops get them first, then build-ups and fast beats."),
            Slider(id: "co2", title: "CO2 jets", start: 0.3, help: "How often the CO2 goes off. It waits for a drop the song built up to, then rests."),
            Slider(id: "cuts", title: "Camera cuts", start: 0.5, help: "How often the camera changes on Auto."),
        ]
        }
    }

    /// The stage's effect. The kaleidoscope runs by itself.
    func make(device: MTLDevice) -> StageEffect? {
        switch self {
        case .kaleidoscope: return nil
        case .liquid: return LiquidEffect(device: device)
        case .club: return ClubEffect(device: device)
        }
    }
}
