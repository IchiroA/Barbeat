// Barbeat · Ichiro Ashihara (@IchiroA) · MIT License
import AppKit
import Combine
import QuartzCore
import AVFoundation
import IOKit.ps

/// Owns audio capture, analysis, the overlay windows, and the render loop.
final class OverlayController: NSObject {
    private let settings: Settings
    private let status: AudioStatus
    private let tap = AudioCapture()
    private let analyzer = SpectrumAnalyzer()
    private let sparks = SparkSystem()
    private let demo: DemoSignal?
    private let lights = LightHub.shared
    private let voice = VoiceDetector()
    private let voiceEffect = VoiceEffect()
    private let voiceSettings = VoiceSettings.shared
    private var voiceWasOn = false
    /// The beat pulse (its own switch and windows).
    private let pulse: PulseController
    private let pulseSettings = PulseSettings.shared
    /// The kaleidoscope show mode.
    private let kaleidoscope = KaleidoscopeController.shared
    /// The Effects Pad's other effects.
    private let effects = EffectsController.shared
    /// The music's tempo and a beat clock locked to it, for the beat pulse and the kaleidoscope.
    private let beatClock = BeatTracker()

    private var windows: [OverlayWindow] = []
    private var edgeWindows: [OverlayWindow] = []
    var windowsForSnapshot: [OverlayWindow] { windows }
    var edgeWindowsForSnapshot: [OverlayWindow] { edgeWindows }
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var wasAtRest = false
    private var cancellables = Set<AnyCancellable>()
    /// Each screen's menu bar height when last seen, for full-screen apps (where the menu bar hides).
    private var menuBarHeights: [CGDirectDisplayID: CGFloat] = [:]
    /// On battery the visuals draw at 30 fps instead of 60, to save power.
    private let power = PowerSource()
    /// Nothing has moved or played for a couple of seconds: the loop runs at 15 frames a second instead, and the
    /// first sound brings it straight back. (Not while the kaleidoscope shows: it redraws every frame.)
    private var resting = false
    private var restingSince: CFTimeInterval = 0
    /// The waterfall scrolls one column per 1/60 s whatever the frame rate.
    private var waterfallClock: Double = 0
    /// Keeps the lights going when the display sleeps (the display link stops then).
    private var lightsTimer: Timer?
    private var lastStep: CFTimeInterval = 0
    /// Watches for the frontmost app entering or leaving full screen.
    private var presentationObserver: NSKeyValueObservation?
    /// When the strip over a full-screen app last looked for open menus.
    private var lastMenuCheck: CFTimeInterval = 0
    /// What the menu bar's text looks like, for "Keep menu bar text readable" (checked every couple of seconds).
    private var lastTextCheck: CFTimeInterval = 0

    // For the "listening / silent" status line.
    private var loudnessWindow: Float = 0
    private var statusTimer: Double = 0
    /// `--verbose` prints the audio status to stdout every 1.5 s.
    private let verbose = CommandLine.arguments.contains("--verbose")
    /// `--source system|app:<bundle id>|device:<uid>` listens to that instead of the saved choice (for testing).
    private let sourceOverride = OverlayController.sourceArgument()

    init(settings: Settings, status: AudioStatus, demo: Bool) {
        self.settings = settings
        self.status = status
        self.demo = demo ? DemoSignal() : nil
        pulse = PulseController(app: settings)
        super.init()
        voice.demo = CommandLine.arguments.contains("--voice-demo")
    }

