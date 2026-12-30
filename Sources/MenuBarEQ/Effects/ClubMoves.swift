// Part of Barbeat, by Ichiro Ashihara (@IchiroA). MIT License.
import Foundation
import simd

/// Where a dancer's body wants to be, in their own space (x right, y up, z forward) for someone 1 unit tall.
/// Moves only say where the hands, feet, hips and head go; `Skeleton` then works out the elbows and knees. That way
/// two moves can be blended freely, any move fits any body, and arms and legs never stretch.
struct PoseGoal {
    var hips = SIMD3<Float>(0, 0.53, 0)
    /// The base of the neck, and the middle of the head, as offsets: neck from the hips, head from the neck.
    var neck = SIMD3<Float>(0, 0.32, 0.01)
    var head = SIMD3<Float>(0, 0.113, 0.015)
    var handL = SIMD3<Float>(-0.17, 0.50, 0.06)
    var handR = SIMD3<Float>(0.17, 0.50, 0.06)
    var footL = SIMD3<Float>(-0.085, 0.042, 0)
    var footR = SIMD3<Float>(0.085, 0.042, 0)
    /// How far the shoulders and hips turn (radians), and the whole body.
    var shoulders: Float = 0
    var pelvis: Float = 0
    var turn: Float = 0
    /// Off the floor.
    var jump: Float = 0
    // What recorded dances also know; the written moves leave these alone.
    /// Which way the elbows and knees point.
    var elbowL = SIMD3<Float>(-0.38, -0.85, -0.45)
    var elbowR = SIMD3<Float>(0.38, -0.85, -0.45)
    var kneeL = SIMD3<Float>(-0.18, 0, 1)
    var kneeR = SIMD3<Float>(0.18, 0, 1)
    /// Which way the feet and the face point.
    var toeL = SIMD3<Float>(0, 0, 1)
    var toeR = SIMD3<Float>(0, 0, 1)
    var gaze = SIMD3<Float>(0, 0, 1)
    /// How far the waist is from the line between hips and neck: the curve of the back.
    var waist = SIMD3<Float>(0, 0, -0.008)
    /// How far the right shoulder and the right hip are up (radians).
    var shoulderTilt: Float = 0
    var hipTilt: Float = 0

    private static func each(_ a: PoseGoal, _ b: PoseGoal, _ f: (SIMD3<Float>, SIMD3<Float>) -> SIMD3<Float>) -> PoseGoal {
        let turns = f(SIMD3(a.shoulders, a.pelvis, a.turn), SIMD3(b.shoulders, b.pelvis, b.turn))
        let rest = f(SIMD3(a.jump, a.shoulderTilt, a.hipTilt), SIMD3(b.jump, b.shoulderTilt, b.hipTilt))
        return PoseGoal(hips: f(a.hips, b.hips), neck: f(a.neck, b.neck), head: f(a.head, b.head), handL: f(a.handL, b.handL),
                        handR: f(a.handR, b.handR), footL: f(a.footL, b.footL), footR: f(a.footR, b.footR), shoulders: turns.x,
                        pelvis: turns.y, turn: turns.z, jump: rest.x, elbowL: f(a.elbowL, b.elbowL), elbowR: f(a.elbowR, b.elbowR),
                        kneeL: f(a.kneeL, b.kneeL), kneeR: f(a.kneeR, b.kneeR), toeL: f(a.toeL, b.toeL), toeR: f(a.toeR, b.toeR),
                        gaze: f(a.gaze, b.gaze), waist: f(a.waist, b.waist), shoulderTilt: rest.y, hipTilt: rest.z)
    }
    static func mix(_ a: PoseGoal, _ b: PoseGoal, _ t: Float) -> PoseGoal { each(a, b) { $0 + ($1 - $0) * t } }
    static func + (a: PoseGoal, b: PoseGoal) -> PoseGoal { each(a, b, +) }
    static func - (a: PoseGoal, b: PoseGoal) -> PoseGoal { each(a, b, -) }
    static func * (a: PoseGoal, t: Float) -> PoseGoal { each(a, a) { x, _ in x * t } }
    /// No offset at all (for differences between poses).
    static let zero = PoseGoal() - PoseGoal()

