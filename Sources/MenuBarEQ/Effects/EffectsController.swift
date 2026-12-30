// Part of Barbeat, by Ichiro Ashihara (@IchiroA). MIT License.
import AppKit
import Combine
import CoreVideo
import Metal
import QuartzCore
import SwiftUI
import os

private let effectsLog = Logger(subsystem: "com.ia.MenuBarEQ", category: "effects")

/// The effects' sliders and choices (`effects.*`). Whether one is running isn't saved, so none starts by itself.
final class EffectsSettings: ObservableObject {
    static let shared = EffectsSettings()
    private let defaults = UserDefaults.standard

    /// The pad whose sliders show.
    @Published var picked: EffectKind { didSet { defaults.set(picked.rawValue, forKey: "effects.picked") } }
    /// The club's camera (nil: Auto).
    @Published var shot: ClubShot? { didSet { defaults.set(shot?.rawValue ?? "auto", forKey: "effects.club.camera") } }
    /// When the club's podium dancers come out.
    @Published var stage: StageDancers { didSet { defaults.set(stage.rawValue, forKey: "effects.club.stage") } }
    /// What Remix mixes, and what brings each one in.
    @Published private(set) var plan = RemixPlan()
    @Published private var values: [String: Double] = [:]

    private init() {
        picked = EffectKind(rawValue: defaults.string(forKey: "effects.picked") ?? "") ?? .kaleidoscope
        shot = ClubShot(rawValue: defaults.string(forKey: "effects.club.camera") ?? "")
        stage = StageDancers(rawValue: defaults.string(forKey: "effects.club.stage") ?? "") ?? .big
        for (i, start) in RemixSlot.starts.enumerated() {
            let key = Self.slotKey(start.kind)
            func level(_ name: String, _ otherwise: Float) -> Float { min(1, max(0, (defaults.object(forKey: key + name) as? Double).map { Float($0) } ?? otherwise)) }
            plan.slots[i].on = defaults.object(forKey: key + "on") as? Bool ?? start.on
            plan.slots[i].trigger = RemixTrigger(rawValue: defaults.string(forKey: key + "trigger") ?? "") ?? start.trigger
            plan.slots[i].sense = level("sense", start.sense)
            plan.slots[i].stay = level("stay", start.stay)
        }
        if !plan.slots.contains(where: \.on) { plan.slots[0].on = true }
        plan.timed = (defaults.object(forKey: "effects.remix.timed") as? Double).map { min(1, max(0, Float($0))) } ?? plan.timed
        for kind in EffectKind.allCases {
            for slider in kind.sliders {
                let key = Self.key(kind, slider.id)
                values[key] = min(1, max(0, defaults.object(forKey: key) as? Double ?? slider.start))
            }
        }
    }

    private static func key(_ kind: EffectKind, _ id: String) -> String { "effects.\(kind.rawValue).\(id)" }

    func binding(_ kind: EffectKind, _ slider: EffectKind.Slider) -> Binding<Double> {
        let key = Self.key(kind, slider.id)
        return Binding(get: { self.values[key] ?? slider.start },
                       set: { self.values[key] = $0; self.defaults.set($0, forKey: key) })
    }

    private static func slotKey(_ kind: EffectKind) -> String { "effects.remix.\(kind.rawValue)." }

    /// Changes one effect's place in Remix, and saves what changed. The last one ticked stays ticked.
    func setSlot(_ kind: EffectKind, _ change: (inout RemixSlot) -> Void) {
        guard let i = plan.slots.firstIndex(where: { $0.kind == kind }) else { return }
        let old = plan.slots[i], key = Self.slotKey(kind)
        var new = old
        change(&new)
        if !new.on, plan.ticked == [kind] { new.on = true }
        if new.on != old.on { defaults.set(new.on, forKey: key + "on") }
        if new.trigger != old.trigger { defaults.set(new.trigger.rawValue, forKey: key + "trigger") }
        if new.sense != old.sense { defaults.set(Double(new.sense), forKey: key + "sense") }
        if new.stay != old.stay { defaults.set(Double(new.stay), forKey: key + "stay") }
        plan.slots[i] = new
    }

    var timed: Double {
        get { Double(plan.timed) }
        set { plan.timed = Float(newValue); defaults.set(newValue, forKey: "effects.remix.timed") }
    }

    // The kaleidoscope's picture for Remix, loaded when it changes.
    private var stamp: CGImage?, stampVersion = -1

