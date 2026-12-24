// Barbeat, a light show for the Mac's menu bar · @IchiroA · MIT License
import SwiftUI
import AppKit
import Combine
import Metal
import MetalKit
import CoreVideo
import ScreenCaptureKit
import UniformTypeIdentifiers
import os

// Barbeat · Ichiro Ashihara (@IchiroA) · MIT License
//
// The kaleidoscope: a show mode that turns the screen into a kaleidoscope moving with the music. It captures the
// screen the pointer is on below the menu bar (everything but itself, so Barbeat's edge glow spins along), mirrors
// it into wedges on the GPU and draws that over the whole screen, menu bar included. With a camera or capture device
// chosen under Screen colors › What it watches, it mirrors that picture instead (and needs no Screen Recording). Pointing at the top of the
// screen brings the menu bar back, as in a full-screen app. It stays on the desktop it started on (and rests while
// another one shows). Click anywhere or press Esc to stop.
// Its options are saved (`kaleidoscope.*`); whether it's running is not, so it never starts by itself.

/// What the kaleidoscope did, in the system log (Console, or `log show --predicate 'subsystem == "com.ia.MenuBarEQ"'`).
private let kaleidoscopeLog = Logger(subsystem: "com.ia.MenuBarEQ", category: "kaleidoscope")

/// The kaleidoscope's patterns.
enum KaleidoscopePattern: String, CaseIterable, Identifiable {
    case mirror, crystal, tunnel
    var id: String { rawValue }

    var title: String {
        switch self {
        case .mirror: return "Mirror"
        case .crystal: return "Crystal"
        case .tunnel: return "Tunnel"
        }
    }

    var help: String {
        switch self {
        case .mirror: return "The classic: mirrored wedges of your screen around the middle."
        case .crystal: return "The wedges folded again and again into a finer, crystal-like pattern."
        case .tunnel: return "The wedges become a tunnel that flows toward you, a step on every beat."
        }
    }
}

/// The kaleidoscope's shape: flat on the screen, or a tube in 3D.
enum KaleidoscopeShape: String, CaseIterable, Identifiable {
    case flat, tube
    var id: String { rawValue }

    var title: String {
        switch self {
        case .flat: return "Flat"
        case .tube: return "3D tube"
        }
    }

    var help: String {
        switch self {
        case .flat: return "Fills the screen. Drag it while it runs to turn it into a 3D tube."
        case .tube: return "The kaleidoscope becomes the walls of a tube floating in the dark. Drag to turn it; scroll or pinch to move closer or farther."
        }
    }
}

/// How the kaleidoscope's colors look.
enum KaleidoscopeColors: String, CaseIterable, Identifiable {
    case natural, vivid, barbeat
    var id: String { rawValue }

    var title: String {
        switch self {
        case .natural: return "Natural"
        case .vivid: return "Vivid"
        case .barbeat: return "Barbeat's colors"
        }
    }
}

/// The kaleidoscope's options, saved to UserDefaults as they change.
final class KaleidoscopeSettings: ObservableObject {
    static let shared = KaleidoscopeSettings()
    private let defaults = UserDefaults.standard

    @Published var pattern: KaleidoscopePattern { didSet { defaults.set(pattern.rawValue, forKey: Key.pattern) } }
    /// How many mirrored wedges make the circle.
    @Published var segments: Int { didSet { defaults.set(segments, forKey: Key.segments) } }
    @Published var colors: KaleidoscopeColors { didSet { defaults.set(colors.rawValue, forKey: Key.colors) } }
    /// A flower of the music's spectrum in Barbeat's colors, opening and closing with the sound.
    @Published var flower: Bool { didSet { defaults.set(flower, forKey: Key.flower) } }
    /// A soft glow around bright parts that swells on the beat.
    @Published var glow: Bool { didSet { defaults.set(glow, forKey: Key.glow) } }
    /// How fast it turns (with the tempo), 0...1.
    @Published var spin: Double { didSet { defaults.set(spin, forKey: Key.spin) } }
    /// How far it zooms in on each beat, 0...1.
    @Published var beatZoom: Double { didSet { defaults.set(beatZoom, forKey: Key.beatZoom) } }
    /// The middle of the pattern drifts slowly across the screen, so the picture keeps changing.
    @Published var wander: Bool { didSet { defaults.set(wander, forKey: Key.wander) } }
    /// Flat, or a 3D tube to turn by dragging.
    @Published var shape: KaleidoscopeShape { didSet { defaults.set(shape.rawValue, forKey: Key.shape) } }
    /// How far out the pattern is seen (flat): 1 as before, up to 4 for a huge canvas (an ultrawide screen shows
    /// much more of it), down to 0.5 for close up.
    @Published var zoom: Double { didSet { defaults.set(zoom, forKey: Key.zoom) } }
    /// Spirals the wedges: -1...1, 0 straight.
    @Published var twist: Double { didSet { defaults.set(twist, forKey: Key.twist) } }
    /// How much the twist moves with the music, 0...1: each beat throws the spiral one way, then the other, and it
    /// sways with how loud it is.
    @Published var twistBeat: Double { didSet { defaults.set(twistBeat, forKey: Key.twistBeat) } }
    /// How strong the glow and the music flower are when on (0...2, 1 as before), how fast it wanders (0...3) and
    /// how vivid Vivid and Barbeat's colors are (0...2).
    @Published var glowLevel: Double { didSet { defaults.set(glowLevel, forKey: Key.glowLevel) } }
    @Published var flowerLevel: Double { didSet { defaults.set(flowerLevel, forKey: Key.flowerLevel) } }
    @Published var wanderSpeed: Double { didSet { defaults.set(wanderSpeed, forKey: Key.wanderSpeed) } }
    @Published var vividLevel: Double { didSet { defaults.set(vividLevel, forKey: Key.vividLevel) } }

    // The stamp: your own picture (a PNG with see-through parts), repeated by the mirrors.
    /// Whether it shows (when there is a picture).
    @Published var stamp: Bool { didSet { defaults.set(stamp, forKey: Key.stamp) } }
    /// The picture's file name as you chose it, for the Settings page (nil: none chosen yet).
    @Published var stampName: String? { didSet { defaults.set(stampName, forKey: Key.stampName) } }
    /// Half its longer side, in screen heights.
    @Published var stampSize: Double { didSet { defaults.set(stampSize, forKey: Key.stampSize) } }
    /// How far from the middle each copy sits, in screen heights.
    @Published var stampDistance: Double { didSet { defaults.set(stampDistance, forKey: Key.stampDistance) } }
    /// Each copy turns in place: -1...1 (0 still).
    @Published var stampSpin: Double { didSet { defaults.set(stampSpin, forKey: Key.stampSpin) } }
    /// How much it grows on the beat, 0...1.
    @Published var stampPulse: Double { didSet { defaults.set(stampPulse, forKey: Key.stampPulse) } }
    @Published var stampOpacity: Double { didSet { defaults.set(stampOpacity, forKey: Key.stampOpacity) } }
    /// 0 its own colors ... 1 Barbeat's colors.
    @Published var stampTint: Double { didSet { defaults.set(stampTint, forKey: Key.stampTint) } }
    /// Goes up each time a new picture is chosen, so the show loads it.
    @Published private(set) var stampVersion = 0

    static let segmentChoices = [4, 6, 8, 10, 12, 16]
    static let zoomRange = 0.5...4.0
    static let stampSizeRange = 0.03...0.5
    static let stampDistanceRange = 0.0...0.7

    var summary: String {
        "\(pattern.title)\(shape == .tube ? " tube" : "") · \(segments) mirrors\(stamp && stampName != nil ? " · image" : "")"
    }

    private enum Key {
        static let segments = "kaleidoscope.segments", spin = "kaleidoscope.spin", beatZoom = "kaleidoscope.beatZoom"
        static let wander = "kaleidoscope.wander", pattern = "kaleidoscope.pattern", colors = "kaleidoscope.colors"
        static let flower = "kaleidoscope.flower", glow = "kaleidoscope.glow"
        static let shape = "kaleidoscope.shape", zoom = "kaleidoscope.zoom", twist = "kaleidoscope.twist"
        static let glowLevel = "kaleidoscope.glowLevel", flowerLevel = "kaleidoscope.flowerLevel"
        static let wanderSpeed = "kaleidoscope.wanderSpeed", vividLevel = "kaleidoscope.vividLevel"
        static let stamp = "kaleidoscope.stamp", stampName = "kaleidoscope.stampName", stampSize = "kaleidoscope.stampSize"
        static let stampDistance = "kaleidoscope.stampDistance", stampSpin = "kaleidoscope.stampSpin"
        static let stampPulse = "kaleidoscope.stampPulse", stampOpacity = "kaleidoscope.stampOpacity"
        static let stampTint = "kaleidoscope.stampTint", twistBeat = "kaleidoscope.twistBeat"
    }

    /// The defaults of everything the sliders change (Reset puts these back).
    private static let sliderDefaults: [String: Double] = [
        Key.spin: 0.5, Key.beatZoom: 0.5, Key.zoom: 1.0, Key.twist: 0.0, Key.glowLevel: 1.0, Key.flowerLevel: 1.0,
        Key.wanderSpeed: 1.0, Key.vividLevel: 1.0, Key.stampSize: 0.12, Key.stampDistance: 0.3, Key.stampSpin: 0.0,
        Key.stampPulse: 0.5, Key.stampOpacity: 1.0, Key.stampTint: 0.0, Key.twistBeat: 0.0,
    ]