    /// The same pose in a mirror.
    var mirrored: PoseGoal {
        func m(_ v: SIMD3<Float>) -> SIMD3<Float> { SIMD3(-v.x, v.y, v.z) }
        return PoseGoal(hips: m(hips), neck: m(neck), head: m(head), handL: m(handR), handR: m(handL), footL: m(footR), footR: m(footL),
                        shoulders: -shoulders, pelvis: -pelvis, turn: -turn, jump: jump, elbowL: m(elbowR), elbowR: m(elbowL),
                        kneeL: m(kneeR), kneeR: m(kneeL), toeL: m(toeR), toeR: m(toeL), gaze: m(gaze), waist: m(waist),
                        shoulderTilt: -shoulderTilt, hipTilt: -hipTilt)
    }
}

/// A recorded dance (motion capture), as goals sampled evenly over a whole number of beats, looping.
/// Any recording fits any song, because it's played by the beat rather than by the second.
struct DanceClip {
    /// The kinds of dancing in the recordings, from standing around to letting go.
    enum Kind: Int, CaseIterable {
        case chill, talking, low, medium, handsUp, high, freestyle

        /// How well it suits quiet, middling and big music.
        var fits: SIMD3<Float> {
            switch self {
            case .chill: return SIMD3(1, 0.1, 0)
            case .talking: return SIMD3(1, 0.12, 0)
            case .low: return SIMD3(0.9, 0.8, 0)
            case .medium: return SIMD3(0.1, 1.4, 0.45)
            case .handsUp: return SIMD3(0, 0.25, 1.6)
            case .high: return SIMD3(0, 0.5, 1.3)
            case .freestyle: return SIMD3(0, 0.12, 0.35)
            }
        }
    }

    let kind: Kind
    let beats: Float
    let frames: [PoseGoal]
    /// How far they have turned by the end of the loop (some spin round and round).
    let winding: Float

    func goal(at beat: Float) -> PoseGoal {
        let x = (beat / beats - (beat / beats).rounded(.down)) * Float(frames.count)
        let i = Int(x) % frames.count
        var next = frames[(i + 1) % frames.count]
        if i + 1 == frames.count { next.turn += winding }
        return .mix(frames[i], next, x - x.rounded(.down))
    }

    /// The recordings that come with the app: `Dances.bin`, made by scripts/dances. They're licensed, not open source, so
    /// a copy built from the public code has none, and everyone dances the written moves instead.
    static var all: [DanceClip] = Bundle.main.url(forResource: "Dances", withExtension: "bin").map(load) ?? []

    /// 15 positions and directions, then 5 angles.
    private static let channels = 50

    static func load(_ url: URL) -> [DanceClip] {
        guard let packed = NSData(contentsOf: url), let raw = try? packed.decompressed(using: .zlib) else { return [] }
        let data = raw as Data
        var at = 0
        func take<T: FixedWidthInteger>(_: T.Type) -> T? {
            guard at + MemoryLayout<T>.size <= data.count else { return nil }
            defer { at += MemoryLayout<T>.size }
            return data.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: at, as: T.self)) }
        }
        func number() -> Float? { take(UInt32.self).map(Float.init(bitPattern:)) }
        guard take(UInt32.self) == 0x31444242, let count = take(UInt32.self), count < 1000 else { return [] }   // "BBD1"
        var clips: [DanceClip] = []
        for _ in 0..<count {
            guard let kind = take(UInt32.self).flatMap({ Kind(rawValue: Int($0)) }), let n = take(UInt32.self).map(Int.init),
                  let wide = take(UInt32.self), wide == Self.channels, let winding = number(), let beats = number(),
                  n > 0, beats > 0, at + Self.channels * (8 + 2 * n) <= data.count else { return [] }
            let low = (0..<Self.channels).map { _ in number() ?? 0 }, span = (0..<Self.channels).map { _ in number() ?? 0 }
            var v = [Float](repeating: 0, count: Self.channels * n)
            for c in 0..<Self.channels { for f in 0..<n { v[f * Self.channels + c] = low[c] + span[c] * Float(take(UInt16.self) ?? 0) / 65535 } }
            clips.append(DanceClip(kind: kind, beats: beats, frames: (0..<n).map { f in
                func p(_ i: Int) -> SIMD3<Float> { SIMD3(v[f * Self.channels + i * 3], v[f * Self.channels + i * 3 + 1], v[f * Self.channels + i * 3 + 2]) }
                func s(_ i: Int) -> Float { v[f * Self.channels + 45 + i] }
                return PoseGoal(hips: p(0), neck: p(1), head: p(2), handL: p(3), handR: p(4), footL: p(5), footR: p(6),
                                shoulders: s(0), pelvis: s(1), turn: s(2), jump: 0, elbowL: p(7), elbowR: p(8), kneeL: p(9), kneeR: p(10),
                                toeL: p(11), toeR: p(12), gaze: p(13), waist: p(14), shoulderTilt: s(3), hipTilt: s(4))
            }, winding: winding))
        }
        return clips
    }
}

