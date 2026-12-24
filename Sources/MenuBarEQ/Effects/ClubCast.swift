// Part of Barbeat, by Ichiro Ashihara (@IchiroA). MIT License.
import Foundation
import simd

/// When the dancers on the podiums come out.
enum StageDancers: String, CaseIterable, Identifiable {
    case off, big, always
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: return "Off"
        case .big: return "Big moments"
        case .always: return "All night"
        }
    }
}

/// People with something else to do than dance on the floor.
enum ClubRole: Equatable {
    case crowd
    /// On podium 0...3. The two inner ones dance together, mirrored; so do the outer ones.
    case stage(Int)
    /// Half of a couple; `lead` is the taller one.
    case couple(Int, lead: Bool)
    case bartender(shaking: Bool)
    case guest(Guest)
    case sitter(Sitter)

    enum Guest { case chatting, waiting, watching, asleep }
    enum Sitter { case slumped, friend, passedOut, stillDancing }

    /// What they do instead of dancing, in body space (see `PoseGoal`). Nil: they dance.
    func goal(beat b: Float, _ m: MusicFrame, quirk q: SIMD4<Float>, hands: Float, calm: Float) -> PoseGoal? {
        let whole = Float.pi * 2, breath = sin(Float(m.time) * 1.3 + q.x * 6), t = Float(m.time)
        let nod = pow(0.5 + 0.5 * cos(b * whole), 1.5) * m.energy * calm
        var p = PoseGoal()
        switch self {
        case .crowd, .stage, .couple: return nil

        case .bartender(let shaking):
            p.neck.z += 0.02 + 0.006 * nod
            if shaking {
                // A cocktail shaker by the ear, on the beat; now and then they put it down to pour.
                let pour = min(1, max(0, sin(t * 0.35 + q.y * 6) * 4 - 1.6))
                let shake = 0.035 * sin(b * whole * 2) * calm
                let up = SIMD3<Float>(0.13, 0.88 + shake, 0.13 + shake), down = SIMD3<Float>(0.05, 0.72, 0.24)
                p.handR = simd_mix(up, down, SIMD3(repeating: pour))
                p.handL = simd_mix(up + SIMD3(-0.05, -0.05, 0.03), SIMD3(-0.05, 0.66, 0.25), SIMD3(repeating: pour))
                p.shoulders = -0.25 * (1 - pour)
            } else {
                // Wipes the bar, in circles.
                p.neck.z += 0.05; p.neck.y -= 0.012
                p.handR = SIMD3(0.10 + 0.07 * sin(t * 2.2) * calm, 0.65, 0.25 + 0.03 * cos(t * 2.2) * calm)
                p.handL = SIMD3(-0.15, 0.65, 0.22)
                p.gaze = SIMD3(0.4 * sin(t * 0.3), -0.25, 1)
            }

        case .guest(let kind):
            p.footL.x -= 0.02; p.footR.x += 0.02
            p.hips.x += 0.012 * sin(t * 0.4 + q.y * 6)
            switch kind {
            case .chatting:
                // Turned to a friend, a drink in the inside hand, talking with the other.
                let talk = max(0, sin(t * 0.5 + q.x * 6))
                p.handR = SIMD3(0.10, 0.70 + 0.05 * max(0, sin(t * 0.23 + q.z * 9)), 0.20)
                p.handL = SIMD3(-0.14, 0.60 + 0.10 * talk * (0.6 + 0.4 * sin(t * 5)), 0.16 + 0.04 * talk)
                p.head.z += 0.01 * nod; p.neck.z += 0.02
            case .waiting:
                // Has been trying to order since midnight.
                let wave = 0.05 * sin(t * 6) * max(0, sin(t * 0.4)) * calm
                p.neck.z += 0.06; p.neck.y -= 0.008
                p.handR = SIMD3(0.13 + wave, 1.06 + 0.02 * breath, 0.10)
                p.handL = SIMD3(-0.13, 0.655, 0.22)
            case .watching:
                // Back against the bar, an elbow on it.
                p.neck.z -= 0.035
                p.handL = SIMD3(-0.20, 0.62, -0.05); p.elbowL = SIMD3(-0.6, 0, -1)
                p.handR = SIMD3(0.11, 0.68 + 0.09 * hands, 0.18)
                p.footL.z += 0.08; p.head.z += 0.014 * nod
            case .asleep:
                // Head down on the bar.
                p.hips.z -= 0.09; p.hips.y -= 0.02
                p.neck = SIMD3(0, 0.235 + 0.004 * breath, 0.215); p.head = SIMD3(0.02, -0.015, 0.10)
                p.gaze = SIMD3(0.85, -0.45, 0.2)
                p.handL = SIMD3(-0.10, 0.665, 0.30); p.handR = SIMD3(0.12, 0.665, 0.27)
                p.elbowL = SIMD3(-1, 0.1, 0.1); p.elbowR = SIMD3(1, 0.1, 0.1)
                p.waist = SIMD3(0, 0.03, -0.03)
            }

        case .sitter(let kind):
            // On the floor, back against the wall.
            p.hips = SIMD3(0, 0.080, 0)
            p.neck = SIMD3(0, 0.312, -0.030); p.waist = SIMD3(0, 0, -0.015)
            p.kneeL = SIMD3(-0.25, 1, 0.3); p.kneeR = SIMD3(0.25, 1, 0.3)
            func kneesUp() {
                p.footL = SIMD3(-0.10, 0.042, 0.27); p.footR = SIMD3(0.10, 0.042, 0.25)
            }
            func legsOut() {
                p.footL = SIMD3(-0.12, 0.05, 0.485); p.footR = SIMD3(0.11, 0.05, 0.480)
                p.toeL = SIMD3(-0.45, 0.9, 0.3); p.toeR = SIMD3(0.5, 0.9, 0.3)
            }
            switch kind {
            case .slumped:
                // Forehead on the arms, arms on the knees.
                kneesUp()
                p.neck = SIMD3(0, 0.275 + 0.004 * breath, 0.115); p.head = SIMD3(0, 0.055, 0.085)
                p.gaze = SIMD3(0.1, -0.85, 0.5); p.waist = SIMD3(0, 0.02, -0.055)
                p.handL = SIMD3(0.06, 0.30, 0.27); p.handR = SIMD3(-0.05, 0.31, 0.26)
                p.elbowL = SIMD3(-1, 0, 0.2); p.elbowR = SIMD3(1, 0, 0.2)
            case .friend:
                // Patting them on the back: there, there.
                kneesUp()
                let pat = 0.018 * abs(sin(t * 3.0)) * calm
                p.shoulders = 0.35
                p.handR = SIMD3(0.25, 0.335 + pat, 0.045); p.elbowR = SIMD3(0.4, -0.3, 1)
                p.handL = SIMD3(-0.10, 0.36, 0.22)
                p.gaze = SIMD3(0.8, -0.15, 0.6)
            case .passedOut:
                // Out cold, sliding down to one side.
                legsOut()
                p.neck = SIMD3(0.055, 0.300 + 0.004 * breath, -0.02); p.head = SIMD3(0.055, 0.088, 0.035)
                p.gaze = SIMD3(0.35, -0.65, 0.7); p.shoulderTilt = -0.18
                p.handL = SIMD3(-0.17, 0.045, 0.10); p.handR = SIMD3(0.21, 0.035, 0.08)
            case .stillDancing:
                // The legs have stopped, the night hasn't.
                legsOut()
                p.footR = SIMD3(0.12, 0.042, 0.27); p.toeR = SIMD3(0, 0, 1)
                p.head = SIMD3(0.03 * sin(b * .pi / 2), 0.110, 0.005)
                p.gaze = SIMD3(0.3 * sin(b * .pi / 4), 0.35, 1)
                let up = 0.35 + 0.65 * min(1, m.energy * 1.3)
                p.handR = SIMD3(0.14 + 0.07 * sin(b * .pi) * calm, 0.40 + 0.26 * up, 0.09)
                p.handL = SIMD3(-0.17, 0.045, 0.10)
            }
            // Big moments get one limp arm out of anybody. Then it drops again.
            if hands > 0.001, kind != .friend, kind != .stillDancing {
                let to = SIMD3<Float>(0.13 + 0.03 * sin(b * .pi), 0.60, 0.10)
                p.handR = simd_mix(p.handR, to, SIMD3(repeating: hands * 0.95))
                p.elbowR = simd_mix(p.elbowR, SIMD3(0.4, -0.6, 0.3), SIMD3(repeating: hands))
            }
        }
        return p
    }

