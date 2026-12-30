// Part of Barbeat, by Ichiro Ashihara (@IchiroA). MIT License.
import Foundation
import simd

/// What the whole room does at the push of a button (see `ClubHold`), in body space like any other move.
enum PartyTrick {
    case elaine, possessed

    private static func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = min(1, max(0, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }
    /// A fixed random number for each `n`.
    private static func chance(_ n: Float) -> Float { let x = sin(n * 12.9898) * 43758.547; return x - x.rounded(.down) }

    func goal(beat b: Float, time t: Float, quirk q: SIMD4<Float>, calm: Float) -> PoseGoal {
        switch self {
        case .elaine: return Self.elaine(b, q, calm)
        case .possessed: return Self.possessed(b, t, q, calm)
        }
    }

    /// Little kicks, thumbs, and a lot of heaving. Nobody is on the beat, and nobody agrees where it is.
    private static func elaine(_ b: Float, _ q: SIMD4<Float>, _ calm: Float) -> PoseGoal {
        let t = b * (0.90 + 0.22 * q.x) + q.y * 8
        let n = t.rounded(.down), f = t - n, c = t - (t / 8).rounded(.down) * 8
        // It all comes in jerks: there at once, held too long, then dropped.
        let jerk = (1 - exp(-f * 11)) * (1 - smooth(0.62, 0.95, f)) * (0.4 + 0.6 * calm)
        let left = Int(n) % 2 == 0, s: Float = left ? -1 : 1

        // Little kicks, leaning back, thumbs jabbing over the shoulders.
        var kicks = PoseGoal()
        let foot = SIMD3<Float>(s * (0.10 + 0.05 * jerk), 0.042 + 0.20 * jerk, 0.02 + 0.33 * jerk), toe = SIMD3<Float>(s * 0.3, 0.8 * jerk, 1)
        if left { kicks.footL = foot; kicks.toeL = toe } else { kicks.footR = foot; kicks.toeR = toe }
        kicks.hips = SIMD3(-s * 0.035, 0.515 - 0.012 * jerk, 0.015 * jerk)
        kicks.neck = SIMD3(s * 0.03 * jerk, 0.312, -0.045 - 0.06 * jerk)
        kicks.head = SIMD3(-s * 0.02 * jerk, 0.108, 0.030 - 0.035 * jerk)
        kicks.gaze = SIMD3(0.35 * s * jerk, 0.10 + 0.35 * jerk, 1)
        kicks.handL = SIMD3(-0.20 - 0.03 * jerk, 0.76 + 0.13 * jerk, 0.13 - 0.15 * jerk)
        kicks.handR = SIMD3(0.20 + 0.03 * jerk, 0.76 + 0.13 * jerk, 0.13 - 0.15 * jerk)
        kicks.elbowL = SIMD3(-1, -0.2, 0.25); kicks.elbowR = SIMD3(1, -0.2, 0.25)
        kicks.shoulders = 0.25 * s * jerk

        // The heave: hips one way, chest the other, arms thrown down and back, one knee up for no reason.
        var heave = PoseGoal()
        heave.hips = SIMD3(0.03 * s, 0.505 - 0.02 * jerk, -0.02 + 0.085 * jerk)
        heave.neck = SIMD3(-0.02 * s, 0.306, 0.075 - 0.150 * jerk)
        heave.waist = SIMD3(0, 0, -0.02 + 0.05 * jerk)
        heave.head = SIMD3(0.025 * s, 0.103, 0.050 - 0.040 * jerk)
        heave.gaze = SIMD3(0.5 * s, 0.45 * jerk - 0.15, 1)
        heave.handL = SIMD3(-0.17 - 0.07 * jerk, 0.62 - 0.12 * jerk, 0.16 - 0.32 * jerk)
        heave.handR = SIMD3(0.17 + 0.07 * jerk, 0.62 - 0.12 * jerk, 0.16 - 0.32 * jerk)
        heave.shoulderTilt = 0.16 * s * jerk
        let knee = SIMD3<Float>(s * 0.12, 0.042 + 0.15 * jerk, 0.02 - 0.09 * jerk)
        if left { heave.footL = knee } else { heave.footR = knee }

        var p = PoseGoal.mix(kicks, heave, smooth(3.7, 4.1, c) * (1 - smooth(7.7, 8, c)))
        p.turn = 0.75 * sin(t * .pi / 4) * calm
        return p
    }

    /// Hung from strings that somebody else is pulling. Every bar the same convulsion takes them all at once; in between
    /// they sway together and twitch alone. A few have left the floor. (`ClubCrowd.stare` turns the heads.)
    private static func possessed(_ b: Float, _ t: Float, _ q: SIMD4<Float>, _ calm: Float) -> PoseGoal {
        let bar = b / 4 - (b / 4).rounded(.down)
        let fit = smooth(0, 0.035, bar) * exp(-bar * 5) * (0.4 + 0.6 * calm), sway = sin(b * .pi / 4)
        // Twitches: a new spot several times a second, mostly none.
        let beat = t * (5 + 3 * q.x) + q.y * 50, n = beat.rounded(.down)
        func twitch(_ k: Float) -> Float {
            func at(_ n: Float) -> Float { let r = Self.chance(n + k * 17.3 + q.z * 91); return r > 0.72 ? (r - 0.86) * 7 : 0 }
            return simd_mix(at(n - 1), at(n), smooth(0, 0.3, beat - n)) * calm
        }
        let broken: Float = q.x > 0.5 ? 1 : -1
        var p = PoseGoal()
        p.hips = SIMD3(0.04 * sway + 0.012 * twitch(1), 0.500, 0.07 * fit)
        p.neck = SIMD3(0.045 * sway - 0.03 * broken, 0.302, 0.060 - 0.20 * fit)
        p.waist = SIMD3(0.012 * twitch(2), 0, -0.03 + 0.09 * fit)
        p.head = SIMD3(0.062 * broken + 0.018 * twitch(3), 0.088, 0.025 - 0.02 * fit)
        p.shoulderTilt = -0.16 * broken + 0.10 * twitch(4)
        // Upper arms held out, forearms dangling.
        p.handL = SIMD3(-0.27 - 0.10 * fit, 0.62 + 0.22 * fit + 0.05 * twitch(5), 0.10 - 0.06 * fit)
        p.handR = SIMD3(0.27 + 0.10 * fit, 0.66 + 0.18 * fit + 0.05 * twitch(6), 0.08 - 0.06 * fit)
        p.elbowL = SIMD3(-0.8, 0.9, -0.3); p.elbowR = SIMD3(0.8, 0.9, -0.3)
        // Toes in, knees together.
        p.footL = SIMD3(-0.10, 0.042, 0); p.footR = SIMD3(0.10, 0.042, 0.03)
        p.toeL = SIMD3(0.6, 0, 1); p.toeR = SIMD3(-0.6, 0, 1)
        p.kneeL = SIMD3(0.35, 0, 1); p.kneeR = SIMD3(-0.35, 0, 1)
        if q.w > 0.86 {
            p.jump = 0.17 + 0.03 * sin(t * 1.4 + q.y * 9)
            p.hips.y = 0.53
            p.toeL = SIMD3(0.1, -1, 0.4); p.toeR = SIMD3(-0.1, -1, 0.4)
        }
        return p
    }

    /// How long a backflip takes, from the first bend of the knees to dancing again (beats).
    static let flipBeats: Float = 2.8

    /// `x` beats in: the pose, how much of it to use, and how far round they are. Off the floor from 0.7 to 2.
    static func backflip(_ x: Float, quirk q: SIMD4<Float>) -> (PoseGoal, Float, Float) {
        let crouch = PoseGoal.mix(PoseGoal(), {
            var p = PoseGoal()
            p.hips = SIMD3(0, 0.40, -0.05); p.neck = SIMD3(0, 0.285, 0.13); p.head = SIMD3(0, 0.105, 0.045)
            p.handL = SIMD3(-0.18, 0.46, -0.16); p.handR = SIMD3(0.18, 0.46, -0.16)
            return p
        }(), 1)
        var reach = PoseGoal()
        reach.hips = SIMD3(0, 0.55, 0.02); reach.neck.z = -0.03
        reach.handL = SIMD3(-0.13, 1.13, 0.04); reach.handR = SIMD3(0.13, 1.13, 0.04)
        reach.toeL = SIMD3(0, -1, 0.5); reach.toeR = SIMD3(0, -1, 0.5)
        var tuck = PoseGoal()
        tuck.neck = SIMD3(0, 0.285, 0.10); tuck.waist = SIMD3(0, 0, -0.045); tuck.head = SIMD3(0, 0.107, 0.04)
        tuck.footL = SIMD3(-0.08, 0.36, 0.13); tuck.footR = SIMD3(0.08, 0.36, 0.13)
        tuck.handL = SIMD3(-0.13, 0.62, 0.23); tuck.handR = SIMD3(0.13, 0.62, 0.23)
        tuck.toeL = SIMD3(0, -0.6, 1); tuck.toeR = SIMD3(0, -0.6, 1)
        var ta = PoseGoal()              // ta-da
        ta.handL = SIMD3(-0.24, 1.06, 0.06); ta.handR = SIMD3(0.24, 1.06, 0.06)
        ta.neck.z = -0.015; ta.gaze = SIMD3(0, 0.25, 1)

        let much = smooth(0, 0.3, x) * (1 - smooth(2.45, flipBeats, x))
        if x < 0.5 { return (crouch, much, 0) }
        if x < 0.7 { return (.mix(crouch, reach, smooth(0.5, 0.7, x)), much, 0) }
        if x < 2 {
            let a = (x - 0.7) / 1.3
            var p = PoseGoal.mix(reach, tuck, smooth(0.02, 0.30, a))
            p = .mix(p, crouch, 0.45 * smooth(0.80, 1, a))
            p.jump = 4 * a * (1 - a) * (0.40 + 0.08 * q.x)
            let r = min(1, a / 0.90)         // (upright again just before the feet touch)
            return (p, 1, 2 * .pi * (0.45 * r + 0.55 * smooth(0, 1, r)))
        }
        return (.mix(.mix(PoseGoal(), crouch, 0.45), ta, smooth(2.05, 2.35, x)), much, 0)
    }
}