/// Moves written by hand: for the DJ, for hands going up, and for everyone when there are no recordings.
enum DanceMove: Int, CaseIterable {
    case idle, sway, nod, bounce, twoStep, groove, handsUp, fistPump, shuffle, armWave, jump, clap, point

    /// How well it suits quiet, middling and big music.
    var fits: SIMD3<Float> {
        switch self {
        case .idle: return SIMD3(0.5, 0, 0)
        case .sway: return SIMD3(1.4, 0.35, 0)
        case .nod: return SIMD3(1, 0.7, 0.05)
        case .bounce: return SIMD3(0.3, 1.2, 0.5)
        case .twoStep: return SIMD3(0.35, 1.3, 0.35)
        case .groove: return SIMD3(0.5, 1.2, 0.4)
        case .handsUp: return SIMD3(0.12, 0.3, 1.5)
        case .fistPump: return SIMD3(0, 0.45, 1.5)
        case .shuffle: return SIMD3(0, 0.7, 1)
        case .armWave: return SIMD3(0.6, 0.6, 0.5)
        case .jump: return SIMD3(0, 0.05, 1.6)
        case .clap: return SIMD3(0.1, 0.5, 0.6)
        case .point: return SIMD3(0.05, 0.6, 0.7)
        }
    }

    /// The pose at `b` beats (0 = on a beat), `a` big (0...1.3), for a person with quirks `q` (0...1 each).
    func goal(beat b: Float, size a: Float, quirk q: SIMD4<Float>) -> PoseGoal {
        let whole = Float.pi * 2
        // Down on the beat, up between; and side to side, one side per beat.
        let down = pow(0.5 + 0.5 * cos(b * whole), 1.4)
        let side = sin(b * .pi + 0.5 * sin(b * whole))
        let slow = sin(b * .pi / 2)
        var p = PoseGoal()
        // Everyone's own stance and slouch.
        let stance = 0.012 + 0.03 * q.x
        p.footL.x -= stance; p.footR.x += stance
        p.footL.z = 0.03 * (q.y - 0.5); p.footR.z = -p.footL.z
        p.neck.z += 0.02 * (q.z - 0.3)

        func dip(_ amount: Float) {
            p.hips.y -= 0.012 + amount * (0.25 + 0.75 * down) * a
            p.neck.z += amount * 0.55 * down * a
            p.head.z += amount * 0.4 * down * a
            p.head.y -= amount * 0.18 * down * a
        }
        func hips(_ amount: Float) {
            p.hips.x += side * amount * a
            p.neck.x -= side * amount * 0.45 * a
            p.pelvis = side * amount * 5 * a
            p.shoulders = -side * amount * 5 * a
        }
        /// Arms bent in front, elbows in, working against each other.
        func arms(_ height: Float, swing: Float) {
            p.handL = SIMD3(-0.13 - 0.04 * q.w, height + swing * side * a, 0.2 - 0.05 * side * a)
            p.handR = SIMD3(0.13 + 0.04 * q.w, height - swing * side * a, 0.2 + 0.05 * side * a)
        }
        /// Lifts the feet in turn, a little.
        func step(_ height: Float, _ reach: Float) {
            let l = max(0, side), r = max(0, -side)
            p.footL.y += height * l * a; p.footR.y += height * r * a
            p.footL.z += reach * l * a; p.footR.z += reach * r * a
        }

        switch self {
        case .idle:
            let breath = sin(b * 0.7 + q.x * 6)
            p.hips.x += 0.018 * sin(b * 0.31 + q.y * 6)
            p.neck.y += 0.003 * breath
            p.handL.z += 0.01 * breath
            p.head.x += 0.012 * sin(b * 0.23 + q.z * 6)
        case .sway:
            p.hips.x += 0.035 * slow * (0.5 + a)
            p.neck.x += 0.03 * slow * (0.5 + a)
            p.head.x += 0.015 * sin(b * .pi / 2 - 0.5)
            p.hips.y -= 0.008
            p.handL = SIMD3(-0.15, 0.53 + 0.02 * slow, 0.12)
            p.handR = SIMD3(0.15, 0.53 - 0.02 * slow, 0.12)
        case .nod:
            dip(0.018)
            p.head.z += 0.022 * down
            p.head.y -= 0.012 * down
            // A drink in one hand, sometimes.
            if q.w > 0.55 { p.handR = SIMD3(0.1, 0.70 + 0.008 * down, 0.19) }
            p.handL = SIMD3(-0.16, 0.52, 0.08)
        case .bounce:
            dip(0.05); hips(0.02); arms(0.62, swing: 0.035)
        case .twoStep:
            // Step out, tap in.
            dip(0.035); hips(0.045)
            let l = max(0, -side), r = max(0, side)
            p.footL.x -= 0.07 * l * a; p.footR.x += 0.07 * r * a
            p.hips.x += 0.03 * side * a
            let tap = abs(sin(b * whole)) * 0.03 * a
            if side > 0 { p.footL.y += tap } else { p.footR.y += tap }
            arms(0.60, swing: 0.045)
        case .groove:
            // Shoulders lead, hips answer, half as fast.
            let s = sin(b * .pi / 2 + 0.6 * sin(b * .pi))
            dip(0.03)
            p.shoulders = 0.45 * s * a; p.pelvis = -0.28 * s * a
            p.hips.x += 0.03 * s * a; p.neck.x -= 0.018 * s * a; p.neck.z += 0.025 * abs(s) * a
            p.handL = SIMD3(-0.15, 0.60 + 0.06 * s * a, 0.17 + 0.05 * s * a)
            p.handR = SIMD3(0.15, 0.60 - 0.06 * s * a, 0.17 - 0.05 * s * a)
        case .handsUp:
            dip(0.045); hips(0.018)
            let w = 0.05 * sin(b * .pi + q.x * 2) * a
            p.handL = SIMD3(-0.17 + w - 0.05 * q.y, 1.13 + 0.05 * q.z - 0.05 * down * a, 0.07 + 0.05 * down)
            p.handR = SIMD3(0.17 + w + 0.05 * q.w, 1.15 - 0.04 * q.x - 0.05 * down * a, 0.07 + 0.05 * down)
        case .fistPump:
            dip(0.045); hips(0.02)
            // Punches up on the beat; the other hand stays low.
            let punch = pow(0.5 + 0.5 * cos(b * whole), 2.2) * a
            p.handR = SIMD3(0.14 - 0.03 * punch, 0.88 + 0.25 * punch, 0.13)
            p.handL = SIMD3(-0.15, 0.62 - 0.03 * down, 0.15)
            p.shoulders += 0.2 * punch
            p.neck.x -= 0.015 * punch
        case .shuffle:
            // The running man: one foot up and forward while the other slides back, every beat.
            dip(0.03)
            let l = max(0, side), r = max(0, -side)
            p.footL.y += 0.13 * l * a; p.footR.y += 0.13 * r * a
            p.footL.z += (0.12 * l - 0.10 * r) * a; p.footR.z += (0.12 * r - 0.10 * l) * a
            p.handL = SIMD3(-0.14, 0.64 - 0.09 * side * a, 0.14 - 0.10 * side * a)
            p.handR = SIMD3(0.14, 0.64 + 0.09 * side * a, 0.14 + 0.10 * side * a)
            p.shoulders = -0.25 * side * a
            p.neck.z += 0.02
        case .armWave:
            // A wave rolls from one hand through the shoulders to the other.
            dip(0.02); hips(0.025)
            let w = b * .pi / 2 + q.x
            p.handL = SIMD3(-0.31, 0.80 + 0.10 * sin(w) * a, 0.08)
            p.handR = SIMD3(0.31, 0.80 + 0.10 * sin(w - 2.4) * a, 0.08)
            p.shoulders = 0.15 * cos(w) * a
            p.neck.x += 0.02 * sin(w - 1.2) * a
        case .jump:
            // Lands on the beat.
            let air = abs(sin(b * .pi))
            p.jump = 0.105 * air * a
            p.hips.y -= 0.075 * down * a
            p.neck.z += 0.03 * down * a
            p.footL.y += 0.02 * air; p.footR.y += 0.02 * air
            let up = 0.10 * air * a
            p.handL = SIMD3(-0.15 - 0.03 * q.y, 1.02 + up, 0.12)
            p.handR = SIMD3(0.15 + 0.03 * q.w, 1.04 + up, 0.12)
        case .clap:
            dip(0.035); hips(0.03)
            // Together on every second beat, over the head for some.
            let c = pow(0.5 + 0.5 * cos((b - 1) * .pi), 3)
            let y: Float = q.x > 0.5 ? 1.05 : 0.74
            p.handL = SIMD3(-0.02 - 0.15 * (1 - c), y, 0.2)
            p.handR = SIMD3(0.02 + 0.15 * (1 - c), y, 0.2)
            step(0.015, 0)
        case .point:
            dip(0.035); hips(0.03)
            // One arm sweeps across and up, changing sides every four beats.
            let s = 0.5 + 0.5 * sin(b * .pi / 2)
            let right = Int((b / 4).rounded(.down)) % 2 == 0
            let far = SIMD3<Float>(0.12 + 0.18 * s, 0.86 + 0.2 * s, 0.24)
            let near = SIMD3<Float>(0.15, 0.6, 0.15)
            let k = min(1, (b - (b / 4).rounded(.down) * 4) * 2)
            let blend = right ? k : 1 - k
            p.handR = simd_mix(near, far, SIMD3(repeating: blend))
            p.handL = simd_mix(near, far, SIMD3(repeating: 1 - blend)) * SIMD3(-1, 1, 1)
        }
        return p
    }
}

