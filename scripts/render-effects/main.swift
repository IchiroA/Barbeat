// Renders an effect to a song, offscreen: no window, no audio, no permissions. For looking at effects and measuring them.
//
//   ./scripts/render-effects/run.sh <any pad but kaleidoscope> song.mp3 start seconds out.mp4 [--shot dj] [--size 1280x720]
//       [--picture screen.png] [--from liquid] [--log] [name=0.8 ...]
// Remix: --mix neon:highs:0.5:0.4,glass:bass:0.4:0.2 ticks only those (trigger, sensitivity, stays); --timed 0.5.
// --from: crossfades from that effect over the first two seconds.
//
// Prints frame times, the sections heard, and the most flashes in any one second.

import AVFoundation
import CoreGraphics
import ImageIO
import Metal

let args = CommandLine.arguments
func option(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
guard args.count > 5, let kind = EffectKind(rawValue: args[1]), kind != .kaleidoscope,
      let start = Double(args[3]), let seconds = Double(args[4]) else {
    print("usage: render-effects <liquid|club> song start seconds out.mp4 [--shot x] [--size WxH] [--picture p] [--log] [slider=0.5]"); exit(2)
}
let size = (option("--size") ?? "1280x720").split(separator: "x").compactMap { Int($0) }
let width = size[0], height = size[1], log = args.contains("--log")

let file = try! AVAudioFile(forReading: URL(fileURLWithPath: args[2]))
let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: file.processingFormat.sampleRate,
                           channels: file.processingFormat.channelCount, interleaved: false)!
// The beat clock gets up to 12 s of the song before `start` to lock on, like a listener who was already there.
let lead = min(start, 12)
file.framePosition = AVAudioFramePosition((start - lead) * format.sampleRate)
let total = AVAudioFrameCount(min(Double(file.length - file.framePosition), (seconds + lead) * format.sampleRate))
let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: total)!
try! file.read(into: buffer, frameCount: total)
let left = buffer.floatChannelData![0], right = buffer.floatChannelData![min(1, Int(format.channelCount) - 1)]

// --solo 9: one person alone, close up, doing that recording (-1 = the written moves).
let dances = "Licensed/Dances.bin"
if FileManager.default.fileExists(atPath: dances), !args.contains("--no-dances") { DanceClip.all = DanceClip.load(URL(fileURLWithPath: dances)) }
if let solo = option("--solo").flatMap(Int.init) {
    ClubCrowd.solo = solo
    ClubCrowd.soloPerson = option("--person").flatMap(Int.init) ?? 1
    ClubDirector.fixed = .init(eye: SIMD3(1.1, 1.35, 5.2), target: SIMD3(0, 0.98, 9), angle: 0.62)
}
// --look 1,1.6,9,0,1.2,13: a camera at the first three, looking at the last three.
if let v = option("--look")?.split(separator: ",").compactMap({ Float($0) }), v.count == 6 {
    ClubDirector.fixed = .init(eye: SIMD3(v[0], v[1], v[2]), target: SIMD3(v[3], v[4], v[5]), angle: 0.7)
}
ClubBodies.file = URL(fileURLWithPath: "Resources/Bodies.bin")
print("\(DanceClip.all.count) recorded dances")

