// Barbeat, a light show for the Mac's menu bar · @IchiroA · MIT License
import SwiftUI
import AppKit

@main
struct MenuBarEQApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        #if APP_STORE
        MenuBarExtra(isInserted: .constant(!TestHost.active)) {
            SettingsView(settings: .shared, status: .shared)
        } label: {
            MenuBarIconView(icon: .shared)
        }
        .menuBarExtraStyle(.window)
        #else
        MenuBarExtra {
            SettingsView(settings: .shared, status: .shared)
        } label: {
            MenuBarIconView(icon: .shared)
        }
        .menuBarExtraStyle(.window)
        #endif
    }
}

#if APP_STORE
/// The Debug App Store build hosts the tip jar's StoreKit tests (StoreKit only tests inside an app). Then Barbeat
/// stays idle: no menu bar icon, no listening, no windows, so it never asks for a permission.
enum TestHost {
    static let active: Bool = {
        let environment = ProcessInfo.processInfo.environment
        return environment["BARBEAT_TEST_HOST"] != nil || environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestBundlePath"] != nil || environment["XCTestSessionIdentifier"] != nil
            || NSClassFromString("XCTestCase") != nil
    }()
}
#endif

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: OverlayController?
    private var pairing: HuePairing?

    /// Quitting while Barbeat holds the lights: put them back first (at most a few seconds).
    /// Done right here on background threads: the main thread can't run other work while it's quitting.
    /// `barbeat://…` links (Shortcuts, Stream Deck, Raycast, a browser).
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { _ = LinkCommands.run(url) }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        #if APP_STORE
        if TestHost.active { return .terminateNow }
        #endif
        PulseController.restoreDisplays()
        let hub = LightHub.shared
        hub.closing = true
        guard hub.isHoldingLights else { return .terminateNow }
        hub.note("quitting: giving the lights back")
        hub.giveBackBeforeQuit(timeout: 4.5)
        return .terminateNow
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if APP_STORE
        if TestHost.active { return }
        #endif
        // `--demo` animates a built-in test signal instead of listening to system audio.
        let demo = CommandLine.arguments.contains("--demo")
        setlinebuf(stdout) // so --verbose / --snapshot output shows up immediately in log files
        if CommandLine.arguments.contains("--verbose") {
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
            print("Barbeat \(Credits.version) (build \(build)) · \(Credits.author) · \(Credits.handle)")
        }
        controller = OverlayController(settings: .shared, status: .shared, demo: demo)
        controller?.start()

        let args = CommandLine.arguments
        let testRun = demo || args.contains { $0.hasSuffix("-snapshot") || $0 == "--snapshot" || $0 == "--lights-virtual" }
            || args.contains("--update-test") || args.contains("--identify")
        #if APP_STORE
        // The App Store does the updates. The tip jar finishes tips that went through while Barbeat was closed.
        let testingUpdater = false
        if !testRun { TipJar.shared.start() }
        #else
        // Looks for a newer Barbeat on GitHub (not in test runs, unless testing the updater itself).
        if !testRun || Updater.shared.testing { Updater.shared.start() }
        let testingUpdater = Updater.shared.testing
        #endif
        // `--open-url barbeat://…` runs a link as if it were opened (to test them without LaunchServices).
        if let i = args.firstIndex(of: "--open-url"), i + 1 < args.count, let url = URL(string: args[i + 1]) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { print("open-url: \(LinkCommands.run(url) ? "done" : "not understood")") }
        }
        // `--sleep-in N` starts the lights' sleep timer for N seconds (to test it).
        if let i = args.firstIndex(of: "--sleep-in"), i + 1 < args.count, let seconds = Double(args[i + 1]) {
            LightHub.shared.startSleep(minutes: seconds / 60)
        }
        // `--scenes-import <file>` adds a scene file's scenes (keeping both on duplicates, no questions);
        // `--scenes-export <file>` saves all scenes. To test scene files without the open and save panels.
        if let i = args.firstIndex(of: "--scenes-import"), i + 1 < args.count {
            SceneFiles.importFiles([URL(fileURLWithPath: args[i + 1])], ask: false)
            print("scenes-import: \(SceneStore.shared.message?.text ?? "nothing")")
        }
        if let i = args.firstIndex(of: "--scenes-export"), i + 1 < args.count {
            do {
                try SceneFiles.data(for: SceneStore.shared.scenes).write(to: URL(fileURLWithPath: args[i + 1]))
                print("scenes-export: wrote \(SceneStore.shared.scenes.count) scenes to \(args[i + 1])")
            } catch {
                print("scenes-export: \(error.localizedDescription)")
            }
        }
        // Scenes switch on their own when an app plays or a call starts.
        if !testRun || args.contains("--scenes-auto") { SceneStore.shared.start() }
        // Once: what Barbeat does, Screen colors first, and where the settings went.
        if !testRun, !testingUpdater {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { WelcomeWindow.showIfNeeded() }
        }
        // `--settings-snapshot out.png [page]` and `--welcome-snapshot out.png` render those windows offscreen.
        if let i = args.firstIndex(of: "--settings-snapshot"), i + 1 < args.count {
            let path = args[i + 1]
            if i + 2 < args.count, let page = SettingsPage(rawValue: args[i + 2]) { SettingsRouter.shared.page = page }
            LightHub.shared.previewWanted = SettingsRouter.shared.page == .lights
            VoiceMonitor.shared.wanted = SettingsRouter.shared.page == .voice
            // `--snapshot-delay N`: wait N seconds instead of 2.5 (say, for the beat clock to lock on in demo mode).
            let delay = args.firstIndex(of: "--snapshot-delay").flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil } ?? 2.5
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                PanelSnapshot.save(SettingsWindowView(router: .shared, settings: .shared, scrolls: false), width: 820, to: path)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { NSApp.terminate(nil) }
            }
        }
        // `--kaleidoscope-controls-snapshot out.png [picture]` draws the kaleidoscope's "?" panel (with `picture` as
        // the stamp, saved as if chosen), then quits.
        if let i = args.firstIndex(of: "--kaleidoscope-controls-snapshot"), i + 1 < args.count {
            let path = args[i + 1]
            if i + 2 < args.count, !args[i + 2].hasPrefix("--") {
                if let problem = KaleidoscopeSettings.shared.useStamp(from: URL(fileURLWithPath: args[i + 2])) {
                    print("kaleidoscope controls: \(problem)")
                } else {
                    print("kaleidoscope controls: stamp saved to \(KaleidoscopeStamp.storedURL.path)")
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                // The real panel's level and size, placed on the main screen (not shown).
                if let screen = NSScreen.main {
                    let panel = KaleidoscopeControlsPanel(settings: .shared, controller: .shared)
                    panel.place(on: screen)
                    print("kaleidoscope controls: panel level \(panel.level.rawValue) (show covers at \(NSWindow.Level.statusBar.rawValue + 1)), frame \(panel.frame)")
                }
                PanelSnapshot.save(KaleidoscopeControlsView(settings: .shared, controller: .shared), width: 380, to: path)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { NSApp.terminate(nil) }
            }
        }
        if let i = args.firstIndex(of: "--icon-snapshot"), i + 1 < args.count {
            let path = args[i + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                let samples: [[Float]] = [[0.45, 0.75, 1, 0.6], [1, 0.4, 0.7, 0.2], [0.2, 0.9, 0.5, 1]]
                PanelSnapshot.save(HStack(spacing: 12) {
                    ForEach(samples.indices, id: \.self) { Image(nsImage: MenuBarIcon.draw(samples[$0])).scaleEffect(3).frame(width: 60, height: 50) }
                }.padding(10), width: nil, to: path)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { NSApp.terminate(nil) }
            }
        }
        if let i = args.firstIndex(of: "--welcome-snapshot"), i + 1 < args.count {
            let path = args[i + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                PanelSnapshot.save(WelcomeView(settings: .shared), width: 560, to: path)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { NSApp.terminate(nil) }
            }
        }
        #if APP_STORE
        // `--tipjar-snapshot out.png` renders the tip jar window offscreen (add `--tipjar-preview` for made-up prices).
        if let i = args.firstIndex(of: "--tipjar-snapshot"), i + 1 < args.count {
            let path = args[i + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                PanelSnapshot.save(TipJarView(jar: .shared).padding(20), width: 420, to: path)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { NSApp.terminate(nil) }
            }
        }
        #endif
        if let i = args.firstIndex(of: "--panel-snapshot"), i + 1 < args.count {
            let path = args[i + 1]
            let delay = args.firstIndex(of: "--snapshot-delay").flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil } ?? 1
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                PanelSnapshot.save(to: path)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { NSApp.terminate(nil) }
            }
        }
        // `--lightpad-snapshot out.png`: draws the Light Pad offscreen, then quits.
        if let i = args.firstIndex(of: "--lightpad-snapshot"), i + 1 < args.count {
            let path = args[i + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                PanelSnapshot.save(LightPadView(settings: .shared, hub: .shared), width: 532, to: path)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { NSApp.terminate(nil) }
            }
        }
        // `--effectspad-snapshot out.png [effect]`: draws the Effects Pad offscreen (as if `effect` was picked), then quits.
        if let i = args.firstIndex(of: "--effectspad-snapshot"), i + 1 < args.count {
            let path = args[i + 1]
            if i + 2 < args.count, let kind = EffectKind(rawValue: args[i + 2]) { EffectsSettings.shared.picked = kind }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                PanelSnapshot.save(EffectsPadView(effects: .shared, kaleidoscope: .shared, settings: .shared, display: .shared), width: EffectsPadView.width, to: path)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { NSApp.terminate(nil) }
            }
        }
        // `--effect-start club`: starts that effect a second after launch (to test it; Esc or a click stops it).
        if let i = args.firstIndex(of: "--effect-start"), i + 1 < args.count, let kind = EffectKind(rawValue: args[i + 1]) {
            if !kind.usesScreen || CGPreflightScreenCaptureAccess() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { EffectsController.shared.play(kind) }
            } else {
                print("effects: no Screen Recording permission for this copy, not starting")
            }
        }
        // `--lightpad-demo`: presses the Light Pad's pads on a fixed script (with --lights-log, for testing).
        if args.contains("--lightpad-demo") {
            let hub = LightHub.shared
            let script: [(Double, () -> Void)] = [
                (4, { hub.padDown(.moment(.chase)) }), (4.1, { hub.padUp(.moment(.chase)) }),        // tap
                (9, { hub.padDown(.moment(.wave)) }), (16, { hub.padUp(.moment(.wave)) }),          // hold 7 s
                (18, { hub.padDown(.flash) }), (18.1, { hub.padUp(.flash) }),
                (20, { hub.padDown(.blackout) }), (22, { hub.padUp(.blackout) }),
                (24, { hub.padDown(.glow) }), (26, { hub.padUp(.glow) }),
                (28, { hub.padDown(.moment(.ripple)) }), (28.1, { hub.padUp(.moment(.ripple)) }),
                (29, { hub.padDown(.stop) }), (29.1, { hub.padUp(.stop) }),
            ]
            for (at, action) in script { DispatchQueue.main.asyncAfter(deadline: .now() + at, execute: action) }
        }
        if let i = args.firstIndex(of: "--lights-snapshot"), i + 1 < args.count {
            let path = args[i + 1]
            LightHub.shared.previewWanted = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                PanelSnapshot.save(LightsView(settings: .shared, hub: .shared, app: .shared, scrolls: false), width: 500, to: path)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { NSApp.terminate(nil) }
            }
        }
        // `--pulse-snapshot out.png` draws the beat pulse's two glow looks over a grey screen, then quits.
        if let i = args.firstIndex(of: "--pulse-snapshot"), i + 1 < args.count {
            PulseArt.writeSnapshot(to: args[i + 1])
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
        // `--kaleidoscope-image picture.png out.png [mirrors] [mirror|crystal|tunnel]` draws the kaleidoscope of a picture
        // offscreen, then quits.
        if let i = args.firstIndex(of: "--kaleidoscope-image"), i + 2 < args.count {
            let mirrors = i + 3 < args.count ? Int(args[i + 3]) ?? 8 : 8
            let pattern = i + 4 < args.count ? KaleidoscopePattern(rawValue: args[i + 4]) ?? .crystal : .crystal
            KaleidoscopeRenderer.writeSnapshot(from: args[i + 1], to: args[i + 2], segments: mirrors, pattern: pattern)
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
        // `--kaleidoscope-start` starts the show a second after launch (to test it; Esc or a click stops it). Only
        // with Screen Recording already allowed: a test run never asks.
        if args.contains("--kaleidoscope-start") {
            if CGPreflightScreenCaptureAccess() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { KaleidoscopeController.shared.start() }
            } else {
                print("kaleidoscope: no Screen Recording permission for this copy, not starting")
            }
        }
        if let i = args.firstIndex(of: "--voice-snapshot"), i + 1 < args.count {
            let path = args[i + 1]
            VoiceMonitor.shared.wanted = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                PanelSnapshot.save(VoiceView(settings: .shared, monitor: .shared), width: 480, to: path)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { NSApp.terminate(nil) }
            }
        }
        // `--hue-pair <address>` pairs with a Hue Bridge at launch (press its button), printing the progress.
        if let i = args.firstIndex(of: "--hue-pair"), i + 1 < args.count {
            pairing = HuePairing(printing: true)
            pairing?.pair(host: args[i + 1])
        }
        // `--artnet-search` looks for Art-Net devices on the network at launch and prints what answered.
        if args.contains("--artnet-search") {
            ArtNet.findNodes { nodes, error in
                print("artnet-search: \(error ?? "\(nodes.count) answered")")
                for node in nodes { print("artnet-search: \(node)") }
            }
        }
        // `--identify [N]` asks Shazam what's playing N seconds after launch (3 by default) and prints what came back.
        // Add `--identify-catalog file.shazamcatalog` to match against a local catalog instead.
        if let i = args.firstIndex(of: "--identify") {
            let delay = i + 1 < args.count ? Double(args[i + 1]) ?? 3 : 3
            // With `--song-page` it opens the song page the way the panel's Identify button does.
            let page = args.contains("--song-page")
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                if page {
                    if args.contains("--song-stay-up") { SongPage.shared.startNowPlaying() } else { SongPage.shared.identify() }
                } else {
                    SongIdentifier.shared.identify()
                }
            }
        }
        // `--song-snapshot out.png [found|listening|notfound|failed]` draws the song page offscreen, then quits
        // (see SongPage.snapshot).
        if let i = args.firstIndex(of: "--song-snapshot"), i + 1 < args.count {
            let kind = i + 2 < args.count && !args[i + 2].hasPrefix("-") ? args[i + 2] : "found"
            SongPage.shared.snapshot(to: args[i + 1], kind: kind, waitForMatch: args.contains("--identify"))
        }
        // `--quit-after N` quits the normal way after N seconds (so the lights get put back, as on a real quit).
        if let i = args.firstIndex(of: "--quit-after"), i + 1 < args.count, let seconds = Double(args[i + 1]) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { NSApp.terminate(nil) }
        }
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            let path = args[i + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { [weak self] in
                self?.controller?.saveSnapshot(to: path)
                NSApp.terminate(nil)
            }
        }
    }
}