/// A dancer's joints in the room, in meters.
struct Skeleton {
    var hips = SIMD3<Float>(), waist = SIMD3<Float>(), neck = SIMD3<Float>(), head = SIMD3<Float>()
    var shoulderL = SIMD3<Float>(), elbowL = SIMD3<Float>(), handL = SIMD3<Float>()
    var shoulderR = SIMD3<Float>(), elbowR = SIMD3<Float>(), handR = SIMD3<Float>()
    var hipL = SIMD3<Float>(), kneeL = SIMD3<Float>(), footL = SIMD3<Float>()
    var hipR = SIMD3<Float>(), kneeR = SIMD3<Float>(), footR = SIMD3<Float>()
    /// Which way the hips, the chest and the face point, and the chest's right.
    var front = SIMD3<Float>(0, 0, 1), face = SIMD3<Float>(0, 0, 1), toeL = SIMD3<Float>(0, 0, 1), toeR = SIMD3<Float>(0, 0, 1)
    var chestRight = SIMD3<Float>(1, 0, 0), hipRight = SIMD3<Float>(1, 0, 0)

    static let upperArm: Float = 0.148, foreArm: Float = 0.145, thigh: Float = 0.242, shin: Float = 0.252

    /// Which way the elbows and knees stick out, in the room.
    var elbowOutL = SIMD3<Float>(0, 0, -1), elbowOutR = SIMD3<Float>(0, 0, -1), kneeOutL = SIMD3<Float>(0, 0, 1), kneeOutR = SIMD3<Float>(0, 0, 1)
    /// Which way each elbow and knee bends, in the body's own space.
    /// Which way their own up is (not the room's in a backflip).
    var up = SIMD3<Float>(0, 1, 0)
    private(set) var bends: (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>, SIMD3<Float>) = (.zero, .zero, .zero, .zero)