    private func kaleidoscopeOptions() -> KaleidoscopeOptions {
        let k = KaleidoscopeSettings.shared
        if stampVersion != k.stampVersion {
            stampVersion = k.stampVersion
            stamp = k.stampName == nil ? nil : KaleidoscopeStamp.image(at: KaleidoscopeStamp.storedURL)
        }
        return KaleidoscopeOptions(
            pattern: Float(KaleidoscopePattern.allCases.firstIndex(of: k.pattern) ?? 1), segments: Float(k.segments),
            vivid: k.colors == .natural ? 0 : Float(k.vividLevel), tint: k.colors == .barbeat ? 1 : 0,
            flower: k.flower ? Float(k.flowerLevel) : 0, glow: k.glow ? Float(k.glowLevel) : 0,
            spin: Float(k.spin), beatZoom: Float(k.beatZoom), scale: Float(k.zoom), twist: Float(k.twist), twistBeat: Float(k.twistBeat),
            tube: k.shape == .tube, wanderSpeed: k.wander ? Float(k.wanderSpeed) : 0,
            stamp: stamp, stampVersion: stampVersion, stampOpacity: k.stamp ? Float(k.stampOpacity) : 0, stampSize: Float(k.stampSize),
            stampDistance: Float(k.stampDistance), stampSpin: Float(k.stampSpin), stampPulse: Float(k.stampPulse), stampTint: Float(k.stampTint))
    }

    func controls(for kind: EffectKind, reduceMotion: Bool) -> EffectControls {
        var c = EffectControls(shot: kind == .club ? shot : nil, stage: stage, reduceMotion: reduceMotion)
        if kind == .kaleidoscope { c.kaleidoscope = kaleidoscopeOptions() }
        for slider in kind.sliders { c.values[slider.id] = Float(values[Self.key(kind, slider.id)] ?? slider.start) }
        return c
    }

    /// The club's next camera: Auto, then each one, then Auto again.
    func nextShot() {
        guard let shot, let i = ClubShot.allCases.firstIndex(of: shot) else { shot = ClubShot.allCases.first; return }
        self.shot = i + 1 < ClubShot.allCases.count ? ClubShot.allCases[i + 1] : nil
    }
}

/// Covers one screen. Clicks and keys go to the controller.
private final class EffectsWindow: NSPanel {
    let surface = CAMetalLayer()
    var onKey: ((NSEvent) -> Bool)?
    var onClick: (() -> Void)?

    init(screen: NSScreen, device: MTLDevice) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Not opaque, or macOS tells covered apps they're hidden and browsers stop drawing video (see KaleidoscopeView).
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.managed, .ignoresCycle, .fullScreenAuxiliary]
        surface.device = device
        surface.pixelFormat = .bgra8Unorm
        surface.isOpaque = false
        surface.framebufferOnly = true
        surface.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        surface.contentsScale = screen.backingScaleFactor
        surface.drawableSize = CGSize(width: screen.frame.width * screen.backingScaleFactor,
                                      height: screen.frame.height * screen.backingScaleFactor)
        let view = ClickView()
        view.layer = surface
        view.wantsLayer = true
        contentView = view
        setFrame(screen.frame, display: false)
    }

    private final class ClickView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func mouseUp(with event: NSEvent) { onClick?() }
    override func rightMouseUp(with event: NSEvent) { onClick?() }
    override func keyDown(with event: NSEvent) { if onKey?(event) != true { super.keyDown(with: event) } }
    override func cancelOperation(_ sender: Any?) { EffectsController.shared.stopAll() }
}

/// Runs the effects: opens the window, feeds the stage every frame, and crossfades from one effect to the next.
/// (The kaleidoscope keeps its own window; the two fade into each other.)
final class EffectsController: ObservableObject {
    static let shared = EffectsController()

    /// The effect showing (or fading in), also while Remix picks them. Nil when none is, or the kaleidoscope's own show is on.
    @Published private(set) var current: EffectKind?
    /// Remix is on: it chooses `current`.
    @Published private(set) var mixing = false
    @Published private(set) var running = false
    /// Why the last start didn't work.
    @Published private(set) var problem: String?
    /// What's being held down on the pad (CO2, lasers, haze, hands up, the dances).
    @Published private(set) var held: Set<ClubHold> = []
    var onRunningChange: (() -> Void)?
    var onBattery = false

    private let settings = EffectsSettings.shared
    private let director = MusicDirector()
    private var stage: EffectStage?
    private var window: EffectsWindow?
    private var capture: KaleidoscopeCapture?
    private var screenID: CGDirectDisplayID = 0
    private var topBand: CGFloat = 0
    private var fade: Float = 0
    private var previous: EffectKind?
    private var mix: Float = 1
    /// Seconds this crossfade takes.
    private var crossfade: Float = 0.8
    private let mixer = RemixMixer()
    /// Remix's effects that are being got ready, or were.
    private var asked: Set<EffectKind> = []
    /// Its display is gone: hidden until it's back.
    private var waiting = false
    private var stopping = false
    private var opened: CFTimeInterval = 0
    private var captureFailures = 0
    private var retryAt: CFTimeInterval = .infinity
    private var frames = 0, skipped = 0
    private var lastLog = 0.0
    private let verbose = CommandLine.arguments.contains("--verbose")