    private init() {
        var registered: [String: Any] = [
            Key.segments: 8, Key.wander: true, Key.pattern: KaleidoscopePattern.crystal.rawValue,
            Key.colors: KaleidoscopeColors.vivid.rawValue, Key.flower: true, Key.glow: true,
            Key.shape: KaleidoscopeShape.flat.rawValue, Key.stamp: true,
        ]
        for (key, value) in Self.sliderDefaults { registered[key] = value }
        defaults.register(defaults: registered)
        let saved = defaults.integer(forKey: Key.segments)
        segments = Self.segmentChoices.contains(saved) ? saved : 8
        spin = min(1, max(0, defaults.double(forKey: Key.spin)))
        beatZoom = min(1, max(0, defaults.double(forKey: Key.beatZoom)))
        wander = defaults.bool(forKey: Key.wander)
        pattern = KaleidoscopePattern(rawValue: defaults.string(forKey: Key.pattern) ?? "") ?? .crystal
        colors = KaleidoscopeColors(rawValue: defaults.string(forKey: Key.colors) ?? "") ?? .vivid
        flower = defaults.bool(forKey: Key.flower)
        glow = defaults.bool(forKey: Key.glow)
        shape = KaleidoscopeShape(rawValue: defaults.string(forKey: Key.shape) ?? "") ?? .flat
        zoom = min(Self.zoomRange.upperBound, max(Self.zoomRange.lowerBound, defaults.double(forKey: Key.zoom)))
        twist = min(1, max(-1, defaults.double(forKey: Key.twist)))
        let store = UserDefaults.standard
        func level(_ key: String, _ range: ClosedRange<Double>) -> Double {
            min(range.upperBound, max(range.lowerBound, store.double(forKey: key)))
        }
        glowLevel = level(Key.glowLevel, 0...2)
        flowerLevel = level(Key.flowerLevel, 0...2)
        wanderSpeed = level(Key.wanderSpeed, 0...3)
        vividLevel = level(Key.vividLevel, 0...2)
        stamp = defaults.bool(forKey: Key.stamp)
        stampSize = level(Key.stampSize, Self.stampSizeRange)
        stampDistance = level(Key.stampDistance, Self.stampDistanceRange)
        stampSpin = level(Key.stampSpin, -1...1)
        stampPulse = level(Key.stampPulse, 0...1)
        stampOpacity = level(Key.stampOpacity, 0...1)
        stampTint = level(Key.stampTint, 0...1)
        twistBeat = level(Key.twistBeat, 0...1)
        // The name only counts while Barbeat's copy of the picture is there.
        let name = defaults.string(forKey: Key.stampName)
        stampName = name != nil && FileManager.default.fileExists(atPath: KaleidoscopeStamp.storedURL.path) ? name : nil
    }

    /// Puts every slider back to how it started (the pattern, shape, mirrors, colors and the picture stay).
    func resetSliders() {
        spin = Self.sliderDefaults[Key.spin]!
        beatZoom = Self.sliderDefaults[Key.beatZoom]!
        zoom = Self.sliderDefaults[Key.zoom]!
        twist = Self.sliderDefaults[Key.twist]!
        glowLevel = Self.sliderDefaults[Key.glowLevel]!
        flowerLevel = Self.sliderDefaults[Key.flowerLevel]!
        wanderSpeed = Self.sliderDefaults[Key.wanderSpeed]!
        vividLevel = Self.sliderDefaults[Key.vividLevel]!
        stampSize = Self.sliderDefaults[Key.stampSize]!
        stampDistance = Self.sliderDefaults[Key.stampDistance]!
        stampSpin = Self.sliderDefaults[Key.stampSpin]!
        stampPulse = Self.sliderDefaults[Key.stampPulse]!
        stampOpacity = Self.sliderDefaults[Key.stampOpacity]!
        stampTint = Self.sliderDefaults[Key.stampTint]!
        twistBeat = Self.sliderDefaults[Key.twistBeat]!
    }

    /// Makes `url` the stamp: Barbeat keeps its own copy (so it still works if the file moves). Returns why not, if not.
    @discardableResult
    func useStamp(from url: URL) -> String? {
        if let problem = KaleidoscopeStamp.store(from: url) { return problem }
        stampName = url.lastPathComponent
        stamp = true
        stampVersion += 1
        return nil
    }

    /// Forgets the picture (and deletes Barbeat's copy).
    func removeStamp() {
        try? FileManager.default.removeItem(at: KaleidoscopeStamp.storedURL)
        stampName = nil
        stampVersion += 1
    }
}

// MARK: - Drawing

/// The kaleidoscope shader and its pipeline (compiled when first used).
final class KaleidoscopeRenderer {
    static let shared = KaleidoscopeRenderer()

