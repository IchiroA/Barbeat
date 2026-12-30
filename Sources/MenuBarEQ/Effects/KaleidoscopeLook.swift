// Part of Barbeat, by Ichiro Ashihara (@IchiroA). MIT License.
import CoreGraphics
import Foundation
import Metal
import simd

/// The kaleidoscope's options for one frame of Remix.
struct KaleidoscopeOptions {
    var pattern: Float = 1, segments: Float = 8
    var vivid: Float = 1, tint: Float = 0, flower: Float = 1, glow: Float = 1
    var spin: Float = 0.5, beatZoom: Float = 0.5, scale: Float = 1, twist: Float = 0, twistBeat: Float = 0
    var tube = false
    var wanderSpeed: Float = 1        // (0: it stays in the middle)
    var stamp: CGImage?, stampVersion = 0
    var stampOpacity: Float = 0, stampSize: Float = 0.12, stampDistance: Float = 0.3, stampSpin: Float = 0
    var stampPulse: Float = 0.5, stampTint: Float = 0
}

/// The kaleidoscope as one of the stage's effects, for Remix. (Its own pad runs the full show, which you can turn by
/// hand: KaleidoscopeController.) It follows the same options and moves the same way.
final class KaleidoscopeLook: StageEffect {
    private let renderer: KaleidoscopeRenderer
    private var params = KaleidoscopeRenderer.Params()
    private var extras = KaleidoscopeRenderer.Extras()
    private var kick: Float = 0, clock: Float = 0, wander: Float = 0, twist: Float = 0, lastBeat = 0.0, side: Float = 1
    private var stamp = -1

    init?() {
        guard let renderer = KaleidoscopeRenderer(format: EffectStage.format) else { return nil }
        self.renderer = renderer
        params.yaw = 0.55
    }

    func draw(into target: MTLTexture, music: MusicFrame, controls: EffectControls, screen: MTLTexture?, commands: MTLCommandBuffer) {
        guard let screen else { return }
        let o = controls.kaleidoscope, dt = music.dt, calm: Float = controls.reduceMotion ? 0.3 : 1, punch: Float = controls.reduceMotion ? 0 : 1
        if stamp != o.stampVersion { stamp = o.stampVersion; renderer.setStamp(o.stamp) }
        renderer.take(screen, commands: commands)
        ease(&kick, to: music.sure ? exp(-music.phase * 4) * (0.5 + 0.5 * music.bass) * music.presence : music.flash, up: 0.02, down: 0.12, dt)
        clock += dt
        // One wedge a bar at the middle Spin, a bit faster when it's loud.
        params.rotation = (params.rotation + dt * 2 * .pi / o.segments * music.bpm / 240 * o.spin * 2 * (0.6 + 0.6 * music.loudness) * calm)
            .truncatingRemainder(dividingBy: 2 * .pi)
        params.zoom += (1 + punch * o.beatZoom * 0.24 * kick - params.zoom) * min(1, dt * 14)
        params.travel = (params.travel + dt * (0.04 + 0.9 * kick * calm) * (0.3 + o.spin)).truncatingRemainder(dividingBy: 1000)
        params.fold = 0.35 + 0.25 * sin(clock * 0.11) + 0.12 * kick
        if music.beat.rounded(.down) != lastBeat { lastBeat = music.beat.rounded(.down); side = -side }
        twist += (o.twist + o.twistBeat * calm * (0.9 * kick * side + 0.35 * music.loudness * sin(clock * 0.6)) - twist) * min(1, dt * 10)
        wander += dt * o.wanderSpeed
        params.center = o.wanderSpeed > 0
            ? SIMD2(0.5 + 0.22 * sin(wander * 0.071) * cos(wander * 0.023), 0.5 + 0.18 * sin(wander * 0.053 + 1.3)) : SIMD2(0.5, 0.5)
        params.yaw = (params.yaw + dt * 0.18 * o.spin * calm).truncatingRemainder(dividingBy: 2 * .pi)
        params.pitch = -0.3
        params.shape = o.tube ? 1 : 0
        params.distance = KaleidoscopeRenderer.tubeDistance(yaw: params.yaw, pitch: params.pitch, nearness: 1)
        params.aspect = Float(target.width) / Float(max(1, target.height))
        params.sourceAspect = renderer.pictureAspect
        params.segments = o.segments
        params.pattern = o.pattern
        params.time = clock
        params.beat = kick
        params.vivid = o.vivid
        params.tint = o.tint
        params.flower = o.flower
        params.glow = o.glow
        params.scale = o.scale
        params.twist = twist
        params.stampOpacity = renderer.stampAspect == nil ? 0 : o.stampOpacity
        params.stampAspect = renderer.stampAspect ?? 1
        params.stampSize = o.stampSize * (1 + punch * 0.45 * o.stampPulse * kick)
        params.stampDistance = o.stampDistance
        params.stampTurn = (params.stampTurn + dt * o.stampSpin * 2.2 * calm).truncatingRemainder(dividingBy: 2 * .pi)
        params.stampTint = o.stampTint
        for i in 0..<4 { extras.palette[i] = SIMD4(music.palette[min(i, music.palette.count - 1)], 1) }
        for i in 0..<KaleidoscopeRenderer.bandCount { extras.bands[i] = i < music.bands.count ? music.bands[i] : 0 }
        renderer.encode(into: target, params: params, extras: extras, commands: commands)
    }
}