    // Shared with the drawing queue.
    private let queue = DispatchQueue(label: "com.ia.Barbeat.effects.draw", qos: .userInteractive)
    private let lock = NSLock()
    private var busy = false
    private var owed: Float = 0             // seconds of skipped frames the next one makes up for
    private var textureCache: CVMetalTextureCache?   // (only touched on `queue`)

    private init() {
        display.onChange.append { [weak self] in self?.displaysChanged() }
    }

    private let display = DisplayOutput.shared
    /// The pad that's lit.
    var pad: EffectKind? { mixing ? .remix : current }
    private var kaleidoscope: KaleidoscopeController { .shared }

    /// Shows an effect, crossfading from whatever is showing.
    func play(_ kind: EffectKind) {
        settings.picked = kind
        problem = nil
        if kind == .kaleidoscope {
            guard !kaleidoscope.running else { return }
            kaleidoscope.start()
            if kaleidoscope.running { stop(); EffectsPadWindow.keepInFront() } else { problem = kaleidoscope.problem }
            return
        }
        guard pad != kind || stopping else { return }
        // Remix starts with what's already showing, if that's in the mix.
        let ticked = settings.plan.ticked
        let first = kind != .remix ? kind : current.flatMap { ticked.contains($0) ? $0 : nil } ?? ticked.first ?? .liquid
        let usesScreen = kind == .remix ? ticked.contains(where: \.usesScreen) : kind.usesScreen
        if usesScreen, !allowedToSeeScreen(for: kind) { return }
        if stage == nil { stage = EffectStage() }
        guard let stage, stage.prepare(first) else {
            problem = "This Mac's graphics couldn't start \(first.title)."
            return
        }
        if !running { previous = nil; mix = 1 } else if current != first { change(to: first, over: 0.8) }
        stopping = false
        mixing = kind == .remix
        mixer.reset()
        asked = []
        if first != .club { releaseAll() }
        current = first
        if !mixing, previous == nil { stage.keep([first]) }
        if window == nil { open(on: stage.device) }
        if usesScreen { startCapture() }
        if kaleidoscope.running { kaleidoscope.stop() }
        effectsLog.notice("\(kind.rawValue, privacy: .public) started")
        if verbose { print("effects: \(kind.rawValue) started") }
        if !running { running = true; onRunningChange?() }
        EffectsPadWindow.keepInFront()
    }

    /// Crossfades from what's showing.
    private func change(to next: EffectKind, over seconds: Float) {
        previous = current
        mix = 0
        crossfade = seconds
        current = next
        if next != .club { releaseAll() }
    }

    /// Fades out, then closes.
    func stop() { if running { stopping = true } }

    func stopAll() {
        stop()
        if kaleidoscope.running { kaleidoscope.stop() }
    }

    /// A pad: starts its effect, or stops it if it's the one showing.
    func toggle(_ kind: EffectKind) {
        let on = kind == .kaleidoscope ? kaleidoscope.running : pad == kind && !stopping
        if on { settings.picked = kind; stopAll() } else { play(kind) }
    }

    /// A hold button went down or came up.
    func hold(_ what: ClubHold, _ down: Bool) {
        if down, running, current == .club { held.insert(what) } else if held.contains(what) { held.remove(what) }
    }

    func releaseAll() { if !held.isEmpty { held = [] } }

    private func controls(for kind: EffectKind, _ reduceMotion: Bool) -> EffectControls {
        var c = settings.controls(for: kind, reduceMotion: reduceMotion)
        if kind == .club { c.held = held }
        return c
    }

