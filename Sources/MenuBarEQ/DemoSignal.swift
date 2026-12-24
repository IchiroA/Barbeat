// Part of Barbeat, by Ichiro Ashihara (@IchiroA). MIT License.
import Foundation
import AVFoundation

/// A synthetic stereo music-like signal for testing with `--demo`:
/// kick in the center, hats to the right, chord to the left, and a sweep that pans side to side.
final class DemoSignal {
    /// `--demo-mislabel N`: the sound really runs at 44,100 Hz but is called 48,000 for the first N seconds, the way
    /// Core Audio mislabels taps (see `RateMeter`).
    private static let mislabelFor: Double? = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--demo-mislabel"), i + 1 < args.count else { return nil }
        return Double(args[i + 1])
    }()
    private static let realRate: Double = mislabelFor == nil ? 48_000 : 44_100
    private(set) var sampleRate: Double = 48_000
    private var rendered: Double = 0
    private var time: Double = 0
    private var sweepPhase: Double = 0
    private var noise: UInt32 = 0x1234_5678
    private var left = [Float](repeating: 0, count: 8192)
    private var right = [Float](repeating: 0, count: 8192)
    /// `--demo-seconds N`: the music stops after N seconds (for testing what happens in silence).
    private let playFor: Double? = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--demo-seconds"), i + 1 < args.count else { return nil }
        return Double(args[i + 1])
    }()

    /// `--demo-file song.mp3 [start]`: plays a minute of that file (from `start` seconds, looping) instead of the
    /// made-up music, to test with real songs (Identify Song, say) without listening to the Mac.
    private let file: (left: [Float], right: [Float])? = DemoSignal.loadFile()
    private var filePosition = 0

    private static func loadFile() -> (left: [Float], right: [Float])? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--demo-file"), i + 1 < args.count else { return nil }
        let start = i + 2 < args.count ? Double(args[i + 2]) ?? 0 : 0
        do {
            let file = try AVAudioFile(forReading: URL(fileURLWithPath: args[i + 1]))
            let source = file.processingFormat
            file.framePosition = min(file.length, AVAudioFramePosition(start * source.sampleRate))
            let frames = AVAudioFrameCount(min(60 * source.sampleRate, Double(file.length - file.framePosition)))
            guard frames > 0, let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: frames),
                  let format = AVAudioFormat(standardFormatWithSampleRate: realRate, channels: 2),
                  let converter = AVAudioConverter(from: source, to: format),
                  let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(frames) * realRate / source.sampleRate) + 4096)
            else { return nil }
            try file.read(into: input, frameCount: frames)
            var fed = false
            var error: NSError?
            converter.convert(to: output, error: &error) { _, status in
                if fed { status.pointee = .endOfStream; return nil }
                fed = true
                status.pointee = .haveData
                return input
            }
            guard error == nil, let channels = output.floatChannelData, output.frameLength > 0 else { return nil }
            let count = Int(output.frameLength)
            print("demo: playing \(args[i + 1]) from \(start) s (\(count / Int(realRate)) s, looping)")
            return (Array(UnsafeBufferPointer(start: channels[0], count: count)), Array(UnsafeBufferPointer(start: channels[1], count: count)))
        } catch {
            print("demo: can't play \(args[i + 1]): \(error.localizedDescription)")
            return nil
        }
    }

    func render(seconds: Double, into ring: SampleRingBuffer) {
        rendered += seconds
        if let wrong = Self.mislabelFor, rendered >= wrong, sampleRate != Self.realRate {
            sampleRate = Self.realRate
            SongIdentifier.shared.rateChanged()
        }
        let count = min(left.count, Int(seconds * Self.realRate))
        guard count > 0 else { return }
        if let file {
            for i in 0..<count {
                left[i] = file.left[filePosition]
                right[i] = file.right[filePosition]
                filePosition = (filePosition + 1) % file.left.count
            }
            left.withUnsafeBufferPointer { l in
                right.withUnsafeBufferPointer { r in
                    ring.write(left: l.baseAddress!, right: r.baseAddress!, count: count)
                }
            }
            return
        }
        for i in 0..<count {
            let t = time + Double(i) / Self.realRate

            let beat = t.truncatingRemainder(dividingBy: 0.5)
            let kick = sin(2 * .pi * (48 + 90 * exp(-beat * 35)) * beat) * exp(-beat * 9) * 0.7

            noise = noise &* 1_664_525 &+ 1_013_904_223
            let white = Double(Int32(bitPattern: noise)) / Double(Int32.max)
            let hatTime = (t + 0.25).truncatingRemainder(dividingBy: 0.5)
            let hat = white * exp(-hatTime * 45) * 0.12

            let sweepFreq = 150 * pow(2, 6.5 * (0.5 + 0.5 * sin(t * 0.5)))
            sweepPhase += 2 * .pi * sweepFreq / Self.realRate
            let sweep = sin(sweepPhase) * 0.08
            let pan = 0.5 + 0.5 * sin(t * 0.9) // 0 = left, 1 = right

            let swell = 0.5 + 0.5 * sin(t * 1.3)
            let chord = (sin(2 * .pi * 220 * t) + sin(2 * .pi * 277.2 * t) + sin(2 * .pi * 329.6 * t)) * 0.04 * swell

            let gain: Double = playFor.map { t < $0 ? 1 : 0 } ?? 1
            left[i] = Float((kick + hat * 0.3 + sweep * (1 - pan) + chord) * gain)
            right[i] = Float((kick + hat + sweep * pan + chord * 0.3) * gain)
        }
        time += Double(count) / Self.realRate
        left.withUnsafeBufferPointer { l in
            right.withUnsafeBufferPointer { r in
                ring.write(left: l.baseAddress!, right: r.baseAddress!, count: count)
            }
        }
    }
}