    let device: MTLDevice
    let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private var textureCache: CVMetalTextureCache?
    /// The newest screen frame, copied with smaller and smaller versions of itself (for the glow).
    private var picture: MTLTexture?
    /// The stamp (your own picture), with smaller versions; a see-through pixel when there is none.
    private var stamp: MTLTexture?
    private lazy var noStamp: MTLTexture? = {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        descriptor.usage = [.shaderRead]
        let texture = device.makeTexture(descriptor: descriptor)
        var clear: UInt32 = 0
        texture?.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &clear, bytesPerRow: 4)
        return texture
    }()
    private let stampLock = NSLock()

    static let bandCount = 32

    /// What one frame needs. Matches `KParams` in the shader.
    struct Params {
        var aspect: Float = 1.6      // screen width / height
        var segments: Float = 8
        var rotation: Float = 0      // radians
        var zoom: Float = 1          // above 1 = closer
        var center: SIMD2<Float> = SIMD2(0.5, 0.5)   // where the pattern's middle sits in the captured picture (0...1)
        var sourceAspect: Float = 1.6
        var fade: Float = 1          // 0 = black, 1 = full
        var pattern: Float = 1       // 0 mirror, 1 crystal, 2 tunnel
        var time: Float = 0
        var beat: Float = 0          // the beat pulse, 0...1
        var vivid: Float = 1         // 0 natural, 1 vivid
        var tint: Float = 0          // how much of Barbeat's colors
        var flower: Float = 1
        var glow: Float = 1
        var travel: Float = 0        // how far the tunnel has flowed
        var fold: Float = 0          // the crystal's fold angle (moves with the music)
        var shape: Float = 0         // 0 flat ... 1 3D tube (in between while it changes)
        var scale: Float = 1         // the Zoom setting: above 1 shows more of the pattern
        var twist: Float = 0         // spirals the wedges, -1...1
        var distance: Float = 16     // the tube: how far the viewer is from its middle
        var yaw: Float = 0           // the tube: how it's turned (radians), around the vertical
        var pitch: Float = 0         // and around the horizontal
        // The stamp (your own picture, once per wedge): how much shows (0 none), half its longer side and how far
        // out it sits (screen heights), how far each copy has turned in place, how much of Barbeat's colors, and the
        // picture's width / height.
        var stampOpacity: Float = 0
        var stampSize: Float = 0.12
        var stampDistance: Float = 0.3
        var stampTurn: Float = 0
        var stampTint: Float = 0
        var stampAspect: Float = 1
        var padding: Float = 0
    }

    /// Barbeat's colors (4) and the spectrum (32 bands, bass first), for the tint and the flower.
    struct Extras {
        var palette: [SIMD4<Float>] = Array(repeating: SIMD4(1, 1, 1, 1), count: 4)
        var bands: [Float] = Array(repeating: 0, count: KaleidoscopeRenderer.bandCount)
    }

    private static let source = """
    // Barbeat's kaleidoscope shader · Ichiro Ashihara (@IchiroA) · MIT License
    #include <metal_stdlib>
    using namespace metal;

    struct KOut { float4 position [[position]]; float2 uv; };
    struct KParams {
        float aspect; float segments; float rotation; float zoom; float2 center; float sourceAspect; float fade;
        float pattern; float time; float beat; float vivid; float tint; float flower; float glow; float travel;
        float fold; float shape; float scale; float twist; float distance; float yaw; float pitch;
        float stampOpacity; float stampSize; float stampDistance; float stampTurn; float stampTint; float stampAspect;
        float padding;
    };

    vertex KOut kaleido_vertex(uint vid [[vertex_id]]) {
        // One triangle that covers the screen.
        float2 p = float2((vid << 1) & 2, vid & 2);
        KOut out;
        out.position = float4(p * 2.0 - 1.0, 0, 1);
        out.uv = float2(p.x, 1.0 - p.y);
        return out;
    }

    static float2 rotate(float2 p, float a) { float c = cos(a), s = sin(a); return float2(c * p.x - s * p.y, s * p.x + c * p.y); }

    static float3 paletteAt(constant float4 *palette, float t) {
        t = clamp(t, 0.0, 1.0) * 3.0;
        int i = min(int(t), 2);
        return mix(palette[i].rgb, palette[i + 1].rgb, t - float(i));
    }

    // An angle folded into one mirrored wedge: the folded angle, and 0...1 across the wedge.
    static float2 foldWedge(float angle, float wedge) {
        float a = angle - wedge * floor(angle / wedge);
        if (a > wedge * 0.5) a = wedge - a;            // every other wedge mirrored
        return float2(a, a / (wedge * 0.5));
    }

    // Where in the picture a pattern point comes from: `a` its folded angle, `r` its distance from the middle.
    static float2 patternAt(constant KParams &p, float a, float r, float across) {
        if (p.pattern < 0.5) {
            // Mirror.
            return float2(cos(a), sin(a)) * r / p.zoom;
        }
        if (p.pattern < 1.5) {
            // Crystal: fold the wedge onto itself a few times, turning a little each time.
            float2 k = float2(cos(a), sin(a)) * r / p.zoom * 1.6;
            for (int i = 0; i < 4; i++) {
                k = abs(k) - float2(0.22, 0.12);
                k = rotate(k, p.fold + 0.35 * float(i));
                k *= 1.12;
            }
            return k * 0.55;
        }
        // Tunnel: distance from the middle becomes depth, flowing outward.
        float depth = log(max(r, 0.002)) / p.zoom;
        return float2(depth * 1.1 - p.travel, (across - 0.5) * 0.9);
    }

    // The picture at pattern point k, with the glow, vivid colors and Barbeat's colors; `light` gets its brightness.
    static float3 pictureAt(texture2d<float> picture, sampler s, constant KParams &p, constant float4 *palette,
                            float2 k, float r, float across, thread float &light) {
        // Back into the captured picture, around `center`, keeping its proportions.
        float2 uv = p.center + float2(k.x / p.sourceAspect, k.y);
        float3 c = picture.sample(s, uv).rgb;
        // Glow: a blurred copy (a smaller version of the frame) added on top, more on the beat.
        if (p.glow > 0) {
            float3 soft = picture.sample(s, uv, level(4.5)).rgb;
            c += soft * soft * p.glow * (0.45 + 0.6 * p.beat);
        }
        // Vivid: more saturated and a little more contrast.
        float l = dot(c, float3(0.2126, 0.7152, 0.0722));
        c = mix(float3(l), c, 1.0 + 0.7 * p.vivid);
        c = (c - 0.5) * (1.0 + 0.18 * p.vivid) + 0.5;
        // Barbeat's colors: the picture's light, colored by the palette in rings that drift outward.
        if (p.tint > 0) {
            float3 tinted = paletteAt(palette, fract(r * 0.9 - p.time * 0.05 + across * 0.25)) * (0.25 + 1.3 * l);
            c = mix(c, tinted, p.tint * 0.6);
        }
        light = l;
        return c;
    }

    // The stamp over color `c`: your picture once in every wedge, every other copy flipped like the mirrors, its top
    // pointing away from the middle. `angle` is around the middle (already turned), `r` the distance from it.
    // In the tunnel the copies come in rings that flow toward you with it, growing as they come.
    static float3 stampOver(float3 c, texture2d<float> stamp, constant KParams &p, constant float4 *palette,
                            float angle, float r) {
        if (p.stampOpacity <= 0.0) return c;
        constexpr sampler ss(address::clamp_to_zero, filter::linear, mip_filter::linear);
        float wedge = 2.0 * M_PI_F / p.segments;
        bool tunnel = p.pattern > 1.5;
        // Half its width and height (the longer side is stampSize), in the tunnel in its own units.
        float h = tunnel ? min(p.stampSize * 1.8, 0.6) : p.stampSize;
        float2 extent = p.stampAspect >= 1.0 ? float2(h, h / p.stampAspect) : float2(h * p.stampAspect, h);
        float reach = length(extent);
        // The tunnel: along its depth (the log of the distance), copies every `spacing`, flowing outward.
        float along = 0.0;
        const float spacing = 1.3;
        if (tunnel) {
            along = log(max(r, 1e-4)) / p.zoom - p.travel / 1.1 - log(max(p.stampDistance, 0.02));
            along -= spacing * floor(along / spacing + 0.5);
        }
        float4 sum = float4(0);
        int count = int(p.segments + 0.5);
        for (int k = 0; k < count; k++) {
            float phi = angle - (float(k) + 0.5) * wedge;
            phi -= 2.0 * M_PI_F * floor(phi / (2.0 * M_PI_F) + 0.5);
            if (k & 1) phi = -phi;
            float2 at = tunnel ? float2(along, phi) : float2(r * cos(phi) - p.stampDistance, r * sin(phi));
            if (length(at) > reach) continue;
            at = rotate(at, p.stampTurn);
            // Up is away from the middle, across is to the right.
            float2 uv = float2(0.5 + 0.5 * at.y / extent.x, 0.5 - 0.5 * at.x / extent.y);
            if (any(uv < 0.0) || any(uv > 1.0)) continue;
            float4 s = stamp.sample(ss, uv);   // premultiplied
            if (p.stampTint > 0.0) {
                float l = dot(s.rgb, float3(0.2126, 0.7152, 0.0722));
                float3 tinted = paletteAt(palette, (float(k) + 0.5) / float(count)) * (0.55 * s.a + 0.8 * l);
                s.rgb = mix(s.rgb, tinted, p.stampTint);
            }
            sum = s + sum * (1.0 - s.a);
        }
        // In the tunnel they fade in from the far end.
        float a = p.stampOpacity * (tunnel ? smoothstep(0.015, 0.09, r) : 1.0);
        return c * (1.0 - sum.a * a) + sum.rgb * a * (1.0 + 0.3 * p.beat);
    }

    // Flat: the kaleidoscope across the screen.
    static float3 flatAt(float2 uv, texture2d<float> picture, texture2d<float> stamp, sampler s, constant KParams &p,
                         constant float4 *palette, constant float *bands) {
        // Around the middle of the screen, in screen heights (times the Zoom setting).
        float2 q = uv - 0.5;
        q.x *= p.aspect;
        float r = length(q) * p.scale;
        float wedge = 2.0 * M_PI_F / p.segments;
        // Twist turns each ring a little more than the one inside it, into a spiral.
        float turned = atan2(q.y, q.x) + p.rotation + p.twist * 0.9 * log(max(r, 0.01));
        float2 f = foldWedge(turned, wedge);
        float across = f.y;
        float light;
        float3 c = pictureAt(picture, s, p, palette, patternAt(p, f.x, r, across), r, across, light);
        // The flower: each wedge holds the spectrum, bass at the mirror line, treble at the other; each band's
        // petal edge sits further out the louder it is.
        if (p.flower > 0) {
            float x = across * 31.0;
            int b = min(int(x), 30);
            float level = mix(bands[b], bands[b + 1], x - float(b));
            float edge = 0.1 + 0.26 * level + 0.04 * p.beat;
            float d = r - edge;
            float rim = exp(-d * d / 0.0006) * (0.55 + level);
            float fill = (d < 0 ? 0.18 : 0.0) * level * smoothstep(0.0, 0.08, r);
            c += paletteAt(palette, across) * (rim + fill) * p.flower;
        }
        // The stamp sits where it is on the screen (Zoom out doesn't shrink it).
        c = stampOver(c, stamp, p, palette, turned, length(q));
        // A soft vignette keeps the eye in the middle.
        float2 corner = uv - 0.5;
        c *= 1.0 - 0.45 * smoothstep(0.35, 0.75, length(corner));
        return c;
    }

    // A direction or point in the room, as seen by the tube (turned by `yaw`, then `pitch`).
    static float3 toTube(float3 v, float yaw, float pitch) {
        float cy = cos(-yaw), sy = sin(-yaw);
        v = float3(cy * v.x + sy * v.z, v.y, -sy * v.x + cy * v.z);
        float cp = cos(-pitch), sp = sin(-pitch);
        return float3(v.x, cp * v.y - sp * v.z, sp * v.y + cp * v.z);
    }

    // 3D tube: an open tube floating in the dark, its walls (inside and out) made of the kaleidoscope rolled up:
    // around it is the angle, along it the distance from the middle. Looking straight in, it's the tunnel.
    // Alpha is 1 where the tube is, 0 around it.
    static float4 tubeAt(float2 uv, texture2d<float> picture, texture2d<float> stamp, sampler s, constant KParams &p,
                         constant float4 *palette) {
        float2 q = uv - 0.5;
        q.x *= p.aspect;
        const float radius = 1.0, halfLength = 3.5;
        float3 from = toTube(float3(0, 0, p.distance), p.yaw, p.pitch);
        float3 ray = toTube(normalize(float3(q.x, -q.y, -1.1)), p.yaw, p.pitch);
        // Where the ray meets the tube's round wall: the near side (outside) first, else the far side (inside,
        // seen through an open end).
        float A = ray.x * ray.x + ray.y * ray.y;
        if (A < 1e-7) return float4(0);
        float B = 2.0 * (from.x * ray.x + from.y * ray.y);
        float C = from.x * from.x + from.y * from.y - radius * radius;
        float disc = B * B - 4.0 * A * C;
        if (disc < 0) return float4(0);
        float root = sqrt(disc);
        float t0 = (-B - root) / (2.0 * A), t1 = (-B + root) / (2.0 * A);
        float t = -1.0;
        bool inside = false;
        if (t0 > 0 && abs(from.z + t0 * ray.z) <= halfLength) {
            t = t0;
        } else if (t1 > 0 && abs(from.z + t1 * ray.z) <= halfLength) {
            t = t1;
            inside = true;
        }
        if (t < 0) return float4(0);
        float3 hit = from + t * ray;
        float3 normal = float3(hit.xy / radius, 0) * (inside ? -1.0 : 1.0);

        float wedge = 2.0 * M_PI_F / p.segments;
        float turned = atan2(hit.y, hit.x) + p.rotation + p.twist * 0.35 * hit.z;
        float2 f = foldWedge(turned, wedge);
        float across = f.y;
        // The near end is the pattern's rim, the far end close to its middle, evenly in between.
        float along = mix(0.05, 0.62, (hit.z + halfLength) / (2.0 * halfLength));
        float r = along * p.scale;
        float light;
        float3 c = pictureAt(picture, s, p, palette, patternAt(p, f.x, r, across), r, across, light);
        // The stamp, printed on the walls.
        c = stampOver(c, stamp, p, palette, turned, along);
        // Lit from the viewer, darker inside, fading with distance; the open ends and the outline glow.
        float facing = max(dot(normal, -ray), 0.0);
        c *= (0.42 + 0.68 * pow(facing, 0.6)) * (inside ? 0.8 : 1.0) * exp(-0.02 * t);
        float rim = exp(-(halfLength - abs(hit.z)) * 8.0) * (0.5 + 0.8 * p.beat);
        float outline = inside ? 0.0 : pow(1.0 - facing, 3.0) * 0.6;
        c += paletteAt(palette, across) * (rim + outline);
        return float4(c, 1);
    }

    fragment float4 kaleido_fragment(KOut in [[stage_in]], texture2d<float> picture [[texture(0)]],
                                     texture2d<float> stamp [[texture(1)]],
                                     constant KParams &p [[buffer(0)]], constant float4 *palette [[buffer(1)]],
                                     constant float *bands [[buffer(2)]]) {
        constexpr sampler s(address::mirrored_repeat, filter::linear, mip_filter::linear);
        // Flat, the tube, or both blended while it changes (the tube's surroundings are dark).
        float3 c = float3(0);
        if (p.shape < 0.999) c = flatAt(in.uv, picture, stamp, s, p, palette, bands);
        if (p.shape > 0.001) c = mix(c, tubeAt(in.uv, picture, stamp, s, p, palette).rgb, p.shape);
        // Premultiplied: fading in and out shows the screen underneath.
        return float4(saturate(c) * p.fade, p.fade);
    }
    """

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        do {
            let library = try device.makeLibrary(source: Self.source, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "kaleido_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: "kaleido_fragment")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            print("Barbeat: kaleidoscope shader failed to compile: \(error)")
            return nil
        }
        self.device = device
        self.queue = queue
        CVMetalTextureCacheCreate(nil, nil, device, nil, &textureCache)
    }

    /// Takes a new screen frame: copies it (on the GPU) into a texture with smaller versions for the glow.
    func take(_ pixels: CVPixelBuffer, commands: MTLCommandBuffer) {
        guard let textureCache else { return }
        var made: CVMetalTexture?
        let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels)
        guard CVMetalTextureCacheCreateTextureFromImage(nil, textureCache, pixels, nil, .bgra8Unorm, width, height, 0, &made)
                == kCVReturnSuccess, let made, let frame = CVMetalTextureGetTexture(made) else { return }
        take(frame, commands: commands)
        commands.addCompletedHandler { _ in withExtendedLifetime(made) {} }
    }

    func take(_ frame: MTLTexture, commands: MTLCommandBuffer) {
        if picture?.width != frame.width || picture?.height != frame.height {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: frame.width,
                                                                      height: frame.height, mipmapped: true)
            descriptor.usage = [.shaderRead]
            descriptor.storageMode = .private
            picture = device.makeTexture(descriptor: descriptor)
        }
        guard let picture, let blit = commands.makeBlitCommandEncoder() else { return }
        blit.copy(from: frame, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: frame.width, height: frame.height, depth: 1),
                  to: picture, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        blit.generateMipmaps(for: picture)
        blit.endEncoding()
    }

    /// The tube's camera: right at its open end while it faces you (so it fills the screen, like the tunnel), pulling
    /// back as it turns side-on, so all of it shows. `nearness` (scroll and pinch) scales that.
    static func tubeDistance(yaw: Float, pitch: Float, nearness: Float) -> Float {
        let facing = min(1, abs(cos(yaw) * cos(pitch)))
        let x = min(1, (1 - facing) / 0.1)
        return (3.75 + 5.75 * x * x * (3 - 2 * x)) * nearness
    }

    /// Makes `image` the stamp (nil: none). Safe from any thread.
    func setStamp(_ image: CGImage?) {
        let texture = image.flatMap { KaleidoscopeStamp.texture(of: $0, device: device, queue: queue) }
        stampLock.lock(); stamp = texture; stampLock.unlock()
    }

    /// The stamp's width / height, or nil without one.
    var stampAspect: Float? {
        stampLock.lock(); defer { stampLock.unlock() }
        return stamp.map { Float($0.width) / Float(max(1, $0.height)) }
    }

    var hasPicture: Bool { picture != nil }
    /// Drops the last show's picture, so a new show doesn't start with it.
    func forget() { picture = nil }
    var pictureAspect: Float { picture.map { Float($0.width) / Float(max(1, $0.height)) } ?? 1.6 }

    /// Nothing (the screen shows through), until the first screen frame comes in.
    func clear(_ target: MTLTexture, commands: MTLCommandBuffer) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        commands.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
    }

    func encode(into target: MTLTexture, params: Params, extras: Extras, commands: MTLCommandBuffer) {
        guard let picture else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        var params = params
        var palette = extras.palette
        var bands = extras.bands
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(picture, index: 0)
        stampLock.lock(); let stamp = self.stamp; stampLock.unlock()
        encoder.setFragmentTexture(stamp ?? noStamp, index: 1)
        if stamp == nil { params.stampOpacity = 0 }
        encoder.setFragmentBytes(&params, length: MemoryLayout<Params>.stride, index: 0)
        encoder.setFragmentBytes(&palette, length: MemoryLayout<SIMD4<Float>>.stride * 4, index: 1)
        encoder.setFragmentBytes(&bands, length: MemoryLayout<Float>.stride * Self.bandCount, index: 2)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    /// `--kaleidoscope-image picture.png out.png [mirrors] [mirror|crystal|tunnel]`: the kaleidoscope of a picture,
    /// drawn offscreen (no screen capture or permission needed), at 1280 x 800, with a made-up spectrum and Neon's colors.
    static func writeSnapshot(from input: String, to output: String, segments: Int, pattern: KaleidoscopePattern) {
        guard let renderer = shared,
              let source = try? MTKTextureLoader(device: renderer.device).newTexture(
                URL: URL(fileURLWithPath: input), options: [.SRGB: false, .textureUsage: MTLTextureUsage.shaderRead.rawValue]) else {
            print("kaleidoscope snapshot: couldn't read \(input)")
            return
        }
        // `--snapshot-scale N` makes it N times bigger (2.25 gives 2880 x 1800, the Mac App Store's screenshot size).
        let args = CommandLine.arguments
        let scale = args.firstIndex(of: "--snapshot-scale").flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil } ?? 1
        // `--k-size WxH` for another screen shape (1280x360 is a 32:9 ultrawide).
        var base = (1280.0, 800.0)
        if let i = args.firstIndex(of: "--k-size"), i + 1 < args.count {
            let parts = args[i + 1].split(separator: "x").compactMap { Double($0) }
            if parts.count == 2 { base = (parts[0], parts[1]) }
        }
        let width = Int((base.0 * min(max(scale, 0.5), 4)).rounded()), height = Int((base.1 * min(max(scale, 0.5), 4)).rounded())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height,
                                                                  mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard let target = renderer.device.makeTexture(descriptor: descriptor),
              let commands = renderer.queue.makeCommandBuffer() else { return }
        renderer.take(source, commands: commands)
        var params = Params()
        params.aspect = Float(width) / Float(height)
        params.sourceAspect = Float(source.width) / Float(source.height)
        params.segments = Float(segments)
        params.rotation = 0.3
        params.pattern = Float(KaleidoscopePattern.allCases.firstIndex(of: pattern) ?? 1)
        params.beat = 0.6
        params.fold = 0.4
        params.travel = 0.2
        // `--k-tube --k-yaw A --k-pitch B --k-near N` (the 3D tube), `--k-zoom Z`, `--k-twist T`.
        func number(_ flag: String) -> Float? { args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? Float(args[$0 + 1]) : nil } }
        params.shape = args.contains("--k-tube") ? 1 : 0
        params.yaw = number("--k-yaw") ?? 0
        params.pitch = number("--k-pitch") ?? 0
        params.distance = tubeDistance(yaw: params.yaw, pitch: params.pitch, nearness: number("--k-near") ?? 1)
        params.scale = number("--k-zoom") ?? 1
        params.twist = number("--k-twist") ?? 0
        // `--k-stamp picture.png` adds the stamp, with `--k-stamp-size S --k-stamp-distance D --k-stamp-turn A
        // --k-stamp-tint T` (defaults as in Settings).
        if let i = args.firstIndex(of: "--k-stamp"), i + 1 < args.count {
            guard let image = KaleidoscopeStamp.image(at: URL(fileURLWithPath: args[i + 1])) else {
                print("kaleidoscope snapshot: couldn't read the stamp \(args[i + 1])")
                return
            }
            renderer.setStamp(image)
            params.stampOpacity = 1
            params.stampAspect = renderer.stampAspect ?? 1
            params.stampSize = number("--k-stamp-size") ?? 0.12
            params.stampDistance = number("--k-stamp-distance") ?? 0.3
            params.stampTurn = number("--k-stamp-turn") ?? 0
            params.stampTint = number("--k-stamp-tint") ?? 0
        }
        var extras = Extras()
        let neon: [SIMD4<Float>] = [SIMD4(0, 0.9, 1, 1), SIMD4(0.3, 0.6, 1, 1), SIMD4(0.55, 0.35, 1, 1), SIMD4(1, 0.2, 0.75, 1)]
        extras.palette = neon
        extras.bands = (0..<bandCount).map { i in Float(0.9 * exp(-Double(i) / 12) + 0.25 * abs(sin(Double(i) * 0.7))) }
        renderer.encode(into: target, params: params, extras: extras, commands: commands)
        commands.commit()
        commands.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        target.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue
                                                           | CGBitmapInfo.byteOrder32Little.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return }
        PNGFile.write(image, to: output)
        print("kaleidoscope snapshot: wrote \(output) (\(pattern.title), \(segments) mirrors, from \(source.width)x\(source.height))")
    }
}