    /// Keys while an effect or the pad is in front.
    func handleKey(_ event: NSEvent) -> Bool {
        guard !event.modifierFlags.contains(.command) else { return false }
        if event.keyCode == 53 { stopAll(); return true }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "h", "?", "/": EffectsPadWindow.toggle()
        case "c": settings.nextShot()
        case "0": stopAll()
        case let key?:
            guard let n = Int(key), n >= 1, n <= EffectKind.allCases.count else { return false }
            if !event.isARepeat { play(EffectKind.allCases[n - 1]) }
        default: return false
        }
        return true
    }

    private func allowedToSeeScreen(for kind: EffectKind) -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        let alert = NSAlert()
        alert.messageText = "Let Barbeat see your screen for \(kind.title)?"
        alert.informativeText = """
            \(kind.title) bends what's on your screen, so Barbeat needs to see it. Each frame goes straight to the graphics chip and is thrown away: nothing is recorded, saved or sent.

            Next, macOS asks you to allow Barbeat under Screen & System Audio Recording. Then start \(kind.title) again.
            """
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Not Now")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { CGRequestScreenCaptureAccess() }
        problem = "Barbeat needs Screen Recording for \(kind.title)."
        return false
    }

    private func open(on device: MTLDevice) {
        guard let screen = display.startScreen else { return }
        NSApp.windows.filter { $0.isVisible && $0.className.contains("MenuBarExtra") }.forEach { $0.orderOut(nil) }
        fade = 0
        frames = 0
        skipped = 0
        captureFailures = 0
        setWaiting(false)
        NSApp.activate(ignoringOtherApps: true)
        cover(screen, device)
        window?.makeKey()
    }

    private func setWaiting(_ on: Bool) {
        waiting = on
        if display.waiting != on { display.waiting = on }
    }

    /// Opens the window over `screen`, in place of the one that was open.
    private func cover(_ screen: NSScreen, _ device: MTLDevice) {
        let old = window
        screenID = screen.displayID
        topBand = max(OverlayWindow.menuBarHeight(on: screen) ?? 0, screen.safeAreaInsets.top.rounded(.up), NSStatusBar.system.thickness)
        let window = EffectsWindow(screen: screen, device: device)
        window.onKey = { [weak self] in self?.handleKey($0) ?? false }
        window.onClick = { [weak self] in
            guard let self, CACurrentMediaTime() - self.opened > 0.6 else { return }
            self.stopAll()
        }
        self.window = window
        opened = CACurrentMediaTime()
        window.orderFrontRegardless()
        if old?.isKeyWindow == true { window.makeKey() }
        old?.orderOut(nil)
    }

    /// Displays came or went, or another was chosen: move the show, or hide it until its display is back.
    private func displaysChanged() {
        guard running, let window, let stage else { return }
        switch display.move(from: screenID, frame: window.frame, waiting: waiting) {
        case .stay: return
        case .wait:
            guard !waiting else { return }
            effectsLog.notice("its display is gone: waiting")
            window.orderOut(nil)
            capture?.stop()
            capture = nil
            setWaiting(true)
        case .to(let screen):
            effectsLog.notice("moving to display \(screen.displayID, privacy: .public)")
            capture?.stop()
            capture = nil
            captureFailures = 0
            setWaiting(false)
            cover(screen, stage.device)
        }
        EffectsPadWindow.keepInFront()
    }

    private func startCapture() {
        guard capture == nil, let window else { return }
        let capture = KaleidoscopeCapture()
        capture.onStop = { [weak self, weak capture] error in
            guard let self, let capture, capture === self.capture else { return }
            self.capture = nil
            self.captureFailures += 1
            effectsLog.error("screen capture stopped: \(error.localizedDescription, privacy: .public)")
            if self.captureFailures > 3 {
                self.problem = "The screen capture stopped: \(error.localizedDescription)"
                self.stop()
            } else {
                self.retryAt = CACurrentMediaTime() + 0.3
            }
        }
        self.capture = capture
        capture.start(display: screenID, without: CGWindowID(window.windowNumber),
                      alsoWithout: EffectsPadWindow.windowID.map { [$0] } ?? [], topBand: topBand, frameRate: onBattery ? 30 : 60)
    }

    /// The pad opened or closed: leave the right windows out of the picture.
    func padChanged() {
        guard capture != nil else { return }
        capture?.stop()
        capture = nil
        startCapture()
    }

    /// Every frame from the render loop.
    func tick(analyzer: SpectrumAnalyzer, sound: Float, colors: FrameColors, tempo: BeatTracker, voice: Float, dt: Double) {
        guard running, let window, let stage, var current else { return }
        // Another desktop is showing, or its display is gone: rest.
        guard !waiting, window.isOnActiveSpace else {
            if stopping { finish() }
            capture?.stop()
            capture = nil
            return
        }
        let now = CACurrentMediaTime()
        let plan = settings.plan, ticked = Set(mixing ? plan.ticked : [])
        let usesScreen = current.usesScreen || (previous?.usesScreen ?? false) || ticked.contains(where: \.usesScreen)
        if usesScreen, capture == nil, retryAt == .infinity || now >= retryAt { retryAt = .infinity; startCapture() }
        if !usesScreen, capture != nil { capture?.stop(); capture = nil }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let palette = [0, 1.0 / 3, 2.0 / 3, 1].map { u -> SIMD3<Float> in
            let c = colors.gradient.color(at: CGFloat(u))
            return SIMD3(Float(c.r), Float(c.g), Float(c.b))
        }
        var music = director.update(bands: analyzer.mid, rms: sound, tempo: tempo, voice: voice, palette: palette,
                                    reduceMotion: reduceMotion, dt: dt)
        // Fades: in over half a second (once there's a screen picture, if it needs one), out over a third, across over `crossfade`.
        let pixels = usesScreen ? capture?.latest : nil
        if mixing, !stopping {
            // Get the ticked effects ready in the background, so changing to one never holds up the picture.
            asked.formIntersection(ticked)
            let wanted = ticked.subtracting(asked).filter { !stage.isReady($0) }
            asked.formUnion(wanted)
            if !wanted.isEmpty { DispatchQueue.global(qos: .userInitiated).async { wanted.forEach { _ = stage.prepare($0) } } }
            // (It keeps listening during a crossfade, but the next change waits for the end of it.)
            let next = mixer.update(music, plan: plan, current: current, ready: { [mix] in mix >= 1 && stage.isReady($0) && (!$0.usesScreen || pixels != nil) },
                                    reduceMotion: reduceMotion)
            if let next {
                change(to: next.kind, over: next.fade)
                current = next.kind
                if verbose { print("effects: remix to \(next.kind.rawValue) (\(next.trigger?.rawValue ?? "time"))") }
            }
        }
        let ready = !current.usesScreen || pixels != nil
        let d = Float(dt)
        if stopping {
            fade = max(0, fade - d * 3)
            if fade <= 0 { finish(); return }
        } else if ready || previous != nil {
            fade = min(1, fade + d * 2)
        }
        if previous != nil, ready {
            mix = min(1, mix + d / crossfade)
            if mix >= 1 {
                previous = nil
                stage.keep(ticked.union([current]))
            }
        }
        var showing: [EffectStage.Showing] = []
        let across = mix * mix * (3 - 2 * mix)
        if ready { showing.append(.init(kind: current, amount: across, controls: controls(for: current, reduceMotion))) }
        if let previous {
            showing.append(.init(kind: previous, amount: ready ? 1 - across : 1, controls: controls(for: previous, reduceMotion)))
        }

        lock.lock()
        if busy { owed += d; lock.unlock(); skipped += 1; return }
        busy = true
        music.dt = min(0.25, music.dt + owed)
        owed = 0
        lock.unlock()
        frames += 1
        let layer = window.surface, fade = self.fade
        queue.async { [self] in
            autoreleasepool {
                defer { lock.lock(); busy = false; lock.unlock() }
                guard let commands = stage.queue.makeCommandBuffer(), let drawable = layer.nextDrawable() else { return }
                stage.draw(showing, music: music, screen: pixels.flatMap { texture($0, stage.device, commands) },
                           fade: fade, target: drawable.texture, commands: commands)
                commands.present(drawable)
                commands.commit()
            }
        }
        if verbose, music.time - lastLog >= 1 {
            lastLog = music.time
            print(String(format: "effects: %@ %d frames (%d skipped), %@, beat %.1f, %.0f BPM%@, energy %.2f", current.rawValue, frames,
                         skipped, music.section.rawValue, music.beat, music.bpm, music.sure ? "" : "?", music.energy))
        }
    }

    private func texture(_ pixels: CVPixelBuffer, _ device: MTLDevice, _ commands: MTLCommandBuffer) -> MTLTexture? {
        if textureCache == nil { CVMetalTextureCacheCreate(nil, nil, device, nil, &textureCache) }
        guard let textureCache else { return nil }
        var made: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, textureCache, pixels, nil, .bgra8Unorm, CVPixelBufferGetWidth(pixels),
                                                  CVPixelBufferGetHeight(pixels), 0, &made)
        guard let made else { return nil }
        commands.addCompletedHandler { _ in withExtendedLifetime((made, pixels)) {} }
        return CVMetalTextureGetTexture(made)
    }

    private func finish() {
        releaseAll()
        capture?.stop()
        capture = nil
        window?.orderOut(nil)
        window = nil
        stage?.keep([])
        setWaiting(false)
        mixing = false
        current = nil
        previous = nil
        stopping = false
        running = false
        EffectsPadWindow.keepInFront()
        effectsLog.notice("stopped after \(self.frames, privacy: .public) frames (\(self.skipped, privacy: .public) skipped)")
        if verbose { print("effects: stopped after \(frames) frames, \(skipped) skipped") }
        onRunningChange?()
    }
}
