// Part of Barbeat, by Ichiro Ashihara (@IchiroA). MIT License.
import Foundation
import Metal

/// The effects on the Effects Pad, in order (keys 1 to 9).
enum EffectKind: String, CaseIterable, Identifiable {
    case kaleidoscope, liquid, club, mosaic, neon, comic, glass, echo, remix
    var id: String { rawValue }

    var title: String {
        switch self {
        case .kaleidoscope: return "Kaleidoscope"
        case .liquid: return "Liquid"
        case .club: return "Club"
        case .mosaic: return "Mosaic"
        case .neon: return "Neon lines"
        case .comic: return "Comic dots"
        case .glass: return "Broken glass"
        case .echo: return "Echo"
        case .remix: return "Remix"
        }
    }

    var help: String {
        switch self {
        case .kaleidoscope: return "Your screen in mirrors that turn with the music."
        case .liquid: return "Your screen turns to water, and every beat drops a ripple in it."
        case .club: return "A nightclub where the crowd, the lights and the cameras follow the music."
        case .mosaic: return "Your screen shrinks into tiles, and the tiles become your screen again."
        case .neon: return "Only the outlines of your screen, in light."
        case .comic: return "Your screen printed in ink dots that swell with the bass."
        case .glass: return "Your screen in shards that jump apart on the beat."
        case .echo: return "Everything bright leaves glowing copies that drift away."
        case .remix: return "Mixes the effects you tick. Each comes in when the music calls it."
        }
    }

    /// Bends what's on the screen (and so needs Screen Recording). For Remix it depends on what's ticked.
    var usesScreen: Bool { self != .club }

    /// How much its bright parts glow.
    var glow: Float { self == .club ? 0.55 : 0 }

    struct Slider: Identifiable {
        let id: String
        let title: String
        let start: Double
        let help: String
    }

    private var hit: Slider { Slider(id: "hit", title: "Beat", start: 0.6, help: "How hard each beat hits the picture.") }

    /// Its sliders, 0...1. (The kaleidoscope and Remix have their own.)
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
            Slider(id: "sideLasers", title: "Side lasers", start: 0.4, help: "How much of the time the two lasers on the balconies fire at each other across the room."),
            Slider(id: "mirrors", title: "Mirrors", start: 0.5, help: "How many bounce mirrors hang in the room. Beams from the Lasers and the Side lasers zigzag between them, so one of those has to be on."),
            Slider(id: "co2", title: "CO2 jets", start: 0.3, help: "How often the CO2 goes off. It waits for a drop the song built up to, then rests."),
            Slider(id: "cuts", title: "Camera cuts", start: 0.5, help: "How often the camera changes on Auto."),
            Slider(id: "beatZoom", title: "Beat Zoom", start: 0.35, help: "How hard the camera punches in on each beat."),
        ]
        case .mosaic: return [
            Slider(id: "tiles", title: "Tiles", start: 0.5, help: "How many tiles the picture is made of."),
            Slider(id: "zoom", title: "Zoom speed", start: 0.5, help: "How fast it zooms out: 16 bars for the whole way at the lowest, 1 bar at the highest."),
            hit,
        ]
        case .neon: return [
            Slider(id: "lines", title: "Line width", start: 0.5, help: "How thick the lines are."),
            Slider(id: "glow", title: "Glow", start: 0.5, help: "How much light they give off."),
            hit,
        ]
        case .comic: return [
            Slider(id: "dots", title: "Dot size", start: 0.5, help: "From fine print to a poster up close."),
            Slider(id: "color", title: "Color", start: 0.5, help: "From black and white to screaming."),
            hit,
        ]
        case .glass: return [
            Slider(id: "shards", title: "Shards", start: 0.5, help: "How many pieces it breaks into."),
            Slider(id: "cracks", title: "New cracks", start: 0.5, help: "How often it breaks again: every 8 bars at the lowest, every 2 beats at the highest."),
            hit,
        ]
        case .echo: return [
            Slider(id: "trails", title: "Trails", start: 0.5, help: "How long the copies last."),
            Slider(id: "spin", title: "Spin", start: 0.5, help: "How much they turn on their way out."),
            hit,
        ]
        case .remix: return []
        }
    }

    /// The stage's effect. (The kaleidoscope's is for Remix; its own pad runs KaleidoscopeController.)
    func make(device: MTLDevice) -> StageEffect? {
        switch self {
        case .kaleidoscope: return KaleidoscopeLook()
        case .liquid: return LiquidEffect(device: device)
        case .club: return ClubEffect(device: device)
        case .mosaic: return LookEffect(device: device, look: .mosaic)
        case .neon: return LookEffect(device: device, look: .neon)
        case .comic: return LookEffect(device: device, look: .comic)
        case .glass: return LookEffect(device: device, look: .glass)
        case .echo: return LookEffect(device: device, look: .echo)
        case .remix: return nil         // (it shows the others: RemixMixer)
        }
    }
}