/// The kaleidoscope's drawing surface.
private final class KaleidoscopeView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // Drop a picture on the show to make it the stamp.
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError() }

    private func droppedPicture(_ info: NSDraggingInfo) -> URL? {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true,
                                                              .urlReadingContentsConformToTypes: [UTType.image.identifier]]
        return (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL])?.first
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedPicture(sender) == nil ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let url = droppedPicture(sender) else { return false }
        if let problem = KaleidoscopeSettings.shared.useStamp(from: url) {
            kaleidoscopeLog.notice("dropped picture not used: \(problem, privacy: .public)")
            return false
        }
        return true
    }

    override func makeBackingLayer() -> CALayer {
        let layer = CAMetalLayer()
        layer.device = KaleidoscopeRenderer.shared?.device
        layer.pixelFormat = .bgra8Unorm
        // Not opaque, to macOS: an app whose windows are all covered by an opaque window is told it's hidden, and
        // browsers then stop drawing video, which would freeze what the show (and Screen colors) sees. Every pixel
        // is drawn at full strength anyway, except while fading in and out.
        layer.isOpaque = false
        layer.backgroundColor = CGColor(gray: 0, alpha: 0)
        layer.framebufferOnly = true
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.maximumDrawableCount = 3
        return layer
    }

    var metalLayer: CAMetalLayer? { layer as? CAMetalLayer }

    /// A click stops the show even when the window isn't the key one (after switching desktops, say).
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard let metalLayer else { return }
        let scale = window?.backingScaleFactor ?? 2
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: (newSize.width * scale).rounded(), height: (newSize.height * scale).rounded())
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        setFrameSize(frame.size)
    }
}