guard let stage = EffectStage(), (kind == .remix || stage.prepare(kind)) else { print("no graphics"); exit(1) }
if CommandLine.arguments.contains("--log") { ClubLights.log = { print($0) } }
let from = option("--from").flatMap { EffectKind(rawValue: $0) }
if let from, !stage.prepare(from) { print("no \(from)"); exit(1) }
var fromControls = EffectControls()
for s in from?.sliders ?? [] { fromControls.values[s.id] = Float(s.start) }
let textureInfo = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
textureInfo.usage = [.renderTarget, .shaderRead]
textureInfo.storageMode = .shared
let target = stage.device.makeTexture(descriptor: textureInfo)!
var picture: MTLTexture?
if let path = option("--picture"), let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
   let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: image.width, height: image.height, mipmapped: false)
    d.usage = .shaderRead; d.storageMode = .shared
    picture = stage.device.makeTexture(descriptor: d)
    let c = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    picture?.replace(region: MTLRegionMake2D(0, 0, image.width, image.height), mipmapLevel: 0, withBytes: c.data!, bytesPerRow: image.width * 4)
}
var controls = EffectControls()
for s in kind.sliders { controls.values[s.id] = Float(s.start) }
for a in args.dropFirst(6) { let p = a.split(separator: "="); if p.count == 2, let v = Float(p[1]) { controls.values[String(p[0])] = v } }
controls.shot = option("--shot").flatMap { ClubShot(rawValue: $0) }
// --hold co2:2-5,laser:3-6 holds those buttons from second 2 to 5, and so on.
let holds = (option("--hold") ?? "").split(separator: ",").compactMap { h -> (ClubHold, Double, Double)? in
    let p = h.split(separator: ":"), t = (p.last ?? "").split(separator: "-").compactMap { Double($0) }
    guard p.count == 2, t.count == 2, let what = ClubHold(rawValue: String(p[0])) else { return nil }
    return (what, t[0], t[1])
}
var plan = RemixPlan()
if let mix = option("--mix") {
    for i in plan.slots.indices { plan.slots[i].on = false }
    for part in mix.split(separator: ",") {
        let p = part.split(separator: ":").map(String.init)
        guard let i = plan.slots.firstIndex(where: { $0.kind.rawValue == p[0] }) else { print("no \(p[0])"); exit(2) }
        plan.slots[i].on = true
        if p.count > 1, let t = RemixTrigger(rawValue: p[1]) { plan.slots[i].trigger = t }
        if p.count > 2, let v = Float(p[2]) { plan.slots[i].sense = v }
        if p.count > 3, let v = Float(p[3]) { plan.slots[i].stay = v }
    }
}
if let v = option("--timed").flatMap(Float.init) { plan.timed = v }
let mixer = RemixMixer()
var mixed = plan.ticked[0], mixedBefore: EffectKind?, crossfade: Float = 1, remixAcross: Float = 1, changes = 0
func startControls(_ kind: EffectKind) -> EffectControls {
    var c = EffectControls(stage: controls.stage, reduceMotion: controls.reduceMotion)
    for s in kind.sliders { c.values[s.id] = Float(s.start) }
    return c
}
controls.stage = option("--stage").flatMap { StageDancers(rawValue: $0) } ?? .big
ClubCrowd.seed = option("--seed").flatMap(Int.init) ?? 7
ClubCrowd.late = args.contains("--late")
controls.reduceMotion = args.contains("--reduce-motion")

let encoder = Process(), pipe = Pipe()
signal(SIGPIPE, SIG_IGN)
encoder.executableURL = URL(fileURLWithPath: ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].first { FileManager.default.fileExists(atPath: $0) } ?? "/opt/homebrew/bin/ffmpeg")
encoder.arguments = ["-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "bgra", "-s", "\(width)x\(height)", "-r", "30", "-i", "-",
                     "-ss", "\(start)", "-t", "\(seconds)", "-i", args[2], "-map", "0:v", "-map", "1:a", "-c:v", "h264_videotoolbox",
                     "-b:v", "12M", "-pix_fmt", "yuv420p", "-c:a", "aac", "-shortest", "-movflags", "+faststart", args[5]]
encoder.standardInput = pipe
try! encoder.run()

