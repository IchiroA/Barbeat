// Part of Barbeat, by Ichiro Ashihara (@IchiroA). MIT License.
import Foundation
import Metal
import simd

/// Mosaic, Neon lines, Comic dots, Broken glass and Echo: each turns the screen into something else. They share this
/// one class and its shaders. To add one: a case here, one in `EffectKind` and one in the shader's `look_fragment`.
enum ScreenLook: Int { case mosaic, neon, comic, glass, echo }

final class LookEffect: StageEffect {
    /// (All floats, then the colors, so Swift and Metal agree on where everything is.)
    private struct Params {
        var aspect: Float = 1.6, time: Float = 0, beat: Float = 0
        /// The beat's hit, fading, times the Beat slider.
        var kick: Float = 0
        var energy: Float = 0, bass: Float = 0
        /// How far through its loop the mosaic is, 0...1.
        var phase: Float = 0
        /// The echo: how much of the last frame stays, and how much it grows.
        var keep: Float = 0.9, grow: Float = 1
        var width: Float = 1280, calm: Float = 1, presence: Float = 0
        var look: Float = 0
        /// The look's own two sliders, as what the shader needs.
        var a1: Float = 0, a2: Float = 0, spare: Float = 0
        var a = SIMD4<Float>(), b = SIMD4<Float>(), c = SIMD4<Float>()
    }

    private let device: MTLDevice
    private let look: ScreenLook
    private let main: MTLRenderPipelineState
    private let trail: MTLRenderPipelineState
    private var picture: MTLTexture?
    private var trails: [MTLTexture] = []
    private var newest = 0, running = false
    private var kick: Float = 0, phase: Float = 0, last = -1.0

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Params {
        float aspect, time, beat, kick, energy, bass, phase, keep, grow, width, calm, presence, look, a1, a2, spare;
        float4 a, b, c;
    };
    struct Out { float4 position [[position]]; float2 uv; };
    vertex Out look_vertex(uint id [[vertex_id]]) {
        float2 p = float2((id << 1) & 2, id & 2);
        Out o; o.position = float4(p * 2 - 1, 0, 1); o.uv = float2(p.x, 1 - p.y); return o;
    }
    constexpr sampler smp(filter::linear, mip_filter::linear, address::mirrored_repeat);
    static float2 hash2(float2 p) { p = float2(dot(p, float2(127.1, 311.7)), dot(p, float2(269.5, 183.3))); return fract(sin(p) * 43758.5453); }
    static float luma(float3 c) { return dot(c, float3(0.299, 0.587, 0.114)); }
    static float3 palette(float t, constant Params &w) {
        t = fract(t) * 3;
        return t < 1 ? mix(w.a.rgb, w.b.rgb, t) : t < 2 ? mix(w.b.rgb, w.c.rgb, t - 1) : mix(w.c.rgb, w.a.rgb, t - 2);
    }
    // How sharply the picture changes at uv, seen as blurry as `lod`.
    static float edge(texture2d<float> pic, float2 uv, float lod) {
        float2 e = exp2(lod) / float2(pic.get_width(), pic.get_height());
        float3 x = pic.sample(smp, uv + float2(e.x, 0), level(lod)).rgb - pic.sample(smp, uv - float2(e.x, 0), level(lod)).rgb;
        float3 y = pic.sample(smp, uv + float2(0, e.y), level(lod)).rgb - pic.sample(smp, uv - float2(0, e.y), level(lod)).rgb;
        return sqrt(dot(x, x) + dot(y, y));
    }