/// Covers one whole screen, menu bar included. Takes clicks and keys (so a click or Esc can stop the show).
private final class KaleidoscopeWindow: NSPanel {
    let view = KaleidoscopeView(frame: .zero)
    var onStop: (() -> Void)?
    /// Clicks right after starting don't count (the click that started it, or closing the panel).
    private let opened = CACurrentMediaTime()

    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false   // see KaleidoscopeView.makeBackingLayer
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        level = Self.coverLevel
        // Lives on the desktop it opens on (also one with an app in full screen), and slides away with it.
        collectionBehavior = [.managed, .ignoresCycle, .fullScreenAuxiliary]
        contentView = view
        setFrame(screen.frame, display: false)
    }

    /// Above apps, the Dock, the menu bar and all of Barbeat's other windows (menus still open over it).
    private static let coverLevel = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
    /// While the menu bar is in use: under it, still above apps, the Dock and Barbeat's edge glow.
    private static let underMenuBarLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 2)

    /// The pointer is at the top of the screen (or a menu is open): the menu bar shows over the kaleidoscope.
    var menuBarShowing = false {
        didSet {
            guard menuBarShowing != oldValue else { return }
            level = menuBarShowing ? Self.underMenuBarLevel : Self.coverLevel
        }
    }
    /// When the menu bar stops counting as in use (CACurrentMediaTime), after the pointer leaves it.
    var menuBarShowingUntil: CFTimeInterval = 0

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// Gets the drags, the scrolling and the R and F keys.
    weak var controller: KaleidoscopeController?
    private var pressedAt: NSPoint?
    private var lastPoint = NSPoint.zero
    private var lastTime: TimeInterval = 0
    private var dragging = false

    // A click stops the show; a drag (more than a few points) turns it in 3D instead.
    override func mouseDown(with event: NSEvent) {
        pressedAt = event.locationInWindow
        lastPoint = event.locationInWindow
        lastTime = event.timestamp
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = pressedAt else { return }
        let point = event.locationInWindow
        if !dragging {
            guard hypot(point.x - start.x, point.y - start.y) > 4 else { return }
            dragging = true
            controller?.dragBegan()
        }
        controller?.dragged(dx: point.x - lastPoint.x, dy: point.y - lastPoint.y, dt: event.timestamp - lastTime)
        lastPoint = point
        lastTime = event.timestamp
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            pressedAt = nil
            dragging = false
        }
        if dragging {
            controller?.dragEnded(stillFor: event.timestamp - lastTime)
        } else if pressedAt != nil, CACurrentMediaTime() - opened > 0.6 {
            // With the "?" panel open a click only closes it.
            if controller?.controlsShowing == true { controller?.closeControls() } else { onStop?() }
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if CACurrentMediaTime() - opened > 0.6 { onStop?() }
    }

    override func scrollWheel(with event: NSEvent) {
        controller?.zoom(by: exp(Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.01 : 0.08)))
    }

    override func magnify(with event: NSEvent) {
        controller?.zoom(by: 1 + Double(event.magnification))
    }

    override func keyDown(with event: NSEvent) {
        guard let controller else {
            if event.keyCode == 53 { onStop?() } else { super.keyDown(with: event) }
            return
        }
        if !controller.handleKey(event, in: self) { super.keyDown(with: event) }
    }

    override func cancelOperation(_ sender: Any?) {
        if controller?.controlsShowing == true { controller?.closeControls() } else { onStop?() }
    }
}

/// Receives the screen's frames on its own queue and keeps the newest.
final class KaleidoscopeCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private let queue = DispatchQueue(label: "com.ia.Barbeat.kaleidoscope", qos: .userInteractive)
    private let lock = NSLock()
    private var newest: CVPixelBuffer?
    var onStop: ((Error) -> Void)?

    var latest: CVPixelBuffer? {
        lock.lock(); defer { lock.unlock() }
        return newest
    }

    /// Captures `display` without `window` (the kaleidoscope itself) and without the top `topBand` points (the menu
    /// bar, or the band where it would be), at half the screen's pixels.
    /// The window only shows up in macOS's list a moment after it opens, so this asks a few times.
    /// `alsoWithout`: more windows to leave out, if they're open (the Effects Pad).
    func start(display: CGDirectDisplayID, without window: CGWindowID, alsoWithout: [CGWindowID] = [], topBand: CGFloat,
               frameRate: Int, attempt: Int = 0) {
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { [weak self] content, error in
            DispatchQueue.main.async {
                guard let self else { return }
                guard let content, let scDisplay = content.displays.first(where: { $0.displayID == display }) else {
                    self.onStop?(error ?? NSError(domain: "Barbeat", code: 1,
                                                  userInfo: [NSLocalizedDescriptionKey: "That screen isn't available."]))
                    return
                }
                let mine = content.windows.first(where: { $0.windowID == window })
                if mine == nil, attempt < 5 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        self.start(display: display, without: window, alsoWithout: alsoWithout, topBand: topBand, frameRate: frameRate,
                                   attempt: attempt + 1)
                    }
                    return
                }
                let filter: SCContentFilter
                if let mine {
                    filter = SCContentFilter(display: scDisplay, excludingWindows: [mine] + content.windows.filter { alsoWithout.contains($0.windowID) })
                    if CommandLine.arguments.contains("--verbose") { print("kaleidoscope: capturing everything but itself") }
                } else {
                    if CommandLine.arguments.contains("--verbose") { print("kaleidoscope: capturing everything but Barbeat") }
                    // Not listed yet: leave out all of Barbeat instead (its own visuals then don't show in the pattern).
                    let me = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
                    filter = SCContentFilter(display: scDisplay, excludingApplications: me, exceptingWindows: [])
                }
                let config = SCStreamConfiguration()
                let scale = NSScreen.screens.first { $0.displayID == display }?.backingScaleFactor ?? 1
                // The menu bar stays out of the picture (in display points, measured from the top).
                let band = min(max(0, topBand), CGFloat(scDisplay.height) / 4)
                let source = CGRect(x: 0, y: band, width: CGFloat(scDisplay.width), height: CGFloat(scDisplay.height) - band)
                config.sourceRect = source
                config.width = max(64, Int(source.width * scale / 2))
                config.height = max(64, Int(source.height * scale / 2))
                config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(frameRate))
                config.pixelFormat = kCVPixelFormatType_32BGRA
                config.colorSpaceName = CGColorSpace.sRGB
                config.showsCursor = false
                config.queueDepth = 4
                let stream = SCStream(filter: filter, configuration: config, delegate: self)
                do {
                    try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.queue)
                } catch {
                    self.onStop?(error)
                    return
                }
                self.stream = stream
                stream.startCapture { [weak self] error in
                    guard let error else { return }
                    DispatchQueue.main.async { self?.onStop?(error) }
                }
            }
        }
    }

    func stop() {
        let stream = self.stream
        stream?.stopCapture { _ in withExtendedLifetime(stream) {} }
        self.stream = nil
        lock.lock(); newest = nil; lock.unlock()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        // Frames only come when something changed; "idle" ones carry no picture, so the last one stays.
        guard type == .screen, sampleBuffer.isValid,
              let info = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = info.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let pixels = sampleBuffer.imageBuffer else { return }
        lock.lock(); let first = newest == nil; newest = pixels; lock.unlock()
        if first, CommandLine.arguments.contains("--verbose") {
            print("kaleidoscope: first screen frame \(CVPixelBufferGetWidth(pixels))x\(CVPixelBufferGetHeight(pixels))")
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in self?.onStop?(error) }
    }
}

// MARK: - Drawing off the main thread

/// Draws the kaleidoscope on its own queue. Waiting for the screen to take a frame can stall (for up to a second
/// while macOS switches desktops), and that must never hold up the rest of Barbeat: while a frame is still being
/// drawn (or waiting for a drawable), the next one is skipped.
private final class KaleidoscopeDrawer {
    private let queue = DispatchQueue(label: "com.ia.Barbeat.kaleidoscope.draw", qos: .userInteractive)
    private let lock = NSLock()
    private var busy = false
    /// The last screen frame handed to the renderer (only touched on `queue`).
    private var takenFrame: CVPixelBuffer?
    /// Called on the main thread when the screen kept a frame waiting (seconds waited).
    var onStall: ((Double) -> Void)?

    /// Starts drawing one frame, unless the last one is still on its way. Returns false if it skipped.
    @discardableResult
    func draw(into layer: CAMetalLayer, pixels: CVPixelBuffer?, params: KaleidoscopeRenderer.Params,
              extras: KaleidoscopeRenderer.Extras) -> Bool {
        lock.lock()
        if busy { lock.unlock(); return false }
        busy = true
        lock.unlock()
        queue.async { [self] in
            defer { lock.lock(); busy = false; lock.unlock() }
            guard let renderer = KaleidoscopeRenderer.shared, let commands = renderer.queue.makeCommandBuffer() else { return }
            var params = params
            if let pixels, pixels !== takenFrame {
                takenFrame = pixels
                renderer.take(pixels, commands: commands)
            }
            params.sourceAspect = renderer.pictureAspect
            let asked = CACurrentMediaTime()
            let drawable = layer.nextDrawable()
            let waited = CACurrentMediaTime() - asked
            if waited > 0.2 {
                DispatchQueue.main.async { [weak self] in self?.onStall?(waited) }
            }
            guard let drawable else {
                commands.commit()
                return
            }
            if renderer.hasPicture {
                renderer.encode(into: drawable.texture, params: params, extras: extras, commands: commands)
            } else {
                renderer.clear(drawable.texture, commands: commands)
            }
            commands.present(drawable)
            commands.commit()
        }
        return true
    }

    /// Before a new show: forget the last show's pictures.
    func reset() {
        queue.async { [self] in
            takenFrame = nil
            KaleidoscopeRenderer.shared?.forget()
        }
    }
}

// MARK: - The show

/// Starts and stops the kaleidoscope, and draws it every frame from the render loop.
final class KaleidoscopeController: ObservableObject {
    static let shared = KaleidoscopeController()

    @Published private(set) var running = false
    /// Why the last start didn't work, for the Settings page (nil when fine).
    @Published private(set) var problem: String?
    /// Called when `running` changes (the render loop runs while the kaleidoscope does).
    var onRunningChange: (() -> Void)?

