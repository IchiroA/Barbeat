// Part of Barbeat, by Ichiro Ashihara (@IchiroA). MIT License.
import Foundation
import Metal
import MetalPerformanceShaders
import QuartzCore
import simd

/// One full-screen effect. To add one: write a class like this, then give it a case in `EffectKind`.
///
/// An effect draws light, not finished pixels: values above 1 are fine and get a glow. The stage does the glow, the
/// crossfades and the fades. `draw` runs on the stage's own queue, never on the main thread.
protocol StageEffect: AnyObject {
    /// Adds its drawing to `commands`. `target` is an rgba16Float texture; `screen` is the newest picture of the
    /// Mac's screen, for effects that bend it.
    func draw(into target: MTLTexture, music: MusicFrame, controls: EffectControls, screen: MTLTexture?,
              commands: MTLCommandBuffer)
}

/// The effect's sliders (0...1) and choices, as they are this frame.
struct EffectControls {
    var values: [String: Float] = [:]
    var shot: ClubShot?
    var stage = StageDancers.big
    /// For the kaleidoscope on Remix.
    var kaleidoscope = KaleidoscopeOptions()
    var reduceMotion = false
    /// What's being held down on the pad right now.
    var held: Set<ClubHold> = []
    subscript(_ key: String) -> Float { values[key] ?? 0.5 }
}

/// Draws the effects: each into its own HDR texture, then glow, crossfade and fade onto the screen.
final class EffectStage {
    /// The most pixels an effect draws (about 2560 x 1440); a bigger screen gets it scaled up.
    static let maxPixels = 3_700_000.0
    static let format = MTLPixelFormat.rgba16Float

    let device: MTLDevice
    let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let small: MPSImageGaussianBlur
    private let wide: MPSImageGaussianBlur
    private let scaler: MPSImageBilinearScale
    private var layers: [Layer] = [Layer(), Layer()]
    /// Shared by the main thread (starting and stopping) and the drawing queue.
    private var effects: [EffectKind: StageEffect] = [:]
    private let lock = NSLock()

    private struct Layer {
        var picture: MTLTexture?
        var half: MTLTexture?
        var glow: MTLTexture?
        var tiny: MTLTexture?
        var haze: MTLTexture?
    }