    func start() {
        tap.onEvent = { [weak self] event in self?.handle(event) }
        tap.onRateChange = { [verbose] rate in
            if verbose { print(String(format: "audio: samples arrive at %.0f Hz", rate)) }
            SongIdentifier.shared.rateChanged()
        }
        // "Identify song" listens to the same samples as the bars.
        SongIdentifier.shared.audio = { [weak self] in
            guard let self else { return nil }
            if let demo = self.demo { return (self.tap.ring, demo.sampleRate) }
            guard self.tap.isCapturing else { return nil }
            return (self.tap.ring, self.tap.sampleRate)
        }
        tap.source = currentSource()
        settings.$audioSource.combineLatest(settings.$sourceAppID, settings.$sourceDeviceUID)
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.tap.source = self.currentSource()
                self.updateSourceStatus()
            }.store(in: &cancellables)
        if verbose {
            print("inputs: " + HAL.inputDevices().map { "\($0.name) [\($0.id)]\($0.isBluetooth ? " bluetooth" : "")" }
                .joined(separator: ", "))
            let playing = HAL.audioProcesses().filter(\.isPlaying).map { $0.bundleID.isEmpty ? "pid \($0.pid)" : $0.bundleID }
            print("playing now: " + (playing.isEmpty ? "nothing" : playing.joined(separator: ", ")))
            let mic = AVCaptureDevice.authorizationStatus(for: .audio)
            print("microphone permission: " + [.authorized: "allowed", .denied: "denied", .restricted: "restricted"][mic, default: "not asked yet"])
            print("cameras: " + CameraList.describeAll())
            let cam = AVCaptureDevice.authorizationStatus(for: .video)
            print("camera permission: " + [.authorized: "allowed", .denied: "denied", .restricted: "restricted"][cam, default: "not asked yet"])
        }