    private let settings = KaleidoscopeSettings.shared
    private var window: KaleidoscopeWindow?
    private var capture: KaleidoscopeCapture?
    /// The camera being mirrored instead of the screen, if any.
    private var camera: CameraCapture.Config?
    private var cameraWarned = false
    private let drawer = KaleidoscopeDrawer()
    private let beat = BeatPulse()
    private var params = KaleidoscopeRenderer.Params()
    private var clock: Double = 0
    private var silence: Double = .infinity
    private var stopping = false
    private var extras = KaleidoscopeRenderer.Extras()
    private let verbose = CommandLine.arguments.contains("--verbose")
    private var lastLog: Double = 0
    private var frames = 0
    private var skipped = 0
    /// The display the show is on, and how tall its menu bar (or the band where it would be) is, in points.
    private var displayID: CGDirectDisplayID = 0
    private var topBand: CGFloat = 0
    /// When the screen capture last broke (it's restarted a few times before the show gives up).
    private var captureFailures: [CFTimeInterval] = []
    private var lastMenuCheck: CFTimeInterval = 0
    private var spaceObserver: NSObjectProtocol?
    /// Whether the show's desktop is the one showing. On another one it rests: no capture, no drawing.
    private var onItsDesktop = true
    // The 3D tube: how it's turned, how fast it still turns after a drag, how near it is (scroll and pinch),
    // and how far the picture is into 3D (0 flat ... 1 tube).
    private var yaw: Float = 0
    private var pitch: Float = 0
    private var yawSpeed: Float = 0
    private var pitchSpeed: Float = 0
    /// How near the tube is (scroll, pinch or the Distance slider): below 1 closer, above farther.
    @Published var nearness: Float = 1
    static let nearnessRange: ClosedRange<Float> = 0.45...2.6
    private var shapeMix: Float = 0
    /// The wander's own clock (Wander speed sets how fast it runs), and how far each stamp has turned.
    private var wanderClock: Double = 0
    private var stampTurn: Float = 0
    /// The twist as it moves with the music: now, which way the last beat threw it, and the beats counted.
    private var twistNow: Float = 0
    private var twistSide: Float = 1
    private var twistBeats = 0
    /// The stamp picture loaded for the show (its settings version), so a new one is loaded once.
    private var loadedStamp: Int?
    /// The "?" panel with the sliders, while it's open.
    private var controls: KaleidoscopeControlsPanel?
    private var dragging = false
    /// R was pressed: turning back to face down the tube.
    private var straightening = false
    /// A tube let go keeps drifting slowly (not while it faces you straight).
    private var drifts = false
    private var lastDesktopCheck: CFTimeInterval = 0
    /// Set by the render loop: on battery the screen is captured at 30 frames a second instead of 60.
    var onBattery = false

    private init() {
        drawer.onStall = { [weak self] waited in self?.stalled(waited: waited) }
    }

