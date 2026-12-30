// Part of Barbeat, by Ichiro Ashihara (@IchiroA). MIT License.
import Foundation
import simd

/// The club's cameras.
enum ClubShot: String, CaseIterable, Identifiable {
    case floor, balcony, dj, close, crane, stage, bar, wall
    var id: String { rawValue }

    var title: String {
        switch self {
        case .floor: return "Dance floor"
        case .balcony: return "Balcony"
        case .dj: return "DJ"
        case .close: return "Close up"
        case .crane: return "Crane"
        case .stage: return "Stage dancers"
        case .bar: return "Bar"
        case .wall: return "By the wall"
        }
    }

    struct View {
        var eye: SIMD3<Float>
        var target: SIMD3<Float>
        /// Up-and-down field of view, radians.
        var angle: Float
    }

    /// Where the camera is `t` seconds into the shot. `side` flips some shots left to right.
    func view(at t: Float, side: Float) -> View {
        switch self {
        case .floor:
            return View(eye: SIMD3(side * (1.6 - t * 0.09), 1.78 + 0.05 * sin(t * 0.7), 1.1 + t * 0.05),
                        target: SIMD3(-side * 0.5 + 0.3 * sin(t * 0.3), 2.5, 16), angle: 1.02)
        case .balcony:
            return View(eye: SIMD3(side * (7.4 - t * 0.06), 5.1, 1.6 + t * 0.12), target: SIMD3(-side * 1.6, 0.9, 11.5), angle: 0.98)
        case .dj:
            return View(eye: SIMD3(side * (2.4 - t * 0.14), 3.05 + 0.04 * sin(t * 0.5), 21.7), target: SIMD3(-side * 0.5, 1.5, 9), angle: 1.05)
        case .close:
            let a = side * (0.5 + t * 0.07)
            return View(eye: SIMD3(3.4 * sin(a), 1.45 + 0.12 * sin(t * 0.4), 9.5 - 3.4 * cos(a)), target: SIMD3(-0.4 * side, 1.6, 12.5), angle: 0.9)
        case .crane:
            let a = side * (0.9 - t * 0.09)
            return View(eye: SIMD3(6 * sin(a), 2.6 + 2.4 * (0.5 + 0.5 * sin(t * 0.22)), 9.5 - 8.2 * cos(a)), target: SIMD3(0, 1.5, 12.5), angle: 0.95)
        case .stage:
            return View(eye: SIMD3(side * (1.3 + t * 0.10), 2.25 + 0.05 * sin(t * 0.5), 14.6), target: SIMD3(side * 1.9, 2.15, 19.6), angle: 0.72)
        case .bar:
            return View(eye: SIMD3(-5.7, 1.72, 9.9 + t * 0.10), target: SIMD3(-9.0, 1.38, 12.75 + t * 0.03), angle: 0.88)
        case .wall:
            return View(eye: SIMD3(6.3, 1.2, 10.5 + t * 0.10), target: SIMD3(9.3, 0.98, 12.0 + t * 0.06), angle: 1.0)
        }
    }
}

/// Cuts between the cameras the way a director would: on the bar, sooner when the music is big, and always on a drop.
final class ClubDirector {
    private(set) var shot = ClubShot.floor
    private var side: Float = 1
    private var started = 0.0
    private var until = 16.0
    private var drops = 0
    private var section = MusicSection.calm
    private var dice = Dice(5)
    /// When the bar or the wall was last on.
    private var aside = -1000.0
    private var punch: Float = 0
    /// How many cuts so far.
    private(set) var cuts = 0

    /// For tests: a fixed view instead.
    static var fixed: ClubShot.View?