    /// Bends a two-part limb from `root` so its end reaches for `goal`, the joint pointing toward `pole`.
    /// `bend` is which way it bent a frame ago: a joint swings round to the other side, it never snaps there.
    static func reach(_ root: SIMD3<Float>, _ goal: SIMD3<Float>, _ a: Float, _ b: Float, pole: SIMD3<Float>, bend: inout SIMD3<Float>)
        -> (joint: SIMD3<Float>, end: SIMD3<Float>) {
        let to = goal - root
        let length = max(1e-4, simd_length(to))
        let d = min(max(length, abs(a - b) + 0.01), (a + b) * 0.998)
        let axis = to / length
        var out = pole - axis * simd_dot(pole, axis)
        out = simd_length_squared(out) > 1e-6 ? simd_normalize(out) : SIMD3(0, 0, 1)
        let before = bend - axis * simd_dot(bend, axis)
        if simd_length_squared(before) > 1e-3 {
            let from = simd_normalize(before)
            let angle = atan2(simd_dot(simd_cross(from, out), axis), simd_dot(from, out)), most: Float = 0.2
            if abs(angle) > most { out = from * cos(most) + simd_cross(axis, from) * (angle > 0 ? sin(most) : -sin(most)) }
        }
        bend = out
        let x = (a * a - b * b + d * d) / (2 * d)
        let h = max(0, a * a - x * x).squareRoot()
        return (root + axis * x + out * h, root + axis * d)
    }

