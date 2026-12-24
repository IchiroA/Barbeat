// Barbeat · Ichiro Ashihara (@IchiroA) · MIT License
import Foundation

/// Works out how many samples a second really arrive, from the audio callbacks themselves.
///
/// The rate Core Audio puts on a tap can be wrong: on macOS 27.4 a tap says 48,000 Hz while its samples come at the
/// output device's 44,100. Believing the label makes everything look 9% too high, and Shazam finds nothing.
/// Only used on the audio queue.
struct RateMeter {
    /// Long enough to tell neighbouring rates apart, short enough to be done before Shazam's first question (3 s).
    private static let window = 0.25
    private static let standardRates: [Double] = [8_000, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000,
                                                  44_100, 48_000, 88_200, 96_000, 176_400, 192_000]
    private let secondsPerTick: Double
    private var start: UInt64 = 0
    private var last: UInt64 = 0
    private var lastFrames = 0
    /// Frames delivered from `start` up to, but not including, the latest callback.
    private var frames = 0
    private var candidate: Double?

    init() {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        self.init(secondsPerTick: Double(info.numer) / Double(info.denom) / 1_000_000_000)
    }

    init(secondsPerTick: Double) { self.secondsPerTick = secondsPerTick }

    /// Takes one callback: when its first sample was captured (host time) and how many frames it holds.
    /// Returns the rate each time two windows in a row agree on it, otherwise nil.
    mutating func add(hostTime: UInt64, frames count: Int) -> Double? {
        guard hostTime > 0, count > 0 else { return nil }
        defer { last = hostTime; lastFrames = count }
        // The first callback, or a pause or a dropout (taps stop while nothing plays): start over.
        // Even at the lowest rate, a callback never lasts longer than its frames do.
        guard last > 0, hostTime > last,
              Double(hostTime - last) * secondsPerTick < max(0.05, Double(lastFrames) / 8_000 * 1.5) else {
            restart(at: hostTime)
            candidate = nil
            return nil
        }
        frames += lastFrames
        let elapsed = Double(hostTime - start) * secondsPerTick
        guard elapsed >= Self.window else { return nil }
        let measured = Double(frames) / elapsed
        restart(at: hostTime)
        // A dropout inside the window gives a rate between the standard ones: ignore it.
        let nearest = Self.standardRates.min { abs($0 - measured) < abs($1 - measured) }!
        guard abs(nearest - measured) < nearest * 0.01 else { candidate = nil; return nil }
        defer { candidate = nearest }
        return candidate == nearest ? nearest : nil
    }

    private mutating func restart(at hostTime: UInt64) {
        start = hostTime
        frames = 0
    }
}