    /// `dancers`: someone is on the podiums. `sitting`: someone is by the wall. `zoom`: how hard each
    /// beat zooms in, 0...1.
    func update(_ m: MusicFrame, held: ClubShot?, pace: Float, dancers: Bool = false, sitting: Bool = false, zoom: Float = 0, reduceMotion: Bool) -> ClubShot.View {
        if let fixed = Self.fixed { return fixed }
        if let held {
            if held != shot { cut(to: held, m, pace) }
        } else if m.drops != drops {
            // The drop: wide, so you see the whole place go.
            cut(to: shot == .floor ? .dj : .floor, m, pace)
        } else if m.beat >= until, m.time - started > 3.5 {
            var choices: [ClubShot]
            switch m.section {
            case .calm: choices = [.crane, .balcony]
            case .groove: choices = [.floor, .balcony, .dj, .close, .crane]
            case .buildUp: choices = [.close, .floor, .crane]
            case .drop: choices = [.floor, .dj, .balcony, .close]
            case .breakdown: choices = [.crane, .close, .balcony]
            }
            if dancers { choices.append(.stage) }
            // A look at the rest of the night, once in a while and never in the middle of something big.
            let quiet = m.section == .groove || m.section == .calm || m.section == .breakdown
            if quiet, m.time - aside > 50, dice.chance(0.5) { choices = sitting && dice.chance(0.5) ? [.wall] : [.bar] }
            let others = choices.filter { $0 != shot }
            cut(to: others[Int(dice.next() * Float(others.count) * 0.999)], m, pace)
        }
        drops = m.drops
        section = m.section
        // Shots slow down as they go on, so a held camera never drifts out of the room.
        let t = Float(m.time - started) * (reduceMotion ? 0.3 : 1)
        var view = shot.view(at: 14 * (1 - exp(-t / 14)), side: side)
        // Someone is holding this camera, and the bass is loud.
        let shake: Float = reduceMotion ? 0 : 1
        let s = Float(m.time.truncatingRemainder(dividingBy: 1000))
        view.eye += SIMD3(0.018 * sin(s * 1.1), 0.014 * sin(s * 1.7 + 1), 0) * shake
        view.target.y += (0.02 * sin(s * 0.9) - 0.035 * m.flash * m.energy) * shake
        view.angle *= 1 - 0.018 * m.flash * m.energy * shake
        // Beat Zoom: in at once, and back out before the next beat. On bass hits while the tempo isn't clear.
        let hit = m.sure ? exp(-m.phase * 3.6) * (0.45 + 0.55 * m.bass) : m.flash
        ease(&punch, to: hit * m.presence, up: 0.025, down: 0.09, m.dt)
        view.angle = 2 * atan(tan(view.angle / 2) * (1 - 0.42 * min(1, max(0, zoom)) * punch * shake))
        return view
    }

    private func cut(to next: ClubShot, _ m: MusicFrame, _ pace: Float) {
        shot = next
        if next == .bar || next == .wall { aside = m.time }
        side = -side
        started = m.time
        cuts += 1
        // Bars a shot lasts: 8 at the slowest, 2 at the quickest, fewer when the music is big.
        let bars = 8 - 6 * min(1, max(0, pace)) + (m.section == .drop || m.section == .groove ? 0 : 2)
        until = (m.beat / 4).rounded(.up) * 4 + Double(max(2, bars.rounded())) * 4
    }
}

extension ClubShot.View {
    /// Left-handed view and projection (z runs away from the camera), depth 0...1.
    func matrix(aspect: Float) -> simd_float4x4 {
        let f = simd_normalize(target - eye), r = simd_normalize(simd_cross(SIMD3(0, 1, 0), f)), u = simd_cross(f, r)
        let look = simd_float4x4(SIMD4(r.x, u.x, f.x, 0), SIMD4(r.y, u.y, f.y, 0), SIMD4(r.z, u.z, f.z, 0),
                                 SIMD4(-simd_dot(r, eye), -simd_dot(u, eye), -simd_dot(f, eye), 1))
        let y = 1 / tan(angle / 2), near: Float = 0.1, far: Float = 60
        let lens = simd_float4x4(SIMD4(y / aspect, 0, 0, 0), SIMD4(0, y, 0, 0), SIMD4(0, 0, far / (far - near), 1),
                                 SIMD4(0, 0, -near * far / (far - near), 0))
        return lens * look
    }
}