    private struct Mix {
        var amount: SIMD2<Float>      // how much of each layer
        var glow: SIMD2<Float>
        var fade: Float
        var time: Float
    }

    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Mix { float2 amount; float2 glow; float fade; float time; };
    struct Out { float4 position [[position]]; float2 uv; };
    vertex Out stage_vertex(uint id [[vertex_id]]) {
        float2 p = float2((id << 1) & 2, id & 2);
        Out o; o.position = float4(p * 2 - 1, 0, 1); o.uv = float2(p.x, 1 - p.y); return o;
    }
    // Bright light rolls off to white instead of clipping.
    static float3 film(float3 x) { return saturate((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14)); }
    fragment float4 stage_fragment(Out in [[stage_in]], constant Mix &m [[buffer(0)]],
                                   texture2d<float> a [[texture(0)]], texture2d<float> ag [[texture(1)]], texture2d<float> ah [[texture(2)]],
                                   texture2d<float> b [[texture(3)]], texture2d<float> bg [[texture(4)]], texture2d<float> bh [[texture(5)]]) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float3 c = 0;
        if (m.amount.x > 0) c += m.amount.x * mix(a.sample(s, in.uv).rgb, film(a.sample(s, in.uv).rgb + m.glow.x * (0.5 * ag.sample(s, in.uv).rgb + 0.5 * ah.sample(s, in.uv).rgb)), step(0.001, m.glow.x));
        if (m.amount.y > 0) c += m.amount.y * mix(b.sample(s, in.uv).rgb, film(b.sample(s, in.uv).rgb + m.glow.y * (0.5 * bg.sample(s, in.uv).rgb + 0.5 * bh.sample(s, in.uv).rgb)), step(0.001, m.glow.y));
        // A pixel's worth of noise hides banding in the dark haze.
        float noise = fract(sin(dot(in.position.xy + m.time, float2(12.9898, 78.233))) * 43758.5453) - 0.5;
        c = saturate(c + noise / 255.0);
        return float4(c * m.fade, m.fade);
    }
    """

    init?(device: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        guard let device, let queue = device.makeCommandQueue() else { return nil }
        do {
            let library = try device.makeLibrary(source: Self.source, options: nil)
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: "stage_vertex")
            d.fragmentFunction = library.makeFunction(name: "stage_fragment")
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try device.makeRenderPipelineState(descriptor: d)
        } catch {
            print("Barbeat: the effects stage failed to start: \(error)")
            return nil
        }
        self.device = device
        self.queue = queue
        small = MPSImageGaussianBlur(device: device, sigma: 5)
        wide = MPSImageGaussianBlur(device: device, sigma: 7)
        small.edgeMode = .clamp
        wide.edgeMode = .clamp
        scaler = MPSImageBilinearScale(device: device)
    }

    /// Gets an effect ready (compiles its shaders). False if this Mac can't run it.
    func prepare(_ kind: EffectKind) -> Bool {
        if effect(kind) != nil { return true }
        guard let made = kind.make(device: device) else { return false }
        lock.lock(); effects[kind] = made; lock.unlock()
        return true
    }

    func isReady(_ kind: EffectKind) -> Bool { effect(kind) != nil }

    private func effect(_ kind: EffectKind) -> StageEffect? {
        lock.lock(); defer { lock.unlock() }
        return effects[kind]
    }

    /// Frees every effect but these.
    func keep(_ kinds: Set<EffectKind>) { lock.lock(); effects = effects.filter { kinds.contains($0.key) }; lock.unlock() }

    /// One effect to draw this frame, how much of it shows (0...1).
    struct Showing {
        var kind: EffectKind
        var amount: Float
        var controls: EffectControls
    }

    /// Draws up to two effects (the second while crossfading) and puts them on `target`, `fade` strong.
    func draw(_ showing: [Showing], music: MusicFrame, screen: MTLTexture?, fade: Float, target: MTLTexture,
              commands: MTLCommandBuffer) {
        var mix = Mix(amount: .zero, glow: .zero, fade: fade, time: Float(music.time.truncatingRemainder(dividingBy: 61)))
        let scale = min(1, (Self.maxPixels / Double(target.width * target.height)).squareRoot())
        let width = max(2, Int(Double(target.width) * scale)), height = max(2, Int(Double(target.height) * scale))
        for (i, item) in showing.prefix(2).enumerated() where item.amount > 0 {
            guard let effect = effect(item.kind) else { continue }
            size(&layers[i], width: width, height: height)
            guard let picture = layers[i].picture else { continue }
            effect.draw(into: picture, music: music, controls: item.controls, screen: screen, commands: commands)
            if item.kind.glow > 0, let half = layers[i].half, let glow = layers[i].glow, let tiny = layers[i].tiny,
               let haze = layers[i].haze {
                scaler.encode(commandBuffer: commands, sourceTexture: picture, destinationTexture: half)
                small.encode(commandBuffer: commands, sourceTexture: half, destinationTexture: glow)
                scaler.encode(commandBuffer: commands, sourceTexture: glow, destinationTexture: tiny)
                wide.encode(commandBuffer: commands, sourceTexture: tiny, destinationTexture: haze)
            }
            mix.amount[i] = item.amount
            mix.glow[i] = item.kind.glow
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        if mix.amount.x + mix.amount.y > 0 {
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&mix, length: MemoryLayout<Mix>.stride, index: 0)
            for i in 0..<2 {
                encoder.setFragmentTexture(layers[i].picture ?? layers[0].picture, index: i * 3)
                encoder.setFragmentTexture(layers[i].glow ?? layers[0].glow, index: i * 3 + 1)
                encoder.setFragmentTexture(layers[i].haze ?? layers[0].haze, index: i * 3 + 2)
            }
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        encoder.endEncoding()
    }

    private func size(_ layer: inout Layer, width: Int, height: Int) {
        guard layer.picture?.width != width || layer.picture?.height != height else { return }
        func texture(_ divide: Int) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.format, width: max(1, width / divide),
                                                             height: max(1, height / divide), mipmapped: false)
            d.usage = [.renderTarget, .shaderRead, .shaderWrite]
            d.storageMode = .private
            return device.makeTexture(descriptor: d)
        }
        layer = Layer(picture: texture(1), half: texture(4), glow: texture(4), tiny: texture(16), haze: texture(16))
    }
}
