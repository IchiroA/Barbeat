// Part of Barbeat, by Ichiro Ashihara (@IchiroA). MIT License.
import Foundation
import Metal
import simd

/// Liquid: the screen turns to water. Slow waves run through it, and every beat drops a ripple.
final class LiquidEffect: StageEffect {
    private static let drops = 8

    private struct Params {
        var aspect: Float = 1.6
        var time: Float = 0
        var waves: Float = 0.5
        var shine: Float = 0
        var tint = SIMD4<Float>(1, 1, 1, 1)
    }

    private let pipeline: MTLRenderPipelineState
    /// Where each ripple started (x, y), its age in seconds and its strength.
    private var ripples = [SIMD4<Float>](repeating: SIMD4(0.5, 0.5, 99, 0), count: LiquidEffect.drops)
    private var next = 0
    private var clock: Float = 0
    private var dice = Dice(7)
    private var lastFlash: Float = 0

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Params { float aspect, time, waves, shine; float4 tint; };
    struct Out { float4 position [[position]]; float2 uv; };
    vertex Out liquid_vertex(uint id [[vertex_id]]) {
        float2 p = float2((id << 1) & 2, id & 2);
        Out o; o.position = float4(p * 2 - 1, 0, 1); o.uv = float2(p.x, 1 - p.y); return o;
    }
    // The water's height at p: slow waves plus rings running out from each ripple.
    static float height(float2 p, constant Params &w, constant float4 *ripples) {
        float t = w.time, h = 0;
        h += sin(dot(p, float2(3.1, 1.7)) + t * 0.9) + 0.7 * sin(dot(p, float2(-2.3, 4.1)) + t * 1.2);
        h += 0.45 * sin(dot(p, float2(6.7, -5.2)) - t * 1.6) + 0.3 * sin(dot(p, float2(9.1, 8.3)) + t * 2.1);
        h *= 0.0085 * w.waves;
        for (int i = 0; i < \(LiquidEffect.drops); i++) {
            float4 r = ripples[i];
            if (r.w <= 0) continue;
            float d = distance(p, float2(r.x * w.aspect, r.y)), front = r.z * 0.62;
            float x = (d - front) * 26;
            h += r.w * 0.017 * cos(x) * exp(-x * x * 0.035) * exp(-r.z * 1.5) * smoothstep(0, 0.06, r.z);
        }
        return h;
    }
    fragment float4 liquid_fragment(Out in [[stage_in]], constant Params &w [[buffer(0)]], constant float4 *ripples [[buffer(1)]],
                                    texture2d<float> picture [[texture(0)]]) {
        constexpr sampler s(filter::linear, mip_filter::linear, address::mirrored_repeat);
        float2 p = float2(in.uv.x * w.aspect, in.uv.y);
        const float e = 0.004;
        float h = height(p, w, ripples);
        float2 slope = float2(height(p + float2(e, 0), w, ripples) - h, height(p + float2(0, e), w, ripples) - h) / e;
        float2 bend = slope * 0.11 * float2(1 / w.aspect, 1);
        // Water splits the colors a touch.
        float3 c = float3(picture.sample(s, in.uv + bend * 0.94).r, picture.sample(s, in.uv + bend).g, picture.sample(s, in.uv + bend * 1.06).b);
        float3 n = normalize(float3(-slope * 1.6, 1));
        float light = pow(saturate(dot(n, normalize(float3(-0.35, -0.55, 0.62)))), 26.0);
        c *= 1 + 0.45 * clamp(slope.x + slope.y, -0.8, 0.8);
        c += w.tint.rgb * light * (0.1 + 0.3 * w.shine);
        return float4(max(c, 0), 1);
    }
    """

    init?(device: MTLDevice) {
        do {
            let library = try device.makeLibrary(source: Self.source, options: nil)
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: "liquid_vertex")
            d.fragmentFunction = library.makeFunction(name: "liquid_fragment")
            d.colorAttachments[0].pixelFormat = EffectStage.format
            pipeline = try device.makeRenderPipelineState(descriptor: d)
        } catch {
            print("Barbeat: Liquid failed to start: \(error)")
            return nil
        }
    }

    func draw(into target: MTLTexture, music: MusicFrame, controls: EffectControls, screen: MTLTexture?,
              commands: MTLCommandBuffer) {
        guard let screen else { return }
        let calm: Float = controls.reduceMotion ? 0.35 : 1
        clock += music.dt * (0.3 + 1.9 * controls["speed"]) * (0.6 + 0.8 * music.energy) * calm
        for i in ripples.indices { ripples[i].z += music.dt }
        // A new flash is a new drop of water; big moments fall in the middle.
        if music.flash > lastFlash + 0.05 {
            let big = music.section == .drop && music.sectionBeats < 1
            ripples[next] = SIMD4(big ? 0.5 : dice.next(0.12...0.88), big ? 0.5 : dice.next(0.15...0.85), 0,
                                  (big ? 2.2 : 0.5 + music.flash) * controls["ripples"] * 1.6 * calm)
            next = (next + 1) % Self.drops
        }
        lastFlash = music.flash
        var params = Params(aspect: Float(target.width) / Float(max(1, target.height)), time: clock,
                            waves: controls["waves"] * 2 * calm * (0.5 + 0.8 * music.energy), shine: music.loudness,
                            tint: SIMD4(music.palette[0], 1))
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(screen, index: 0)
        encoder.setFragmentBytes(&params, length: MemoryLayout<Params>.stride, index: 0)
        encoder.setFragmentBytes(&ripples, length: MemoryLayout<SIMD4<Float>>.stride * Self.drops, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }
}
