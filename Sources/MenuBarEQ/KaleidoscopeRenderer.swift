// Part of Barbeat, by Ichiro Ashihara (@IchiroA). MIT License.
import CoreGraphics
import CoreVideo
import Foundation
import Metal

// The kaleidoscope's drawing by itself: the show (Kaleidoscope.swift) and Remix (KaleidoscopeLook.swift) both use it.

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

/// The kaleidoscope shader and its pipeline (compiled when first used).
final class KaleidoscopeRenderer {
    static let shared = KaleidoscopeRenderer(format: .bgra8Unorm)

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

    /// `format`: the kind of texture it draws into.
    init?(format: MTLPixelFormat) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        do {
            let library = try device.makeLibrary(source: Self.source, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "kaleido_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: "kaleido_fragment")
            descriptor.colorAttachments[0].pixelFormat = format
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
}