        settings.$enabled.dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.applyRunning() }.store(in: &cancellables)
        lights.onActiveChange = { [weak self] in self?.applyRunning() }
        kaleidoscope.onRunningChange = { [weak self] in
            self?.applyRunning()
            EffectsPadWindow.keepInFront()
        }
        effects.onRunningChange = { [weak self] in self?.applyRunning() }
        settings.$allDisplays.dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildWindows() }.store(in: &cancellables)
        settings.$edgeGlow.dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildWindows() }.store(in: &cancellables)
        settings.$edgeGlowDepth.dropFirst().removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildWindows() }.store(in: &cancellables)
        settings.$edgeGlowSides.dropFirst().removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildWindows() }.store(in: &cancellables)
        settings.$showInFullScreen.dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildWindows() }.store(in: &cancellables)
        settings.$fullScreenStrip.dropFirst().removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildWindows() }.store(in: &cancellables)
        settings.$screenColors.combineLatest(settings.$audioSource, settings.$sourceAppID)
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateScreenWatching() }.store(in: &cancellables)
        settings.$pictureSource.combineLatest(settings.$cameraUID)
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateScreenWatching() }.store(in: &cancellables)
        settings.$screenBeams.dropFirst().removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateScreenCapture() }.store(in: &cancellables)
        updateScreenCapture()
        settings.$opacity.receive(on: RunLoop.main)
            .sink { [weak self] value in
                guard let self else { return }
                (self.windows + self.edgeWindows).forEach { $0.alphaValue = value }
            }.store(in: &cancellables)
        // Any setting change: repaint once, even if the bars are currently at rest.
        settings.objectWillChange.receive(on: RunLoop.main)
            .sink { [weak self] in self?.redraw() }.store(in: &cancellables)
        voiceSettings.objectWillChange.receive(on: RunLoop.main)
            .sink { [weak self] in self?.redraw() }.store(in: &cancellables)
        // The beat pulse runs on its own switch; its look and the screen choices change its windows.
        pulseSettings.$enabled.dropFirst().removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.applyRunning() }.store(in: &cancellables)
        pulseSettings.$look.combineLatest(settings.$allDisplays, settings.$showInFullScreen).dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.pulse.apply() }.store(in: &cancellables)

        power.onChange = { [weak self] in self?.applyFrameRate() }
        power.start()

        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(restartAudio),
            name: OverlayController.restartAudioNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(screensChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        // An app going into or out of full screen changes the system's presentation options.
        presentationObserver = NSApp.observe(\.currentSystemPresentationOptions) { [weak self] _, _ in
            DispatchQueue.main.async { self?.screensChanged() }
        }
        // The menu bar icon's look settles a moment after launch: first look after two seconds.
        lastTextCheck = CACurrentMediaTime()

        applyRunning()
    }

    /// Barbeat listens while the menu bar visuals or the lights are on (or the Lights window shows a preview).
    private var isListening: Bool {
        settings.enabled || lights.isActive || lights.previewWanted || pulseSettings.enabled || kaleidoscope.running
            || effects.running
    }

    /// The menu bar visuals and the lights have their own switches; audio and the render loop run for either.
    private func applyRunning() {
        if isListening {
            if demo != nil {
                status.state = .demo
            } else {
                tap.start()
            }
            startDisplayLink()
            // The lights have their own timer only while they're on (it keeps them going when the display sleeps).
            if lights.isActive { startLightsTimer() } else { stopLightsTimer() }
        } else {
            tap.stop()
            stopDisplayLink()
            stopLightsTimer()
            status.state = .off
        }
        if settings.enabled {
            rebuildWindows()
        } else {
            (windows + edgeWindows).forEach { $0.orderOut(nil) }
            windows.removeAll()
            edgeWindows.removeAll()
            updateScreenWatching()
        }
        pulse.apply()
    }

    static let restartAudioNotification = Notification.Name("MenuBarEQ.restartAudio")

    // MARK: - Audio source

    private func currentSource() -> CaptureSource {
        if let sourceOverride { return sourceOverride }
        switch settings.audioSource {
        case .system: return .system
        case .app: return .app(bundleID: settings.sourceAppID, name: settings.sourceAppName)
        case .device: return .device(uid: settings.sourceDeviceUID, name: settings.sourceDeviceName)
        }
    }

    private func handle(_ event: AudioCapture.Event) {
        updateSourceStatus()
        switch event {
        case .started: status.state = .starting
        case .stopped: status.state = .off
        case .failed(let error): status.state = .failed(error.localizedDescription)
        case .waitingForApp: status.state = .waitingForApp
        case .askingForMicrophone: status.state = .askingForMicrophone
        case .microphoneDenied: status.state = .microphoneDenied
        }
        if verbose {
            let detail: String
            if case .failed(let error) = event { detail = "failed — \(error.localizedDescription)" } else { detail = "\(event)" }
            print("audio: \(detail), source: \(tap.source)\(tap.usingFallback ? " (not connected, using system audio)" : "")")
        }
    }

    /// Tells the panel what's being listened to.
    private func updateSourceStatus() {
        switch tap.source {
        case .system:
            status.sourceKind = .system
            status.sourceName = "system audio"
            status.missingDevice = nil
        case let .app(_, name):
            status.sourceKind = .app
            status.sourceName = name
            status.missingDevice = nil
        case let .device(_, name):
            status.sourceKind = tap.usingFallback ? .system : .device
            status.sourceName = tap.usingFallback ? "system audio" : name
            status.missingDevice = tap.usingFallback ? name : nil
        }
    }

    private static func sourceArgument() -> CaptureSource? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--source"), i + 1 < args.count else { return nil }
        let value = args[i + 1]
        if value == "system" { return .system }
        if value.hasPrefix("app:") {
            let id = String(value.dropFirst(4))
            let name = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.localizedName ?? id
            return .app(bundleID: id, name: name)
        }
        if value.hasPrefix("device:") {
            let uid = String(value.dropFirst(7))
            return .device(uid: uid, name: HAL.inputDevices().first { $0.id == uid }?.name ?? uid)
        }
        return nil
    }

    /// Recreates the tap, e.g. after the user grants audio permission.
    @objc private func restartAudio() {
        guard isListening, demo == nil else { return }
        tap.stop()
        tap.start()
    }

    @objc private func screensChanged() {
        guard isListening else { return }
        // Screen geometry can settle a beat after the notification, and an app going full screen
        // is still animating then, so look again a little later.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.isListening else { return }
            self.rebuildWindows()
            self.pulse.apply()
            self.stopDisplayLink()
            self.startDisplayLink()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.settings.enabled else { return }
            self.rebuildWindows()
        }
    }

    /// What one screen gets: the strip's height (nil = no strip), how far below the screen's top the edge glow
    /// starts, and whether an app is in full screen there.
    private struct ScreenPlan {
        var strip: CGFloat?
        var glowTop: CGFloat
        var fullScreen: Bool
    }

    /// On a regular desktop the strip covers the menu bar and the glow starts below it. Over a full-screen app
    /// (where the menu bar hides) the strip is optional: it goes where the menu bar would be, at the height it had;
    /// without it the glow starts right at the top of the picture (below the black band around a notch).
    private func plan(for screen: NSScreen) -> ScreenPlan {
        // (`--pretend-full-screen` tests this layout on a regular desktop, so it ignores the real menu bar.)
        let menuBar = OverlayWindow.pretendFullScreenGap != nil ? nil : OverlayWindow.menuBarHeight(on: screen)
        let gap = OverlayWindow.coveringWindowGap(on: screen)
        // A window covering the screen with the menu bar hidden is a full-screen app. (If the menu bar still shows,
        // it's a maximized window, unless the frontmost app says it's in full screen.)
        let fullScreen = gap != nil && (menuBar == nil || NSApp.currentSystemPresentationOptions.contains(.fullScreen))
        guard fullScreen, let gap else {
            if let menuBar { menuBarHeights[screen.displayID] = menuBar }
            // No menu bar here (it hides itself): no strip, and the glow runs to the top.
            return ScreenPlan(strip: menuBar, glowTop: menuBar ?? 0, fullScreen: false)
        }
        let band = max(gap, menuBar ?? 0)
        guard settings.fullScreenStrip else { return ScreenPlan(strip: nil, glowTop: band, fullScreen: true) }
        let height = menuBarHeights[screen.displayID] ?? menuBar
            ?? max(screen.safeAreaInsets.top.rounded(.up), NSStatusBar.system.thickness)
        return ScreenPlan(strip: height, glowTop: max(height, band), fullScreen: true)
    }

    private func rebuildWindows() {
        guard settings.enabled else { return }
        let screens = settings.allDisplays ? NSScreen.screens : Array(NSScreen.screens.prefix(1))
        let plans = screens.map { (screen: $0, plan: plan(for: $0)) }
        if verbose {
            for (screen, plan) in plans {
                print("layout: display \(screen.displayID) full screen=\(plan.fullScreen) strip=\(plan.strip.map { "\($0) pt" } ?? "none") glow top=\(plan.glowTop) pt")
            }
        }
        let targets: [(screen: NSScreen, frame: NSRect, fullScreen: Bool)] = plans.compactMap { item in
            guard let height = item.plan.strip else { return nil }
            let f = item.screen.frame
            return (item.screen, NSRect(x: f.minX, y: f.maxY - height, width: f.width, height: height), item.plan.fullScreen)
        }

        while windows.count > targets.count { windows.removeLast().orderOut(nil) }
        while windows.count < targets.count { windows.append(OverlayWindow(settings: settings)) }

        for (window, (screen, frame, fullScreen)) in zip(windows, targets) {
            window.showInFullScreen(settings.showInFullScreen)
            window.overFullScreenApp = fullScreen
            window.alphaValue = settings.opacity
            window.setFrame(frame, display: false)
            window.eqView.analyzer = analyzer
            window.eqView.sparks = sparks
            window.eqView.notch = OverlayWindow.notchSpan(on: screen)
            window.orderFrontRegardless()
            if verbose {
                // Where the strip really landed, to check that its middle is the screen's middle.
                let f = window.frame, s = screen.frame
                print(String(format: "layout: strip on display %d: screen x %.1f…%.1f, window x %.1f…%.1f, middle %.1f of %.1f, notch %@, scale %.1f",
                             screen.displayID, s.minX, s.maxX, f.minX, f.maxX, f.midX - s.minX, s.width,
                             window.eqView.notch.map { String(format: "%.1f…%.1f", $0.lowerBound, $0.upperBound) } ?? "none",
                             window.backingScaleFactor))
            }
        }

        // Screen-edge glow: windows along the chosen edges of each screen (the top one just below the menu bar),
        // as deep as the setting. The side windows run between the bottom and top ones, which draw the corners
        // themselves; without a bottom or top window the sides run all the way down or up.
        var edgeFrames: [(edge: Int, frame: NSRect, run: CGFloat, outer: NSRect)] = []
        let sides = settings.edgeGlowSides
        if settings.edgeGlow {
            for (screen, plan) in plans {
                let f = screen.frame
                // At most a third of the screen, so the left and right glows never overlap.
                let thickness = min(CGFloat(settings.edgeGlowDepth), min(f.width, f.height) / 3).rounded()
                let top = f.maxY - plan.glowTop
                let sideTop = sides.contains(.top) ? top - thickness : top
                let sideBottom = sides.contains(.bottom) ? f.minY + thickness : f.minY
                let sideHeight = max(1, sideTop - sideBottom)
                // The sides' bands run on through the top corners, up to the menu bar.
                let run = top - sideBottom
                // What the neon frame and the comets run around: the screen up to the menu bar.
                let outer = NSRect(x: f.minX, y: f.minY, width: f.width, height: top - f.minY)
                if sides.contains(.left) {
                    edgeFrames.append((1, NSRect(x: f.minX, y: sideBottom, width: thickness, height: sideHeight), run, outer))
                }
                if sides.contains(.right) {
                    edgeFrames.append((2, NSRect(x: f.maxX - thickness, y: sideBottom, width: thickness, height: sideHeight), run, outer))
                }
                if sides.contains(.bottom) {
                    edgeFrames.append((3, NSRect(x: f.minX, y: f.minY, width: f.width, height: thickness), run, outer))
                }
                if sides.contains(.top) {
                    edgeFrames.append((4, NSRect(x: f.minX, y: top - thickness, width: f.width, height: thickness), run, outer))
                }
            }
        }
        // Reuse the existing windows when the layout matches (e.g. after a space switch).
        if edgeWindows.map(\.eqView.edge) != edgeFrames.map(\.edge) {
            edgeWindows.forEach { $0.orderOut(nil) }
            edgeWindows = edgeFrames.map { OverlayWindow(settings: settings, edge: $0.edge) }
        }
        for (window, target) in zip(edgeWindows, edgeFrames) {
            window.showInFullScreen(settings.showInFullScreen)
            window.alphaValue = settings.opacity
            window.setFrame(target.frame, display: false)
            window.eqView.edgeRun = target.run
            window.eqView.edgeSides = sides
            window.eqView.edgeFrame = target.outer.offsetBy(dx: -target.frame.minX, dy: -target.frame.minY)
            window.eqView.analyzer = analyzer
            window.orderFrontRegardless()
        }
        // "No visible menu bar" only when there's no strip anywhere and no full-screen app explains it.
        if targets.isEmpty, !plans.contains(where: \.plan.fullScreen), demo == nil, status.state != .off {
            status.state = .noMenuBar
        } else if status.state == .noMenuBar {
            status.state = .starting
        }
        updateScreenWatching()
        redraw()
    }

    /// Screen palette: watch the screens Barbeat draws on, or the window of the app it listens to.
    /// With only the lights on, the main screen.
    private func updateScreenWatching() {
        let on = settings.screenColors && (settings.enabled || lights.isActive)
        var displays = on ? Set((windows + edgeWindows).compactMap { $0.screen?.displayID }) : []
        if on, lights.isActive, displays.isEmpty, let main = NSScreen.screens.first?.displayID { displays.insert(main) }
        let app = settings.audioSource == .app && !settings.sourceAppID.isEmpty ? settings.sourceAppID : nil
        ScreenColors.shared.watch(displays: displays, followingApp: app, camera: PictureChoice.camera(settings: settings))
    }

    // MARK: - Render loop

    private func startDisplayLink() {
        guard displayLink == nil, let screen = NSScreen.screens.first else { return }
        let link = screen.displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
        lastTimestamp = 0
        resting = false
        restingSince = 0
        applyFrameRate()
    }

    /// 60 fps when plugged in, 30 on battery, 15 while resting. Everything that moves is timed in seconds, so only
    /// smoothness changes.
    private func applyFrameRate() {
        let range: CAFrameRateRange
        if resting {
            range = CAFrameRateRange(minimum: 10, maximum: 15, preferred: 15)
        } else if power.onBattery {
            range = CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
        } else {
            range = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        }
        displayLink?.preferredFrameRateRange = range
        if verbose { print("frame rate: \(Int(range.preferred ?? range.maximum)) fps\(resting ? " (resting)" : power.onBattery ? " (on battery)" : "")") }
        kaleidoscope.onBattery = power.onBattery
        effects.onBattery = power.onBattery
        updateScreenCapture()
    }

    /// Slows the loop down after two quiet seconds, and speeds it up the moment something moves.
    private func updateRest(atRest: Bool, now: CFTimeInterval) {
        let canRest = atRest && !kaleidoscope.running && !effects.running
        if !canRest {
            restingSince = 0
            if resting {
                resting = false
                applyFrameRate()
            }
        } else if restingSince == 0 {
            restingSince = now
        } else if !resting, now - restingSince > 2 {
            resting = true
            applyFrameRate()
        }
    }

    /// Light beams need quicker screen frames (fewer on battery).
    private func updateScreenCapture() {
        ScreenColors.shared.configure(beams: settings.screenBeams, onBattery: power.onBattery)
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    private func startLightsTimer() {
        guard lightsTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self, self.lights.isActive, CACurrentMediaTime() - self.lastStep > 0.2 else { return }
            self.advance(now: CACurrentMediaTime())
        }
        timer.tolerance = 0.01
        RunLoop.main.add(timer, forMode: .common)
        lightsTimer = timer
    }

    private func stopLightsTimer() {
        lightsTimer?.invalidate()
        lightsTimer = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        advance(now: link.timestamp)
    }

    /// Over a full-screen app the strip sits above the hidden menu bar. When the pointer goes up there (or a menu
    /// is open) the menu bar shows, and the strip drops below it so the menus stay readable.
    private func updateFullScreenStrips(now: CFTimeInterval) {
        let strips = windows.filter(\.overFullScreenApp)
        guard !strips.isEmpty else { return }
        let pointer = NSEvent.mouseLocation
        var menuOpen: Bool?
        for window in strips {
            let f = window.frame
            if pointer.x >= f.minX, pointer.x <= f.maxX, pointer.y >= f.minY - 2, pointer.y <= f.maxY + 1 {
                window.menuBarShowingUntil = now + 1.0
            } else if now < window.menuBarShowingUntil, now - lastMenuCheck > 0.25 {
                // Still showing: keep it while a menu is open (looked up a few times a second, not every frame).
                if menuOpen == nil {
                    lastMenuCheck = now
                    menuOpen = OverlayWindow.otherAppMenuIsOpen()
                }
                if menuOpen == true { window.menuBarShowingUntil = now + 0.5 }
            }
            window.menuBarShowing = now < window.menuBarShowingUntil
        }
    }

    private func advance(now: CFTimeInterval) {
        lastStep = CACurrentMediaTime()
        updateFullScreenStrips(now: lastStep)
        if lastStep - lastTextCheck > 2 {
            lastTextCheck = lastStep
            MenuBarText.update()
        }
        let dt = lastTimestamp == 0 ? 1.0 / 60 : min(0.1, max(0.001, now - lastTimestamp))
        lastTimestamp = now

        let ring = tap.ring
        let sampleRate: Double
        if let demo {
            demo.render(seconds: dt, into: ring)
            sampleRate = demo.sampleRate
        } else {
            sampleRate = tap.sampleRate
        }

        let fresh = ring.secondsSinceLastWrite < 0.3
        let style = settings.style
        // Comets ride the beat clock.
        let comets = settings.edgeGlow && settings.edgeGlowLook == .comets
        // The song page shows the tempo, spectrum, voice and loudness live.
        let songPage = SongPage.shared.wantsLive
        let stereoStrip = style.alwaysStereo || settings.layout == .stereo
        analyzer.process(
            ring: fresh ? ring : nil,
            sampleRate: sampleRate,
            dt: Float(dt),
            options: AnalyzerOptions(
                bandCount: settings.bandCount,
                sensitivityDb: Float(settings.sensitivity),
                autoLevel: settings.autoLevel,
                // VU only needs the raw left/right levels; the lights use both mid and left/right.
                mono: (!stereoStrip && style != .vu) || lights.isActive || lights.previewWanted || pulseSettings.enabled
                    || kaleidoscope.running || effects.running || comets || songPage,
                stereo: (stereoStrip && style != .vu) || settings.edgeGlow || lights.isActive || lights.previewWanted,
                scope: style == .scope,
                lowGainDb: Float(settings.lowGain),
                midGainDb: Float(settings.midGain),
                highGainDb: Float(settings.highGain)))

        sparks.update(dt: Float(dt), left: analyzer.left, right: analyzer.right,
                      spawning: style == .sparks, power: Float(settings.sparkPower))
        let history = MetalRenderer.shared?.history
        if style == .waterfall, let history, !(analyzer.isAtRest && history.isEmpty) {
            waterfallClock = min(waterfallClock + dt, 4.0 / 60)
            while waterfallClock >= 1.0 / 60 {
                history.push(analyzer)
                waterfallClock -= 1.0 / 60
            }
        }
        updateStatus(dt: dt, fresh: fresh)
        if settings.screenColors { ScreenColors.shared.advance(dt: dt) }
        updateVoice(ring: fresh ? ring : nil, sampleRate: sampleRate, dt: dt)
        MenuBarIcon.shared.update(levels: analyzer.mid.levels, playing: fresh && analyzer.rms > 0.0005, now: lastStep)
        let colors = FrameColors.current(settings: settings, display: NSScreen.screens.first?.displayID, time: CACurrentMediaTime())
        if pulseSettings.enabled || kaleidoscope.running || effects.running || comets || songPage || lights.wantsTempo {
            beatClock.update(levels: analyzer.mid.levels, playing: fresh && analyzer.rms > 0.0005, dt: dt)
            TempoMonitor.shared.update(beatClock, now: lastStep)
        }
        lights.tick(analyzer: analyzer, sound: fresh ? analyzer.rms : 0, dt: dt, colors: colors,
                    stereoLayout: stereoStrip, voice: VoiceFrame.current, voiceOn: voiceSettings.enabled || voice.demo,
                    tempo: beatClock)
        if songPage {
            SongPageStrip.feed(analyzer: analyzer, sparks: sparks)
            let voiceOn = voiceSettings.enabled || voice.demo
            SongPageLive.shared.update(levels: analyzer.mid.levels, meterLeft: analyzer.meterLeft,
                                       meterRight: analyzer.meterRight, tempo: beatClock,
                                       voice: voiceOn ? voice.presence : 0, voiceLevel: voiceOn ? voice.level : 0)
        }
        if comets {
            EdgeGlowMotion.shared.update(tempo: beatClock, loudness: max(analyzer.meterLeft, analyzer.meterRight), dt: dt)
            if verbose, Int(lastStep / 2) != Int((lastStep - dt) / 2) {
                print(String(format: "comets: tempo %.0f BPM, sure %.2f, lap %.3f",
                             beatClock.bpm, beatClock.confidence, EdgeGlowMotion.shared.progress))
            }
        }
        pulse.tick(analyzer: analyzer, sound: fresh ? analyzer.rms : 0, colors: colors, tempo: beatClock, dt: dt)
        kaleidoscope.tick(analyzer: analyzer, sound: fresh ? analyzer.rms : 0, colors: colors, tempo: beatClock, dt: dt)
        effects.tick(analyzer: analyzer, sound: fresh ? analyzer.rms : 0, colors: colors, tempo: beatClock,
                     voice: voiceSettings.enabled || voice.demo ? voice.level * voice.presence : 0, dt: dt)

        // Skip redraws while nothing is moving, to save energy. Light beams light up even when the music is quiet.
        let beams = settings.screenColors && ScreenColors.shared.beamsShowing
        let voiceShowing = VoiceFrame.current.tint > 0.002 || VoiceFrame.current.glow > 0.002
        let atRest = analyzer.isAtRest && sparks.isEmpty && (style != .waterfall || history?.isEmpty ?? true) && !beams
            && !voiceShowing
        updateRest(atRest: atRest, now: lastStep)
        if atRest && wasAtRest { return }
        wasAtRest = atRest
        redraw()
    }

    /// Voice: listens for singing (or speech) while the Voice switch is on, and works out this frame's effect.
    private func updateVoice(ring: SampleRingBuffer?, sampleRate: Double, dt: Double) {
        let on = voiceSettings.enabled || voice.demo
        defer { voiceWasOn = on }
        guard on else {
            if voiceWasOn {
                voice.stop()
                VoiceFrame.current = VoiceFrame()
                VoiceMonitor.shared.clear()
            }
            return
        }
        voice.target = voiceSettings.target
        voice.update(ring: ring, sampleRate: sampleRate, dt: Float(dt))
        VoiceFrame.current = voiceEffect.frame(from: voice, settings: voiceSettings, dt: Float(dt))
        VoiceMonitor.shared.update(voice, frame: VoiceFrame.current, now: CACurrentMediaTime())
        if verbose, Int(lastStep * 2) != Int((lastStep - dt) * 2) {
            let heard = voice.heard
            print(String(format: "voice: level %.2f raw %.2f singing %.2f speech %.2f pitch %@ tint %.2f glow %.2f",
                         voice.level, voice.raw, heard.singing, heard.speech,
                         voice.pitch.map { String(format: "%.1f", $0) } ?? "-", VoiceFrame.current.tint, VoiceFrame.current.glow))
        }
    }

    private func redraw() {
        for window in windows + edgeWindows {
            window.eqView.render()
        }
        SongPageStrip.view?.render()
    }

    private func updateStatus(dt: Double, fresh: Bool) {
        guard demo == nil, tap.isCapturing, !(windows + edgeWindows).isEmpty || lights.isActive,
              [.starting, .listening, .silent].contains(status.state) else { return }
        loudnessWindow = max(loudnessWindow, fresh ? analyzer.rms : 0)
        statusTimer += dt
        guard statusTimer >= 1.5 else { return }
        let next: AudioStatus.State = loudnessWindow > 0.0005 ? .listening : .silent
        if status.state != next { status.state = next }
        if verbose {
            print(String(format: "audio: %@ rms=%.5f rate=%.0f windows=%d source=%@", "\(next)", loudnessWindow,
                         tap.sampleRate, windows.count, "\(tap.source)"))
        }
        loudnessWindow = 0
        statusTimer = 0
    }
}

/// Whether the Mac is running on battery, with a callback when that changes.
final class PowerSource {
    private(set) var onBattery = PowerSource.isOnBattery()
    var onChange: (() -> Void)?
    private var source: CFRunLoopSource?

    func start() {
        guard source == nil else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let power = Unmanaged<PowerSource>.fromOpaque(context).takeUnretainedValue()
            let now = PowerSource.isOnBattery()
            guard now != power.onBattery else { return }
            power.onBattery = now
            power.onChange?()
        }, context)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode) }
    }

    static func isOnBattery() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return (type as String) == kIOPSBatteryPowerValue
    }
}
