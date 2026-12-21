// Offline tuning for Automatic Moments: plays an audio file through SpectrumAnalyzer, the beat clock and
// MusicChangeDetector at 60 fps (silently) and prints every change it hears, plus the Moments the scheduler
// would start with the default settings (Automatic, 30–60 s gap... or the gap given).
//
//   swiftc -O -o .build/tune-moments Sources/MenuBarEQ/SpectrumAnalyzer.swift Sources/MenuBarEQ/SampleRingBuffer.swift \
//       Sources/MenuBarEQ/Lights/LightShow.swift Sources/MenuBarEQ/Lights/MusicChanges.swift \
//       Sources/MenuBarEQ/BeatTracker.swift scripts/tune-moments/main.swift
//   .build/tune-moments song.mp3 [seconds=300] [min gap=10] [max gap=60] [--debug]

import AVFoundation

let args = CommandLine.arguments
let path = args[1]
let limit = args.count > 2 ? Double(args[2])! : 300
let minGap = args.count > 3 ? Float(args[3])! : 10
let maxGap = args.count > 4 ? Float(args[4])! : 60
let debug = args.contains("--debug")

let file = try! AVAudioFile(forReading: URL(fileURLWithPath: path))
let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: file.processingFormat.sampleRate,
                           channels: file.processingFormat.channelCount, interleaved: false)!
let total = AVAudioFrameCount(min(file.length, Int64(format.sampleRate * limit)))
let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: total)!
try! file.read(into: buffer, frameCount: total)
let frames = Int(buffer.frameLength)
let left = buffer.floatChannelData![0]
let right = buffer.floatChannelData![min(1, Int(format.channelCount) - 1)]

let ring = SampleRingBuffer(capacity: 1 << 15)
let analyzer = SpectrumAnalyzer()
let step = Int(format.sampleRate / 60)
let options = AnalyzerOptions(bandCount: 128, sensitivityDb: 0, autoLevel: true, mono: true, stereo: false)
let clock = BeatTracker()
let detector = MusicChangeDetector()
let scheduler = MomentScheduler()
var o = LightShow.Options()
o.moments = true
o.momentAutomatic = true
o.momentEveryMin = minGap
o.momentEveryMax = maxGap

func stamp(_ t: Double) -> String { String(format: "%d:%04.1f", Int(t) / 60, t.truncatingRemainder(dividingBy: 60)) }
var heard = 0, started = 0, silence: Double = 0
var pos = 0, frame = 0
while pos + step < frames {
    ring.write(left: left + pos, right: right + pos, count: step)
    pos += step
    analyzer.process(ring: ring, sampleRate: format.sampleRate, dt: 1 / 60, options: options)
    frame += 1
    let t = Double(frame) / 60
    let playing = analyzer.rms > 0.0005
    silence = playing ? 0 : silence + 1 / 60
    clock.update(levels: analyzer.mid.levels, playing: playing, dt: 1 / 60)
    let sure = clock.confidence >= BeatTracker.sure
    if let change = detector.update(levels: analyzer.mid.levels, rms: analyzer.rms, bpm: clock.bpm, tempoSure: sure,
                                    quickBPM: clock.quickBPM, quickSure: clock.quickSure, playing: playing, dt: 1 / 60) {
        heard += 1
        print("\(stamp(t))  heard \(change.rawValue)  [\(String(format: "%.0f BPM quick %.0f", clock.bpm, clock.quickBPM))] \(detector.debug)")
    }
    let signals = LightSignals(analyzer: analyzer, silence: silence, stereoLayout: false)
    if let m = scheduler.tick(signals: signals, options: o, lightCount: 9, playing: playing, bpm: clock.bpm,
                              tempoSure: sure, quickBPM: clock.quickBPM, quickSure: clock.quickSure, dt: 1 / 60) {
        started += 1
        print("\(stamp(t))      → Moment \(m.title)\(scheduler.lastRamps ? " (speeding up)" : "") for \(scheduler.lastChange?.rawValue ?? "nothing heard (longest gap)")")
    }
    if debug, frame % 60 == 0 { print("\(stamp(t))  \(detector.debug)  \(String(format: "%.0f BPM %.2f", clock.bpm, clock.confidence))") }
}
let minutes = Double(frame) / 60 / 60
print(String(format: "%.1f min: %d changes heard (%.1f/min), %d Moments", minutes, heard, Double(heard) / minutes, started))