let ring = SampleRingBuffer(capacity: 1 << 15), analyzer = SpectrumAnalyzer(), clock = BeatTracker(), director = MusicDirector()
let options = AnalyzerOptions(bandCount: 128, sensitivityDb: 0, autoLevel: true, mono: true, stereo: false)
let step = Int(format.sampleRate / 60)
var bytes = [UInt8](repeating: 0, count: width * height * 4)
var cpu: [Double] = [], gpu: [Double] = [], luma: [[Float]] = [], sections: [String] = [], previous = "", nan = 0
for frame in 0..<Int((seconds + lead) * 60) {
    guard (frame + 1) * step < Int(buffer.frameLength) else { break }
    ring.write(left: left + frame * step, right: right + frame * step, count: step)
    analyzer.process(ring: ring, sampleRate: format.sampleRate, dt: 1 / 60, options: options)
    clock.update(levels: analyzer.mid.levels, playing: analyzer.rms > 0.0005, dt: 1 / 60)
    let music = director.update(bands: analyzer.mid, rms: analyzer.rms, tempo: clock, voice: 0,
                                palette: MusicFrame().palette, reduceMotion: controls.reduceMotion, dt: 1 / 60)
    let t = Double(frame) / 60 - lead
    if music.section.rawValue != previous { previous = music.section.rawValue; sections.append(String(format: "%.1f %@", t, previous)) }
    guard t >= 0 else { continue }
    if log, frame % 60 == 0 {
        print(String(format: "%5.1f %@ beat %.1f bpm %.0f%@ energy %.2f bass %.2f highs %.2f loud %.2f tension %.2f", t, previous, music.beat,
                     music.bpm, music.sure ? "" : "?", music.energy, music.bass, music.highs, music.loudness, music.tension))
    }
    autoreleasepool {
        let commands = stage.queue.makeCommandBuffer()!
        let began = CFAbsoluteTimeGetCurrent()
        let across = from == nil ? 1 : Float(min(1, t / 2))
        controls.held = Set(holds.filter { t >= $0.1 && t < $0.2 }.map { $0.0 })
        var showing = [EffectStage.Showing(kind: kind, amount: across, controls: controls)]
        if kind == .remix {
            for k in plan.ticked where !stage.isReady(k) { _ = stage.prepare(k) }
            remixAcross = min(1, remixAcross + 1 / 60 / crossfade)
            if let c = mixer.update(music, plan: plan, current: mixed, ready: { [remixAcross] in remixAcross >= 1 && stage.isReady($0) }, reduceMotion: controls.reduceMotion) {
                mixedBefore = mixed; mixed = c.kind; crossfade = c.fade; remixAcross = 0; changes += 1
                print(String(format: "%6.2f beat %.2f  %@ (%@)", t, music.beat, c.kind.rawValue, c.trigger?.rawValue ?? "time"))
            }
            showing = [.init(kind: mixed, amount: remixAcross, controls: startControls(mixed))]
            if let mixedBefore, remixAcross < 1 { showing.append(.init(kind: mixedBefore, amount: 1 - remixAcross, controls: startControls(mixedBefore))) }
        }
        if let from, across < 1 { showing.append(.init(kind: from, amount: 1 - across, controls: fromControls)) }
        stage.draw(showing, music: music, screen: picture, fade: 1, target: target, commands: commands)
        cpu.append(CFAbsoluteTimeGetCurrent() - began)
        commands.commit(); commands.waitUntilCompleted()
        if let e = commands.error { print("GPU error: \(e)"); exit(1) }
        gpu.append(commands.gpuEndTime - commands.gpuStartTime)
        target.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        // Brightness of a 4 x 3 grid, for the flash count.
        var cells = [Float](repeating: 0, count: 12), counts = [Float](repeating: 0, count: 12)
        for y in stride(from: 0, to: height, by: 8) { for x in stride(from: 0, to: width, by: 8) {
            let i = (y * width + x) * 4
            func linear(_ v: UInt8) -> Float { pow(Float(v) / 255, 2.2) }
            let c = (y * 3 / height) * 4 + x * 4 / width
            cells[c] += 0.0722 * linear(bytes[i]) + 0.7152 * linear(bytes[i + 1]) + 0.2126 * linear(bytes[i + 2]); counts[c] += 1
        } }
        luma.append(zip(cells, counts).map { $0 / $1 })
        if frame % 2 == 0 { try? pipe.fileHandleForWriting.write(contentsOf: Data(bytes)) }
    }
}
try? pipe.fileHandleForWriting.close()
encoder.waitUntilExit()

// A flash: brightness up and back down by 10% of full, over a quarter of the picture. Safe: at most 3 in any second.
var flashes: [[Double]] = Array(repeating: [], count: 12)
for c in 0..<12 {
    var low = luma.first?[c] ?? 0, high = low, rising = true
    for (i, l) in luma.map({ $0[c] }).enumerated() {
        if rising { high = max(high, l); if high - l >= 0.1 { if high - low >= 0.1 { flashes[c].append(Double(i) / 60) }; rising = false; low = l } else { low = min(low, l) } }
        else { low = min(low, l); if l - low >= 0.1 { rising = true; high = l } }
    }
}
var worst = 0
for i in 0..<(luma.count) {
    let t = Double(i) / 60
    let perCell = flashes.map { f in f.filter { $0 >= t && $0 < t + 1 }.count }.sorted(by: >)
    worst = max(worst, perCell[2])     // at least 3 of 12 cells (a quarter of the picture)
}
func stat(_ v: [Double]) -> String { let s = v.sorted(); return s.isEmpty ? "-" : String(format: "median %.2f ms, 99%% %.2f ms", s[s.count / 2] * 1000, s[s.count * 99 / 100] * 1000) }
print("frames \(gpu.count) at \(width)x\(height)  CPU \(stat(cpu))  GPU \(stat(gpu))")
print("sections: \(sections.joined(separator: ", "))")
print("most flashes in a second: \(worst) (limit 3)")
let bright = luma.map { $0.reduce(0, +) / 12 }
print(String(format: "brightness: lowest %.3f, highest %.3f", bright.min() ?? 0, bright.max() ?? 0))
if kind == .remix { print("changes: \(changes) in \(Int(seconds)) s") }

/// The app's stamp picture needs AppKit's side of the kaleidoscope: there's none here.
enum KaleidoscopeStamp { static func texture(of image: CGImage, device: MTLDevice, queue: MTLCommandQueue) -> MTLTexture? { nil } }