    /// Starts the show on the screen the pointer is on. Asks for Screen Recording first if needed.
    func start() {
        guard !running else { return }
        guard KaleidoscopeRenderer.shared != nil else {
            problem = "This Mac's graphics couldn't start the kaleidoscope."
            return
        }
        camera = PictureChoice.camera(settings: .shared)
        if let camera {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized:
                break
            case .notDetermined:
                CameraAccess.ask { [weak self] allowed in
                    self?.problem = allowed ? nil : "Barbeat needs camera access to mirror \(camera.name)."
                }
                problem = "Allow the camera, then start the kaleidoscope again."
                return
            default:
                problem = "Barbeat needs camera access to mirror \(camera.name). Allow it under Privacy & Security › Camera, or watch the screen instead."
                return
            }
        } else if !CGPreflightScreenCaptureAccess() {
            let alert = NSAlert()
            alert.messageText = "Let Barbeat see your screen for the kaleidoscope?"
            alert.informativeText = """
                The kaleidoscope mirrors what's on your screen, so Barbeat needs to see it. Each frame goes straight to the graphics chip and is thrown away: nothing is recorded, saved or sent.

                Next, macOS asks you to allow Barbeat under Screen & System Audio Recording. Then start the kaleidoscope again.
                """
            alert.addButton(withTitle: "Continue")
            alert.addButton(withTitle: "Not Now")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn { CGRequestScreenCaptureAccess() }
            problem = CGPreflightScreenCaptureAccess() ? nil : "Barbeat needs Screen Recording for the kaleidoscope."
            return
        }
        problem = nil
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }) ?? NSScreen.screens.first
        else { return }

        // Close the menu bar panel if it's open, so the click that closes it doesn't stop the show.
        NSApp.windows.filter { $0.isVisible && $0.className.contains("MenuBarExtra") }.forEach { $0.orderOut(nil) }

        displayID = screen.displayID
        // The menu bar's height here; without one (it hides itself, or an app is in full screen) the band around the
        // notch, and at least a standard menu bar's height, since the menu bar can still slide in.
        topBand = max(OverlayWindow.menuBarHeight(on: screen) ?? 0, screen.safeAreaInsets.top.rounded(.up),
                      NSStatusBar.system.thickness)
        params = KaleidoscopeRenderer.Params()
        params.aspect = Float(screen.frame.width / max(1, screen.frame.height))
        params.sourceAspect = params.aspect
        params.fade = 0
        let tube = settings.shape == .tube
        shapeMix = tube ? 1 : 0
        yaw = tube ? 0.55 : 0
        pitch = tube ? -0.3 : 0
        yawSpeed = 0
        pitchSpeed = 0
        nearness = 1
        dragging = false
        straightening = false
        drifts = tube
        beat.reset()
        drawer.reset()
        clock = 0
        frames = 0
        skipped = 0
        captureFailures = []
        stopping = false
        onItsDesktop = true
        cameraWarned = false
        wanderClock = 0
        stampTurn = 0
        twistNow = Float(settings.twist)
        loadStampIfNeeded()
        NSApp.activate(ignoringOtherApps: true)
        openWindow(on: screen)
        startCapture()
        // Switching desktops: keep the show in front and the keys coming to it (another app becomes active there).
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.spaceChanged()
        }
        running = true
        onRunningChange?()
        kaleidoscopeLog.notice("started on display \(self.displayID, privacy: .public), menu bar band \(Double(self.topBand), privacy: .public) pt")
        if verbose { print("kaleidoscope: started on display \(screen.displayID), \(settings.segments) mirrors, menu bar band \(topBand) pt") }
    }

    /// Fades out, then closes.
    func stop() {
        guard running, !stopping else { return }
        stopping = true
    }

    private func openWindow(on screen: NSScreen) {
        let window = KaleidoscopeWindow(screen: screen)
        window.onStop = { [weak self] in self?.stop() }
        window.controller = self
        self.window = window
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    private func startCapture() {
        guard let window else { return }
        if let camera {
            // The camera is shared with Screen colors; the show just asks for every frame.
            CameraCapture.shared.use(.show, camera)
            return
        }
        capture?.stop()
        let capture = KaleidoscopeCapture()
        capture.onStop = { [weak self, weak capture] error in
            guard let self, let capture, capture === self.capture else { return }
            self.captureBroke(error)
        }
        self.capture = capture
        capture.start(display: displayID, without: CGWindowID(window.windowNumber),
                      alsoWithout: EffectsPadWindow.windowID.map { [$0] } ?? [], topBand: topBand,
                      frameRate: onBattery ? 30 : 60)
    }

    /// The screen capture stopped by itself: start it again, unless it keeps breaking.
    private func captureBroke(_ error: Error) {
        guard running, !stopping, onItsDesktop else { return }
        let now = CACurrentMediaTime()
        captureFailures = captureFailures.filter { now - $0 < 10 } + [now]
        kaleidoscopeLog.error("screen capture stopped (\(self.captureFailures.count, privacy: .public) in 10 s): \(error.localizedDescription, privacy: .public)")
        if verbose { print("kaleidoscope: screen capture stopped: \(error.localizedDescription)") }
        guard captureFailures.count <= 3 else {
            problem = "The screen capture stopped: \(error.localizedDescription)"
            finish()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.running, !self.stopping, self.onItsDesktop else { return }
            self.startCapture()
        }
    }

    /// Another desktop: the show stays on its own one. While another shows, it rests (no capture, no drawing);
    /// back on its desktop it captures again and takes the keys (Esc). Barbeat isn't made the active app here,
    /// which could pull you to another desktop.
    private func spaceChanged() {
        guard running, let window else { return }
        lastDesktopCheck = CACurrentMediaTime()
        let here = window.isOnActiveSpace
        guard here != onItsDesktop else { return }
        onItsDesktop = here
        kaleidoscopeLog.notice("\(here ? "back on its desktop" : "another desktop: resting", privacy: .public)")
        if verbose { print("kaleidoscope: \(here ? "back on its desktop" : "another desktop: resting")") }
        if here {
            startCapture()
            window.makeKey()
        } else {
            capture?.stop()
            capture = nil
            if camera != nil { CameraCapture.shared.use(.show, nil) }
        }
    }

    /// The camera the show mirrors went away, or can't be read: say so on the Settings page (the show stays up).
    private func checkCamera() {
        guard camera != nil, !cameraWarned else { return }
        let text: String?
        switch CameraCapture.shared.state {
        case .missing(let name): text = "\(name) isn't connected, so there's nothing to mirror."
        case .waiting(let name): text = "No picture is coming from \(name)."
        case .failed(let message): text = message
        case .denied, .needsPermission: text = "Barbeat needs camera access to mirror the camera."
        default: text = nil
        }
        if let text {
            cameraWarned = true
            problem = text
            kaleidoscopeLog.notice("camera: \(text, privacy: .public)")
        }
    }

    /// The screen kept a frame waiting: macOS holds the frames while it switches desktops. The show skips frames
    /// meanwhile and carries on by itself; this only notes it.
    private func stalled(waited: Double) {
        guard running else { return }
        kaleidoscopeLog.notice("the screen held its frames for \(waited, format: .fixed(precision: 2), privacy: .public) s")
        if verbose { print(String(format: "kaleidoscope: the screen held its frames for %.2f s", waited)) }
    }

    /// Like a full-screen app: pointing at the top of the screen brings the menu bar back; it goes again once the
    /// pointer leaves it and no menu is open.
    private func updateMenuBar(_ window: KaleidoscopeWindow, now: CFTimeInterval) {
        let pointer = NSEvent.mouseLocation, f = window.frame
        let inBar = pointer.x >= f.minX && pointer.x <= f.maxX && pointer.y <= f.maxY + 1 && pointer.y >= f.maxY - topBand - 2
        if inBar && (window.menuBarShowing || pointer.y >= f.maxY - 2) {
            window.menuBarShowingUntil = now + 0.6
        } else if now < window.menuBarShowingUntil, now - lastMenuCheck > 0.25 {
            // Still showing: keep it while a menu or Barbeat's panel is open (looked up a few times a second).
            lastMenuCheck = now
            let panelOpen = NSApp.windows.contains { $0.isVisible && $0.className.contains("MenuBarExtra") }
            if panelOpen || OverlayWindow.otherAppMenuIsOpen() { window.menuBarShowingUntil = now + 0.5 }
        }
        window.menuBarShowing = now < window.menuBarShowingUntil
    }

    /// Every frame from the render loop: moves the pattern with the music and draws it.
    func tick(analyzer: SpectrumAnalyzer, sound: Float, colors: FrameColors, tempo: BeatTracker, dt: Double) {
        guard running, let window, KaleidoscopeRenderer.shared != nil else { return }
        // Now and then, look whether its desktop is showing (in case a desktop switch went unannounced).
        let now = CACurrentMediaTime()
        if now - lastDesktopCheck > 1 { spaceChanged() }
        guard onItsDesktop else {
            // Stopped from another desktop: nothing to fade, it isn't showing.
            if stopping { finish() }
            return
        }
        clock += dt
        silence = sound > 0.0005 ? 0 : silence + dt
        let playing = silence < 1.2
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let value = beat.frame(kick: analyzer.mid.kick, intensity: analyzer.mid.pulse, playing: playing,
                               reduceMotion: reduceMotion, dt: dt, tempo: tempo)
        let dtf = Float(dt), t = Float(clock)
        let loud = min(1, analyzer.mid.pulse)

        // Fade in at the start (half a second) and out when stopping (a third of one).
        params.fade = stopping ? max(0, params.fade - dtf * 3) : min(1, params.fade + dtf * 2)
        if stopping, params.fade <= 0 {
            finish()
            return
        }
        updateMenuBar(window, now: CACurrentMediaTime())
        // Turning: with a steady tempo, one wedge every bar (four beats) at the middle setting, a bit faster when
        // the music is loud; without one, a slow drift that speeds up with the music.
        let spin = Float(settings.spin) * (reduceMotion ? 0.3 : 1)
        let wedge = 2 * Float.pi / Float(settings.segments)
        let speed: Float = tempo.confidence >= BeatTracker.sure && tempo.bpm > 0
            ? wedge / (4 * 60 / tempo.bpm) * spin * 2 * (0.6 + 0.6 * loud)
            : spin * (0.08 + 0.7 * loud)
        params.rotation = (params.rotation + dtf * speed).truncatingRemainder(dividingBy: 2 * .pi)
        // Beats zoom in a little, push the tunnel on and bend the crystal.
        let zoomTarget = 1 + (reduceMotion ? 0 : Float(settings.beatZoom) * 0.24 * value)
        params.zoom += (zoomTarget - params.zoom) * min(1, dtf * 14)
        params.travel += dtf * (0.04 + 0.9 * value * (reduceMotion ? 0.3 : 1)) * (0.3 + Float(settings.spin))
        params.travel = params.travel.truncatingRemainder(dividingBy: 1000)
        params.fold = 0.35 + 0.25 * sin(t * 0.11) + 0.12 * value
        params.segments = Float(settings.segments)
        params.pattern = Float(KaleidoscopePattern.allCases.firstIndex(of: settings.pattern) ?? 1)
        params.time = t
        params.beat = value
        params.vivid = settings.colors == .natural ? 0 : Float(settings.vividLevel)
        params.tint = settings.colors == .barbeat ? 1 : 0
        params.flower = settings.flower ? Float(settings.flowerLevel) : 0
        params.glow = settings.glow ? Float(settings.glowLevel) : 0
        // The stamp: grows on the beat, each copy turning in place.
        loadStampIfNeeded()
        let stampAspect = KaleidoscopeRenderer.shared?.stampAspect
        params.stampOpacity = settings.stamp && stampAspect != nil ? Float(settings.stampOpacity) : 0
        params.stampAspect = stampAspect ?? 1
        params.stampSize = Float(settings.stampSize) * (1 + (reduceMotion ? 0 : 0.45 * Float(settings.stampPulse) * value))
        params.stampDistance = Float(settings.stampDistance)
        stampTurn = (stampTurn + dtf * Float(settings.stampSpin) * 2.2 * (reduceMotion ? 0.3 : 1))
            .truncatingRemainder(dividingBy: 2 * .pi)
        params.stampTurn = stampTurn
        params.stampTint = Float(settings.stampTint)
        params.scale = Float(settings.zoom)
        // Twist with the music: each beat throws the spiral the other way, and it sways with the loudness.
        if beat.beats != twistBeats {
            twistBeats = beat.beats
            twistSide = -twistSide
        }
        let react = Float(settings.twistBeat) * (reduceMotion ? 0.3 : 1)
        let twistGoal = Float(settings.twist)
            + react * (0.9 * value * twistSide + 0.35 * loud * sin(t * 0.6))
        twistNow += (twistGoal - twistNow) * min(1, dtf * 10)
        params.twist = twistNow
        // 3D: eases toward the chosen shape; a tube let go keeps turning, slowing to a gentle drift.
        shapeMix += ((settings.shape == .tube ? 1 : 0) - shapeMix) * min(1, dtf * 4)
        if straightening {
            let yawGoal = (yaw / .pi).rounded() * .pi, pitchGoal = (pitch / .pi).rounded() * .pi
            yaw += (yawGoal - yaw) * min(1, dtf * 4)
            pitch += (pitchGoal - pitch) * min(1, dtf * 4)
            yawSpeed = 0
            pitchSpeed = 0
            if abs(yawGoal - yaw) < 0.002, abs(pitchGoal - pitch) < 0.002 { straightening = false }
        } else if !dragging {
            yaw += yawSpeed * dtf
            pitch += pitchSpeed * dtf
            let keep = exp(-dtf * 1.1)
            let drift: Float = drifts && settings.shape == .tube && !reduceMotion
                ? 0.18 * Float(settings.spin) * (yawSpeed < 0 ? -1 : 1) : 0
            yawSpeed = drift + (yawSpeed - drift) * keep
            pitchSpeed *= keep
        }
        yaw = yaw.truncatingRemainder(dividingBy: 2 * .pi)
        pitch = pitch.truncatingRemainder(dividingBy: 2 * .pi)
        params.shape = shapeMix
        params.yaw = yaw
        params.pitch = pitch
        params.distance = KaleidoscopeRenderer.tubeDistance(yaw: yaw, pitch: pitch, nearness: nearness)
        wanderClock += dt * settings.wanderSpeed
        if settings.wander {
            let w = Float(wanderClock)
            params.center = SIMD2(0.5 + 0.22 * sin(w * 0.071) * cos(w * 0.023), 0.5 + 0.18 * sin(w * 0.053 + 1.3))
        } else {
            params.center += (SIMD2(0.5, 0.5) - params.center) * min(1, dtf * 2)
        }

        // Barbeat's colors and the spectrum (32 bands: quick to open, slower to close).
        for (i, u) in [0, 1.0 / 3, 2.0 / 3, 1].enumerated() {
            let c = colors.gradient.color(at: CGFloat(u))
            extras.palette[i] = SIMD4(Float(c.r), Float(c.g), Float(c.b), 1)
        }
        let levels = analyzer.mid.levels
        let count = KaleidoscopeRenderer.bandCount
        for i in 0..<count {
            var level: Float = 0
            if !levels.isEmpty {
                let from = i * levels.count / count, to = max(from + 1, (i + 1) * levels.count / count)
                level = levels[from..<min(to, levels.count)].max() ?? 0
            }
            let old = extras.bands[i]
            extras.bands[i] = old + (level - old) * (level > old ? 0.6 : 0.15)
        }

        guard let metalLayer = window.view.metalLayer else { return }
        if camera != nil, Int(clock * 2) != Int((clock - dt) * 2) { checkCamera() }
        let pixels = camera != nil ? CameraCapture.shared.latestFrame : capture?.latest
        if drawer.draw(into: metalLayer, pixels: pixels, params: params, extras: extras) {
            frames += 1
        } else {
            skipped += 1
        }
        if verbose, clock - lastLog >= 1 {
            lastLog = clock
            print(String(format: "kaleidoscope: %d frames (%d skipped), %@, beat %.2f, zoom %.3f, tempo %.1f BPM (sure %.2f), beats %d%@",
                         frames, skipped, settings.pattern.rawValue, value, params.zoom, tempo.bpm, tempo.confidence, beat.beats,
                         window.menuBarShowing ? ", menu bar showing" : ""))
        }
    }

    // MARK: Turning it by hand

    /// A drag started on the show: a flat kaleidoscope becomes the 3D tube.
    func dragBegan() {
        dragging = true
        straightening = false
        yawSpeed = 0
        pitchSpeed = 0
        if settings.shape == .flat { settings.shape = .tube }
    }

    /// The pointer moved by (dx, dy) points (up is positive) in `dt` seconds: the tube turns with it.
    func dragged(dx: CGFloat, dy: CGFloat, dt: Double) {
        let perPoint: Float = 0.0055
        let turnYaw = Float(dx) * perPoint, turnPitch = -Float(dy) * perPoint
        yaw += turnYaw
        pitch += turnPitch
        if dt > 0.001 {
            yawSpeed = yawSpeed * 0.6 + turnYaw / Float(dt) * 0.4
            pitchSpeed = pitchSpeed * 0.6 + turnPitch / Float(dt) * 0.4
        }
    }

    /// Let go: it keeps turning the way it was thrown (not if the pointer had stopped first).
    func dragEnded(stillFor: Double) {
        dragging = false
        drifts = true
        if stillFor > 0.08 {
            yawSpeed = 0
            pitchSpeed = 0
        }
        yawSpeed = max(-6, min(6, yawSpeed))
        pitchSpeed = max(-6, min(6, pitchSpeed))
    }

    /// Scroll or pinch; `factor` above 1 is closer. The tube comes nearer, a flat kaleidoscope zooms in.
    func zoom(by factor: Double) {
        guard factor.isFinite, factor > 0 else { return }
        if settings.shape == .tube {
            nearness = min(Self.nearnessRange.upperBound, max(Self.nearnessRange.lowerBound, nearness / Float(factor)))
        } else {
            let range = KaleidoscopeSettings.zoomRange
            settings.zoom = min(range.upperBound, max(range.lowerBound, settings.zoom / factor))
        }
    }

    /// R: the tube turns back to face down its middle.
    func straighten() {
        straightening = true
        drifts = false
    }

    /// F: between flat and the 3D tube (the tube swings into view).
    func toggleShape() {
        settings.shape = settings.shape == .flat ? .tube : .flat
        if settings.shape == .tube {
            straightening = false
            drifts = true
            yawSpeed = 0.9
            pitchSpeed = -0.4
        }
    }

    /// Loads the stamp picture when it changed (or for the first show).
    private func loadStampIfNeeded() {
        guard loadedStamp != settings.stampVersion, let renderer = KaleidoscopeRenderer.shared else { return }
        loadedStamp = settings.stampVersion
        renderer.setStamp(settings.stampName == nil ? nil : KaleidoscopeStamp.image(at: KaleidoscopeStamp.storedURL))
    }

    // MARK: The "?" panel

    var controlsShowing: Bool { controls?.isVisible == true }

    /// ?: opens or closes the panel with the sliders, at the right of the show's screen.
    func toggleControls() {
        if controlsShowing {
            closeControls()
            return
        }
        guard let window, let screen = window.screen else { return }
        let panel = controls ?? KaleidoscopeControlsPanel(settings: settings, controller: self)
        panel.onKey = { [weak self, weak window] event in
            guard let self else { return false }
            return window.map { self.handleKey(event, in: $0) } ?? false
        }
        controls = panel
        panel.place(on: screen)
        panel.orderFrontRegardless()
        kaleidoscopeLog.notice("controls opened at level \(panel.level.rawValue, privacy: .public) (show at \(window.level.rawValue, privacy: .public)), \(Int(panel.frame.width), privacy: .public)x\(Int(panel.frame.height), privacy: .public) pt, visible \(panel.isVisible, privacy: .public)")
    }

    func closeControls() {
        controls?.orderOut(nil)
        window?.makeKey()
    }

    /// Keys while the show (or its panel) is in front. Returns false for keys it doesn't use.
    fileprivate func handleKey(_ event: NSEvent, in window: KaleidoscopeWindow) -> Bool {
        if event.keyCode == 53 {   // Esc: closes the panel first, then the show
            controlsShowing ? closeControls() : stop()
            return true
        }
        // ? (or / without Shift) opens and closes the panel.
        if let typed = event.characters, typed == "?" || typed == "/" {
            kaleidoscopeLog.notice("? pressed")
            toggleControls()
            return true
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "r": straighten()
        case "f": toggleShape()
        // H and the number keys are the Effects Pad's.
        case let key? where key == "h" || Int(key) != nil: return EffectsController.shared.handleKey(event)
        default: return false
        }
        return true
    }

    /// Takes everything down at once.
    private func finish() {
        controls?.orderOut(nil)
        controls = nil
        capture?.stop()
        capture = nil
        if camera != nil { CameraCapture.shared.use(.show, nil) }
        camera = nil
        window?.orderOut(nil)
        window = nil
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        spaceObserver = nil
        stopping = false
        guard running else { return }
        running = false
        onRunningChange?()
        kaleidoscopeLog.notice("stopped after \(self.frames, privacy: .public) frames (\(self.skipped, privacy: .public) skipped)")
        if verbose { print("kaleidoscope: stopped after \(frames) frames, \(skipped) skipped") }
    }
}