    /// Arms around each other and a kiss. `k`: how far into it they are; the rest is their dance.
    static func kiss(_ dance: PoseGoal, lead: Bool, _ k: Float, time t: Float, quirk q: Float) -> PoseGoal {
        guard k > 0.001 else { return dance }
        var p = PoseGoal()
        let sway = 0.010 * sin(t * 0.9 + q * 6)
        p.hips.x += lead ? sway : -sway
        p.neck = SIMD3(0, 0.318, 0.030)
        p.shoulderTilt = 0.03 * sin(t * 0.7)
        if lead {
            p.head = SIMD3(-0.012, 0.104, 0.030); p.gaze = SIMD3(0.16, -0.22, 1)
            // Around the waist.
            p.handL = SIMD3(-0.06, 0.62, 0.285); p.handR = SIMD3(0.07, 0.65, 0.285)
            p.elbowL = SIMD3(-1, -0.4, 0); p.elbowR = SIMD3(1, -0.4, 0)
        } else {
            p.head = SIMD3(-0.012, 0.112, 0.024); p.gaze = SIMD3(0.16, 0.18, 1)
            // Around the neck.
            p.handL = SIMD3(-0.03, 0.895, 0.275); p.handR = SIMD3(0.05, 0.905, 0.270)
            p.elbowL = SIMD3(-1, -0.2, 0.1); p.elbowR = SIMD3(1, -0.2, 0.1)
            p.footL.z += 0.02; p.footL.y += 0.01
        }
        return .mix(dance, p, k)
    }
}

/// Where the extras are, and the podiums they dance on.
extension ClubRoom {
    /// Podiums on the stage: left to right.
    static let podiums: [Float] = [-4.0, -2.75, 2.75, 4.0]
    static let podiumZ: Float = 19.35
    /// Where a podium's top is when it's up, and when it's down in its shaft with someone on it.
    static let podiumUp: Float = 1.36, podiumDown: Float = -1.75
    /// The bar runs along the left wall, under the balcony.
    static let barX: Float = -8.35, barZ: ClosedRange<Float> = 10.4...14.7, barTop: Float = 1.10
    static let couples: [SIMD2<Float>] = [SIMD2(1.7, 13.2), SIMD2(-3.3, 10.6), SIMD2(3.7, 8.3), SIMD2(-2.1, 6.0)]
}