    // The screen shrinks to one tile among many. The tiles take on the picture's colors, and from far enough away they
    // are the picture: then it all starts again, without a seam.
    static float3 mosaic(float2 uv, constant Params &w, texture2d<float> pic) {
        float n = w.a1;                 // (odd, so one tile sits exactly in the middle)
        float z = w.phase;
        z = saturate(z + 0.012 * w.kick * sin(z * M_PI_F));
        float2 big = 0.5 + (uv - 0.5) * pow(n, z - 1), at = big * n, cell = floor(at), f = at - cell;
        float across = pow(n, z);       // tiles across the screen
        float3 tint = pic.sample(smp, (cell + 0.5) / n, level(log2(pic.get_width() / n))).rgb;
        // A ring of tiles turning over runs out from the middle on the beat.
        float from = length((cell + 0.5 - n * 0.5) * float2(w.aspect, 1)) / (across * w.aspect), ring = fract(w.beat / 2) * 1.6;
        float turn = exp(-pow((from - ring) * 6, 2.0)) * smoothstep(0.30, 0.45, z) * min(1.0, w.kick + 0.35) * w.calm;
        float wide = max(0.04, abs(cos(turn * M_PI_F))), grout = 0.035 * smoothstep(0.08, 0.3, z) * smoothstep(1.0, 0.7, z);
        float2 q = (f - 0.5) / float2(wide, 1) / (1 - grout) + 0.5;
        float lod = max(0.0, log2(pic.get_width() * across / w.width));
        float3 tile = pic.sample(smp, clamp(q, 0.0, 1.0), level(lod)).rgb;
        float mixed = 0.85 * smoothstep(0.05, 0.4, z);
        float3 c = mix(tile, tint * (0.45 + 1.1 * luma(tile)) + 0.12 * tile, mixed);
        c *= 1 + 0.5 * turn;
        float2 out = step(abs(q - 0.5), 0.5);
        c *= out.x * out.y;
        return mix(c, pic.sample(smp, big).rgb, smoothstep(0.74, 1.0, z));
    }

    // Only the outlines, in light. A brighter ring runs along them on the beat.
    static float3 neon(float2 uv, constant Params &w, texture2d<float> pic) {
        float sharp = edge(pic, uv, w.a1), line = smoothstep(0.10, 0.42, sharp);
        float glow = w.a2 * (0.55 * edge(pic, uv, 2.6) + 0.55 * edge(pic, uv, 3.8) + 0.45 * edge(pic, uv, 5.0));
        float2 p = (uv - 0.5) * float2(w.aspect, 1); float d = length(p);
        float ring = exp(-pow((d - fract(w.beat / 2) * 1.5) * 5, 2.0)) * w.kick;
        float3 hue = palette(uv.x * 0.6 + uv.y * 0.35 + w.beat / 16, w);
        float power = (0.55 + 0.45 * w.energy + 0.35 * w.bass) + 1.4 * ring;
        float3 c = hue * (line * 1.25 + glow * glow * 0.9 + glow * 0.28) * power;
        c += line * line * 0.45 * power;                             // the tube's white core
        return c + pic.sample(smp, uv, level(2)).rgb * 0.035;
    }

    // A printed page: ink outlines over dots that swell with the bass.
    static float3 comic(float2 uv, constant Params &w, texture2d<float> pic) {
        float cells = w.a1;
        float2 p = uv * float2(w.aspect, 1) * cells; const float s = 0.70710678;
        float2 r = float2(p.x * s - p.y * s, p.x * s + p.y * s), cell = floor(r) + 0.5, back = float2(cell.x * s + cell.y * s, -cell.x * s + cell.y * s);
        float2 at = back / cells / float2(w.aspect, 1);
        float lod = max(0.0, log2(pic.get_width() / (cells * w.aspect)) - 0.5);
        float3 c = pic.sample(smp, at, level(lod)).rgb;
        float l = luma(c);
        float3 pure = saturate(mix(float3(l), c, w.a2));
        float top = max(pure.r, max(pure.g, pure.b));
        float3 ink = pure / max(0.12, top);                          // full-strength color; the dot's size says how bright
        float size = sqrt(saturate(top)) * (0.62 + 0.10 * w.bass + 0.12 * w.kick), d = length(r - cell), soft = fwidth(d) + 0.02;
        float3 page = mix(ink * 0.10, ink, smoothstep(size + soft, size - soft, d));
        float3 flat = floor(pure * 4 + 0.5) / 4;
        page = mix(page, flat, 0.22);
        return page * (1 - 0.92 * smoothstep(0.16, 0.42, edge(pic, uv, 1.5)));
    }