    /// The pose for someone `height` meters tall standing at `place`, facing `heading` (0 = the DJ).
    /// `flip`: how far round they are in a backflip (radians), about the hips.
    init(_ g: PoseGoal, place: SIMD3<Float>, heading: Float, height: Float, broad: Float, flip: Float = 0, after last: Skeleton? = nil) {
        if let last { bends = last.bends }
        func spin(_ v: SIMD3<Float>, _ angle: Float) -> SIMD3<Float> {
            let c = cos(angle), s = sin(angle)
            return SIMD3(v.x * c + v.z * s, v.y, v.z * c - v.x * s)
        }
        let lift = SIMD3<Float>(0, g.jump, 0)
        // Bodies first in their own space, then turned and scaled into the room.
        let hips = g.hips + lift
        let neck = hips + g.neck
        let hipR = spin(SIMD3(cos(g.hipTilt), sin(g.hipTilt), 0), g.pelvis)
        let chestR = spin(SIMD3(cos(g.shoulderTilt), sin(g.shoulderTilt), 0), g.shoulders)
        let sL = neck - chestR * (0.108 * broad) - SIMD3(0, 0.05, 0), sR = neck + chestR * (0.108 * broad) - SIMD3(0, 0.05, 0)
        let hL = hips - hipR * 0.06, hR = hips + hipR * 0.06
        let armL = Self.reach(sL, g.handL + lift, Self.upperArm, Self.foreArm, pole: g.elbowL, bend: &bends.0)
        let armR = Self.reach(sR, g.handR + lift, Self.upperArm, Self.foreArm, pole: g.elbowR, bend: &bends.1)
        let legL = Self.reach(hL, g.footL + lift, Self.thigh, Self.shin, pole: g.kneeL, bend: &bends.2)
        let legR = Self.reach(hR, g.footR + lift, Self.thigh, Self.shin, pole: g.kneeR, bend: &bends.3)
        let angle = heading + g.turn
        /// Head over heels, backward.
        func over(_ v: SIMD3<Float>) -> SIMD3<Float> {
            guard flip != 0 else { return v }
            let c = cos(flip), s = sin(flip)
            return SIMD3(v.x, v.y * c + v.z * s, v.z * c - v.y * s)
        }
        let middle = hips + SIMD3(0, 0.04, 0)
        func room(_ v: SIMD3<Float>) -> SIMD3<Float> { place + spin(middle + over(v - middle), angle) * height }
        self.hips = room(hips); self.neck = room(neck); head = room(neck + g.head)
        waist = room(simd_mix(hips, neck, SIMD3(repeating: 0.42)) + g.waist)
        shoulderL = room(sL); elbowL = room(armL.joint); handL = room(armL.end)
        shoulderR = room(sR); elbowR = room(armR.joint); handR = room(armR.end)
        self.hipL = room(hL); kneeL = room(legL.joint); footL = room(legL.end)
        self.hipR = room(hR); kneeR = room(legR.joint); footR = room(legR.end)
        front = spin(over(SIMD3(0, 0, 1)), angle)
        up = spin(over(up), angle)
        func way(_ v: SIMD3<Float>) -> SIMD3<Float> { simd_length_squared(v) > 1e-4 ? simd_normalize(spin(over(v), angle)) : front }
        elbowOutL = way(bends.0); elbowOutR = way(bends.1); kneeOutL = way(bends.2); kneeOutR = way(bends.3)
        face = way(g.gaze); toeL = way(g.toeL); toeR = way(g.toeR)
        chestRight = spin(over(chestR), angle)
        hipRight = spin(over(hipR), angle)
    }
}