// MARK: - The panel row

/// The Kaleidoscope row in the menu bar panel.
struct KaleidoscopeRow: View {
    @ObservedObject var controller: KaleidoscopeController
    @ObservedObject var settings: KaleidoscopeSettings

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "circle.hexagongrid")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(controller.running ? Color.accentColor : Color.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text("Kaleidoscope").font(.callout)
                Text(controller.running ? "Press ? for sliders. Drag to turn it in 3D, scroll to zoom. Click or Esc stops it."
                                        : "Show mode · \(settings.summary)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button("Options…") { SettingsWindow.show(.kaleidoscope) }
                .controlSize(.small)
            Button(controller.running ? "Stop" : "Start") {
                controller.running ? controller.stop() : controller.start()
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
        .help("Turns your screen into a kaleidoscope that moves with the music")
    }
}

// MARK: - The Settings page

struct KaleidoscopePage: View {
    @ObservedObject var settings: KaleidoscopeSettings
    @ObservedObject var controller: KaleidoscopeController

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 12) {
                Button(controller.running ? "Stop" : "Start Kaleidoscope") {
                    controller.running ? controller.stop() : controller.start()
                }
                .controlSize(.large)
                Text("Press ? while it runs for sliders. Drag to turn it in 3D, scroll or pinch to zoom. Click or press Esc to stop.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                if controller.running { TempoBadge() }
            }
            if let problem = controller.problem {
                Text(problem).font(.callout).foregroundStyle(.orange)
            }
            SettingsSection("Pattern", caption: settings.pattern.help) {
                Picker("Pattern", selection: $settings.pattern) {
                    ForEach(KaleidoscopePattern.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            SettingsSection("Shape", caption: settings.shape.help) {
                Picker("Shape", selection: $settings.shape) {
                    ForEach(KaleidoscopeShape.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            SettingsSection("Size and twist", caption: "Zoom out to see much more of the pattern, like a giant canvas (great on an ultrawide screen); scrolling or pinching while it runs does the same. Twist turns the wedges into a spiral; Twist on beat makes it swing with the music.") {
                SettingsSlider("Zoom out", value: $settings.zoom, in: KaleidoscopeSettings.zoomRange,
                               text: String(format: "%.1f×", settings.zoom))
                SettingsSlider("Twist", value: $settings.twist, in: -1...1,
                               text: abs(settings.twist) < 0.03 ? "None" : "\(Int((settings.twist * 100).rounded()))%")
                SettingsSlider("Twist on beat", value: $settings.twistBeat, in: 0...1, text: percentText(settings.twistBeat))
                    .help("Each beat throws the spiral one way, then the other, and it sways with how loud the music is.")
            }
            SettingsSection("Colors") {
                Picker("Colors", selection: $settings.colors) {
                    ForEach(KaleidoscopeColors.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                if settings.colors != .natural {
                    SettingsSlider("Vivid", value: $settings.vividLevel, in: 0...2, text: percentText(settings.vividLevel, off: "Plain"))
                }
                Toggle("Music flower: the spectrum in Barbeat's colors, opening with the sound", isOn: $settings.flower)
                    .toggleStyle(.checkbox)
                SettingsSlider("Flower strength", value: $settings.flowerLevel, in: 0...2, text: percentText(settings.flowerLevel))
                    .disabled(!settings.flower)
                Toggle("Glow that swells on the beat", isOn: $settings.glow)
                    .toggleStyle(.checkbox)
                SettingsSlider("Glow strength", value: $settings.glowLevel, in: 0...2, text: percentText(settings.glowLevel))
                    .disabled(!settings.glow)
            }
            SettingsSection("Your picture", caption: "Your own picture, once in every wedge: the mirrors repeat it around the middle, every other copy flipped. A PNG with see-through parts works best (a heart, a star, a logo); your screen shows through around it. It pulses on the beat, can spin, and in the tunnel flows toward you.") {
                KaleidoscopeStampControls(settings: settings)
            }
            SettingsSection("Mirrors", caption: "How many mirrored wedges make the circle.") {
                Picker("Mirrors", selection: $settings.segments) {
                    ForEach(KaleidoscopeSettings.segmentChoices, id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            SettingsSection("Motion", caption: "It follows the music's tempo: at the middle setting it turns one wedge every bar, and every beat zooms in a little (and pushes the tunnel on).") {
                SettingsSlider("Turning", value: $settings.spin, in: 0...1, text: "\(Int((settings.spin * 100).rounded()))%")
                SettingsSlider("Beat zoom", value: $settings.beatZoom, in: 0...1,
                               text: "\(Int((settings.beatZoom * 100).rounded()))%")
                Toggle("Wander slowly across the screen", isOn: $settings.wander)
                    .toggleStyle(.checkbox)
                    .help("The middle of the pattern drifts over your screen, so the picture keeps changing.")
                SettingsSlider("Wander speed", value: $settings.wanderSpeed, in: 0...3,
                               text: String(format: "%.1f×", settings.wanderSpeed))
                    .disabled(!settings.wander)
                Button("Reset Sliders") { settings.resetSliders() }
                    .help("Puts every slider back to how it started. The pattern, shape, mirrors, colors and picture stay.")
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                note("It covers the whole screen the pointer is on, menu bar included. Point at the top of the screen to bring the menu bar back. Barbeat's edge glow is mirrored in too.")
                note("It stays on the desktop you start it on. Other desktops look as usual, and the show picks up again when you come back.")
                note("It mirrors the same picture as Screen colors: your screen, or the camera or capture device chosen under Screen colors › What it watches (an HDMI capture device makes a console or Apple TV the kaleidoscope).")
                note("Watching the screen needs Screen Recording (the same permission as Screen colors); a camera needs camera access. Frames go straight to the graphics chip and are thrown away: nothing is recorded, saved or sent. Copy-protected video shows as black.")
                note("While it runs: press ? for a panel of sliders that change it live (? or Esc closes it). Drag to turn it in 3D (a flat one becomes the tube), let go to set it spinning, scroll or pinch to zoom. R turns the tube back to face you; F switches between flat and the tube. Drop a picture on it to make it your picture.")
                note("With Reduce motion on it turns slowly and doesn't zoom.")
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