    // Shards that jump apart on the beat and slide back. New cracks every few beats.
    static float3 glass(float2 uv, constant Params &w, texture2d<float> pic) {
        float2 p = uv * float2(w.aspect, 1) * w.a1, base = floor(p), f = p - base, nearest = 0, seed = 0;
        float set = floor(w.beat / w.a2), best = 9;
        for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
            float2 g = float2(x, y), at = g + 0.5 + (hash2(base + g + set * 17) - 0.5) * 0.9 - f; float d = dot(at, at);
            if (d < best) { best = d; nearest = at; seed = base + g; }
        }
        float rim = 9;
        for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
            float2 g = seed - base + float2(x, y), at = g + 0.5 + (hash2(base + g + set * 17) - 0.5) * 0.9 - f, to = at - nearest;
            if (dot(to, to) > 1e-4) rim = min(rim, dot((at + nearest) * 0.5, normalize(to)));
        }
        float2 r = hash2(seed + set * 17 + 3.7) - 0.5, middle = (p + nearest) / w.a1;
        float hit = (0.12 + w.kick) * w.calm * w.presence, angle = r.x * 0.5 * hit;
        float2 local = uv * float2(w.aspect, 1) - middle;
        local = float2(local.x * cos(angle) - local.y * sin(angle), local.x * sin(angle) + local.y * cos(angle)) * (1 - 0.10 * hit * (r.y + 0.5));
        float2 q = (middle + local + r * 0.11 * hit) / float2(w.aspect, 1);
        float2 split = r * 0.010 * (0.3 + hit);
        float3 c = float3(pic.sample(smp, q + split).r, pic.sample(smp, q).g, pic.sample(smp, q - split).b);
        c *= 1 + 0.55 * r.x * min(1.0, 0.35 + hit);
        float gap = 0.045 * hit;
        c *= smoothstep(gap * 0.4, gap + 0.012, rim);
        return c + palette(length(seed) * 0.13 + w.beat / 16, w) * exp(-pow((rim - gap - 0.018) * 60, 2.0)) * (0.18 + 0.75 * hit);
    }

    fragment float4 look_fragment(Out in [[stage_in]], constant Params &w [[buffer(0)]], texture2d<float> pic [[texture(0)]], texture2d<float> trail [[texture(1)]]) {
        float3 c;
        switch (int(w.look + 0.5)) {
        case 0: c = mosaic(in.uv, w, pic); break;
        case 1: c = neon(in.uv, w, pic); break;
        case 2: c = comic(in.uv, w, pic); break;
        case 3: c = glass(in.uv, w, pic); break;
        default: c = trail.sample(smp, in.uv).rgb;
        }
        return float4(saturate(c), 1);
    }

    // Echo: whatever is bright leaves copies that grow, turn and change color as they go.
    fragment float4 look_trail(Out in [[stage_in]], constant Params &w [[buffer(0)]], texture2d<float> pic [[texture(0)]], texture2d<float> last [[texture(1)]]) {
        float2 p = (in.uv - 0.5) * float2(w.aspect, 1); float turn = w.a2 * sin(w.beat * M_PI_F / 16) * w.calm;
        p = float2(p.x * cos(turn) - p.y * sin(turn), p.x * sin(turn) + p.y * cos(turn)) / w.grow;
        float3 old = last.sample(smp, p / float2(w.aspect, 1) + 0.5).rgb, now = pic.sample(smp, in.uv).rgb;
        float l = luma(old);
        old = mix(old, palette(w.beat / 16 + length(p) * 0.5, w) * l * 1.35, 0.07) * w.keep;
        return float4(max(now * smoothstep(0.02, 0.35, luma(now) + 0.12), max(old - 0.0015, 0)), 1);
    }
    """

    init?(device: MTLDevice, look: ScreenLook) {
        self.device = device
        self.look = look
        do {
            let library = try device.makeLibrary(source: Self.source, options: nil)
            func pipeline(_ name: String) throws -> MTLRenderPipelineState {
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = library.makeFunction(name: "look_vertex")
                d.fragmentFunction = library.makeFunction(name: name)
                d.colorAttachments[0].pixelFormat = EffectStage.format
                return try device.makeRenderPipelineState(descriptor: d)
            }
            main = try pipeline("look_fragment")
            trail = try pipeline("look_trail")
        } catch {
            print("Barbeat: the \(look) look failed to start: \(error)")
            return nil
        }
    }

    /// The look's own sliders, as the numbers the shader works with (the middle is how each was designed).
    private func settings(_ c: EffectControls) -> (Float, Float) {
        switch look {
        case .mosaic: return (2 * (4 + 12 * c["tiles"]).rounded() + 1, 0)
        case .neon: return (0.4 + 1.2 * c["lines"], 2 * c["glow"])
        case .comic: return (184 * exp2(-2 * c["dots"]), 3.8 * c["color"])
        case .glass: return (2.75 * exp2(2 * c["shards"]), exp2((5 - 4 * c["cracks"]).rounded()))
        case .echo: return (0, 0.008 * c["spin"])
        }
    }

    func draw(into target: MTLTexture, music: MusicFrame, controls: EffectControls, screen: MTLTexture?, commands: MTLCommandBuffer) {
        guard let screen else { return }
        // Away for a while (Remix was showing something else): start fresh.
        if music.time - last > 0.5 || last < 0 { phase = 0; running = false }
        last = music.time
        // The beat clock while it's sure, bass hits otherwise.
        ease(&kick, to: music.sure ? exp(-music.phase * 4) * (0.5 + 0.5 * music.bass) * music.presence : music.flash, up: 0.02, down: 0.12, music.dt)
        // The mosaic zooms all the way out in 64 beats at the slowest, 16 in the middle, 4 at the fastest.
        if look == .mosaic { phase = (phase + music.dt * music.bpm / 60 / (64 * exp2(-4 * controls["zoom"]))).truncatingRemainder(dividingBy: 1) }

        // A copy with smaller versions of itself, for the tiles, the glow and the dots.
        if picture?.width != screen.width || picture?.height != screen.height {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: screen.pixelFormat, width: screen.width, height: screen.height, mipmapped: true)
            d.usage = .shaderRead
            d.storageMode = .private
            picture = device.makeTexture(descriptor: d)
        }
        guard let picture, let blit = commands.makeBlitCommandEncoder() else { return }
        blit.copy(from: screen, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: screen.width, height: screen.height, depth: 1),
                  to: picture, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
        if picture.mipmapLevelCount > 1 { blit.generateMipmaps(for: picture) }
        blit.endEncoding()

        let calm: Float = controls.reduceMotion ? 0.35 : 1, hit = controls["hit"] * 1.6, own = settings(controls)
        var w = Params()
        w.aspect = Float(target.width) / Float(max(1, target.height))
        w.time = Float(music.time.truncatingRemainder(dividingBy: 1000))
        w.beat = Float(music.beat.truncatingRemainder(dividingBy: 1024))
        w.kick = kick * hit * calm
        w.energy = music.energy
        w.bass = music.bass
        w.phase = phase
        w.keep = exp(-music.dt * 10.4 * exp2(-4 * controls["trails"]))
        w.grow = exp(music.dt * (0.22 + 1.1 * kick * hit) * calm)
        w.width = Float(target.width)
        w.calm = calm
        w.presence = 0.15 + 0.85 * music.presence
        w.look = Float(look.rawValue)
        w.a1 = own.0
        w.a2 = own.1
        w.a = SIMD4(music.palette[0], 1)
        w.b = SIMD4(music.palette[2 % music.palette.count], 1)
        w.c = SIMD4(music.palette[3 % music.palette.count], 1)

        func pass(_ into: MTLTexture, _ pipeline: MTLRenderPipelineState, _ second: MTLTexture, clear: Bool = false) {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = into
            pass.colorAttachments[0].loadAction = clear ? .clear : .dontCare
            pass.colorAttachments[0].storeAction = .store
            guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
            if !clear {
                encoder.setRenderPipelineState(pipeline)
                encoder.setFragmentTexture(picture, index: 0)
                encoder.setFragmentTexture(second, index: 1)
                encoder.setFragmentBytes(&w, length: MemoryLayout<Params>.stride, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
            encoder.endEncoding()
        }
        guard look == .echo else { pass(target, main, picture); return }
        if trails.first?.width != target.width || trails.first?.height != target.height {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: EffectStage.format, width: target.width, height: target.height, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .private
            trails = (0..<2).compactMap { _ in device.makeTexture(descriptor: d) }
            running = false
        }
        guard trails.count == 2 else { return }
        if !running { pass(trails[newest], trail, trails[1 - newest], clear: true); running = true }
        pass(trails[1 - newest], trail, trails[newest])
        newest = 1 - newest
        pass(target, main, trails[newest])
    }
}
