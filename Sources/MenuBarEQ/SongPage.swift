// Barbeat · Ichiro Ashihara (@IchiroA) · MIT License
import AppKit
import SwiftUI
import Combine
import CoreImage

// The song page: pressing Identify Song covers the screen while Shazam listens, then shows a page about the song it
// found: the cover, title, artist, album, release date, length, writers and ISRC, links to Apple Music, the video and
// Shazam, colors from the cover, and Barbeat's own live readings (tempo, spectrum, voice, loudness).
// Esc, or a click anywhere but a button, closes it; it fades out by itself when the song ends.
// Along the bottom runs Barbeat's own strip (its style, in the cover's colors), and the cover, blurred, drifts behind it all.
// Left alone for a while, the page goes ambient, like a screen saver: the buttons and readings fade, the cover and title
// grow, and the strip gets taller; moving the mouse brings everything back.
// The layout is drawn for a 1440 x 900 point screen and scaled to the screen it opens on.

// MARK: - Live readings

/// What the page shows live. The render loop writes it every frame while the page is up; the page's animations read it.
final class SongPageLive {
    static let shared = SongPageLive()

    /// The Spectrum tile's bars.
    private(set) var tile = [Float](repeating: 0, count: 22)
    private(set) var meterLeft: Float = 0
    private(set) var meterRight: Float = 0
    private(set) var bpm: Float = 0
    /// The beat clock is sure of the beat.
    private(set) var tempoSure = false
    /// Where in the beat it is (0 on the beat), and beats counted (for the four beat dots).
    private(set) var phase: Float = 0
    private(set) var beat = 0
    /// How sure the voice detector is that a voice is there (0 while Voice is off), and how loud it is.
    private(set) var voice: Float = 0
    private(set) var voiceLevel: Float = 0

    func update(levels: [Float], meterLeft: Float, meterRight: Float, tempo: BeatTracker, voice: Float, voiceLevel: Float) {
        Self.resample(levels, into: &tile)
        self.meterLeft = meterLeft
        self.meterRight = meterRight
        if tempo.phase < phase - 0.5 { beat += 1 }
        phase = tempo.phase
        bpm = tempo.bpm
        tempoSure = tempo.confidence >= BeatTracker.sure && tempo.bpm > 0
        self.voice = voice
        self.voiceLevel = voiceLevel
    }

    /// How much the cover's glow swells: on each beat when the beat is sure, else with the loudness.
    var pulse: CGFloat {
        tempoSure ? CGFloat(exp(-phase * 4)) : CGFloat(min(1, max(meterLeft, meterRight)))
    }

    /// The loudest band in each slice.
    private static func resample(_ levels: [Float], into out: inout [Float]) {
        let n = out.count, m = levels.count
        guard m > 0 else {
            for i in 0..<n { out[i] = 0 }
            return
        }
        for i in 0..<n {
            let lo = i * m / n, hi = max(lo + 1, (i + 1) * m / n)
            var top: Float = 0
            for j in lo..<min(hi, m) { top = max(top, levels[j]) }
            out[i] = top
        }
    }
}

/// The strip along the bottom of the page: an `EQView` like the menu bar's, drawn by the render loop.
enum SongPageStrip {
    /// The strip on screen (nil while the page is closed).
    static weak var view: EQView?
    /// What it draws from: the render loop's analyzer and sparks, handed over every frame while the page is up.
    private(set) static weak var analyzer: SpectrumAnalyzer?
    private(set) static weak var sparks: SparkSystem?

    static func feed(analyzer: SpectrumAnalyzer, sparks: SparkSystem) {
        self.analyzer = analyzer
        self.sparks = sparks
        if let view, view.analyzer == nil {
            view.analyzer = analyzer
            view.sparks = sparks
        }
    }

    /// A strip of this size in these colors, drawn once offscreen (for `--song-snapshot`).
    static func picture(size: CGSize, colors: [RGB]) -> CGImage? {
        let strip = EQView(settings: .shared)
        strip.pageColors = PagePalette(colors: colors).stripColors
        strip.analyzer = analyzer
        strip.sparks = sparks
        strip.frame = CGRect(origin: .zero, size: size)
        return strip.snapshotImage()
    }
}

// MARK: - Cover, colors and history

/// The found song's cover, downloaded once, and a few vivid colors from it.
final class CoverArt: ObservableObject {
    @Published private(set) var image: NSImage?
    @Published private(set) var colors: [RGB] = CoverArt.barbeat
    /// The cover small and blurred, for the page's backdrop (scaled up, it stays smooth and costs next to nothing).
    @Published private(set) var backdrop: NSImage?
    /// The cover being shown or loaded.
    private(set) var url: URL?

    /// Barbeat's own colors, for before a cover has loaded (or a cover without colors).
    static let barbeat: [RGB] = [RGB(r: 0.133, g: 0.827, b: 0.933), RGB(r: 0.388, g: 0.4, b: 0.945),
                                 RGB(r: 0.659, g: 0.333, b: 0.969), RGB(r: 0.925, g: 0.282, b: 0.6)]

    func load(_ url: URL?) {
        guard url != self.url else { return }
        self.url = url
        image = nil
        backdrop = nil
        colors = Self.barbeat
        guard let url else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data, let image = NSImage(data: data) else { return }
            let colors = Self.colors(of: image)
            let backdrop = Self.backdrop(of: image)
            DispatchQueue.main.async {
                guard let self, self.url == url else { return }
                self.image = image
                self.backdrop = backdrop
                if let colors { self.colors = colors }
            }
        }.resume()
    }

    /// The cover at 128 x 128, blurred and a little more colorful.
    static func backdrop(of image: NSImage) -> NSImage? {
        guard let picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let side = 128
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let small = ctx.makeImage() else { return nil }
        let extent = CGRect(x: 0, y: 0, width: side, height: side)
        let blurred = CIImage(cgImage: small)
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 5)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.3])
            .cropped(to: extent)
        guard let output = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
            .createCGImage(blurred, from: extent) else { return nil }
        return NSImage(cgImage: output, size: NSSize(width: side, height: side))
    }

    /// Up to five vivid colors, darkest first (nil for a cover without color).
    static func colors(of image: NSImage) -> [RGB]? {
        guard let picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = 48, h = 48
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(picture, in: CGRect(x: 0, y: 0, width: w, height: h))
        var dominant = DominantColors()
        for i in stride(from: 0, to: pixels.count, by: 4) {
            dominant.add(r: Float(pixels[i]) / 255, g: Float(pixels[i + 1]) / 255, b: Float(pixels[i + 2]) / 255)
        }
        return dominant.colors(count: 5)
    }
}

/// The songs found since Barbeat started, newest first. Kept in memory only: nothing about them is saved.
final class SongHistory: ObservableObject {
    @Published private(set) var songs: [SongInfo] = []

    func add(_ song: SongInfo) {
        songs.removeAll { $0.title == song.title && $0.artist == song.artist }
        songs.insert(song, at: 0)
        if songs.count > 9 { songs.removeLast(songs.count - 9) }
    }

    /// For `--song-snapshot`.
    func pretend(_ list: [SongInfo]) { songs = list }
}

// MARK: - The page's window

final class SongPage: NSObject, ObservableObject {
    static let shared = SongPage()

    let cover = CoverArt()
    let history = SongHistory()
    private let identifier = SongIdentifier.shared
    private var window: SongPageWindow?
    private var watching: AnyCancellable?
    private var timer: Timer?
    @Published private(set) var isShowing = false
    /// Now Playing: the page stays up and identifies each new song by itself, until it's closed.
    @Published private(set) var staysUp = false
    /// The lyrics show instead of the details (kept from song to song).
    @Published var showLyrics = false
    /// The last song found: shown while Now Playing checks again, and while that song still plays after a miss.
    @Published private(set) var lastFound: SongInfo?
    /// Now Playing is checking again in the background; the page keeps showing the last song meanwhile.
    @Published private(set) var checking = false
    /// When Now Playing checks again (it also checks when the song ends and when music comes back after a pause).
    private var nextCheck: Date?
    /// Since when it has been quiet (nil while there's sound).
    private var quietSince: Date?
    /// Drawing a `--song-snapshot`: the live readings are wanted though no window is up.
    private var snapshotting = false
    /// The strip drawn offscreen for a snapshot (the Metal view itself doesn't show in a SwiftUI render).
    private(set) var stripSnapshot: CGImage?
    /// Ambient mode: after a while with no mouse or keyboard, the song's page drops its buttons and readings and
    /// shows the cover, title and strip large, like a screen saver. Any input brings the page back.
    @Published private(set) var ambient = false
    /// When the page last came out of ambient mode (the click that wakes it doesn't close it).
    private var wokeAt: CFTimeInterval = 0
    private var shownAt = Date()
    private var inputMonitors: [Any] = []
    /// How long without input before the page goes ambient. `--song-ambient-after N` changes it, for testing.
    static let ambientAfter: TimeInterval = {
        let args = CommandLine.arguments
        return args.firstIndex(of: "--song-ambient-after").flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil } ?? 30
    }()
    /// The render loop fills `SongPageLive` (and runs the beat clock) while this is true.
    var wantsLive: Bool { isShowing || snapshotting }
    private let verbose = CommandLine.arguments.contains("--verbose") || CommandLine.arguments.contains("--identify")

    /// How often Now Playing makes sure the song is still the same (catches skips, and keeps the lyrics in time).
    /// `--song-recheck N` changes it, for testing.
    static let recheckInterval: TimeInterval = {
        let args = CommandLine.arguments
        return args.firstIndex(of: "--song-recheck").flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil } ?? 45
    }()
    /// After a miss, how soon Now Playing tries again.
    static let retryInterval: TimeInterval = 20

    private override init() {
        super.init()
        watching = identifier.$state.receive(on: RunLoop.main).sink { [weak self] state in self?.stateChanged(state) }
    }

    /// Identify Song: covers the screen, listens, shows the song, and fades out when it ends.
    func identify() {
        identifier.identify()
        show()
    }

    /// Now Playing: covers the screen and keeps following what plays until it's closed.
    func startNowPlaying() {
        staysUp = true
        checking = false
        nextCheck = nil
        if !identifier.isListening { identifier.identify() }
        show()
    }

    /// The page's Stay up switch.
    func setStaysUp(_ on: Bool) {
        staysUp = on
        nextCheck = on ? Date().addingTimeInterval(Self.recheckInterval) : nil
    }

    /// What the page shows for the lookup's state.
    enum Display {
        case song(SongInfo, checking: Bool)
        case listening(since: Date)
        /// Now Playing between songs.
        case waiting
        case problem(icon: String, title: String, message: String)
        case nothing
    }

    func display(for state: SongIdentifier.State) -> Display {
        switch state {
        case .found(let song):
            return .song(song, checking: false)
        case .listening(let since):
            if checking, let last = lastFound { return .song(last, checking: true) }
            return .listening(since: since)
        case .notFound(let silent):
            if staysUp { return holdOrWait() }
            return silent
                ? .problem(icon: "speaker.slash", title: "Nothing was playing",
                           message: "Barbeat heard only silence. Play something and try again.")
                : .problem(icon: "questionmark.circle", title: "No match",
                           message: "Shazam didn't recognize this one. Studio recordings work best; live recordings often aren't in its catalog.")
        case .failed(let message):
            if staysUp { return holdOrWait() }
            return .problem(icon: "exclamationmark.triangle", title: "Couldn't identify", message: message)
        case .idle:
            return .nothing
        }
    }

    /// The page's colors: the shown song's cover colors; Barbeat's own while listening or before the cover has loaded.
    var colors: [RGB] {
        if case .song(let song, _) = display(for: identifier.state), cover.url == song.artworkURL { return cover.colors }
        return CoverArt.barbeat
    }

    /// The song's page is in ambient mode (the other pages are already quiet, so they never are).
    var showsAmbient: Bool {
        guard ambient, case .song = display(for: identifier.state) else { return false }
        return true
    }

    /// Now Playing after a miss: the last song while it should still be playing, else waiting for the next one.
    private func holdOrWait() -> Display {
        if let last = lastFound, !Self.hasEnded(last) { return .song(last, checking: false) }
        return .waiting
    }

    private static func hasEnded(_ song: SongInfo) -> Bool {
        song.duration.map { song.position > $0 + 2 } ?? false
    }

    /// Shows the page on the screen the pointer is on (the last song, or whatever the lookup is doing).
    func show() {
        // Snapshot runs draw offscreen instead.
        guard !CommandLine.arguments.contains(where: { $0.hasSuffix("-snapshot") }) else { return }
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) })
                ?? NSScreen.main ?? NSScreen.screens.first else { return }
        // Close the menu bar panel, so the click that closes it doesn't close the page.
        NSApp.windows.filter { $0.isVisible && $0.className.contains("MenuBarExtra") }.forEach { $0.orderOut(nil) }

        let window = SongPageWindow(screen: screen)
        window.onClose = { [weak self] in self?.close() }
        let view = SongPageView(identifier: identifier, cover: cover, history: history, page: self,
                                onClose: { [weak self] in self?.close() },
                                onBackgroundTap: { [weak self, weak window] in
                                    guard let self, window?.takesClicks ?? false else { return }
                                    // A click on the ambient page (or the one that just woke it) only wakes it.
                                    if self.ambient || CACurrentMediaTime() - self.wokeAt < 0.8 { self.wake() } else { self.close() }
                                })
        window.contentView = NSHostingView(rootView: view)
        window.alphaValue = 0
        self.window = window
        isShowing = true
        ambient = false
        shownAt = Date()
        watchInput()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            window.animator().alphaValue = 1
        }
        startTimer()
    }

    /// Fades the page out (and ends Now Playing). Closing it while it listens stops the lookup.
    func close() {
        guard isShowing, let window else { return }
        isShowing = false
        staysUp = false
        checking = false
        nextCheck = nil
        quietSince = nil
        timer?.invalidate()
        timer = nil
        stopWatchingInput()
        if identifier.isListening { identifier.cancel() }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.3
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            window.orderOut(nil)
            if self?.window === window {
                self?.window = nil
                self?.ambient = false
            }
        })
    }

    // MARK: Ambient mode

    /// Mouse and keyboard on the page (and mouse moves anywhere) wake it from ambient mode right away.
    private func watchInput() {
        guard inputMonitors.isEmpty else { return }
        let local: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .rightMouseDown, .leftMouseDragged, .scrollWheel, .keyDown]
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: local, handler: { [weak self] event in
            self?.wake()
            return event
        }) { inputMonitors.append(monitor) }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .scrollWheel], handler: { [weak self] _ in
            self?.wake()
        }) { inputMonitors.append(monitor) }
    }

    private func stopWatchingInput() {
        inputMonitors.forEach(NSEvent.removeMonitor)
        inputMonitors = []
    }

    /// Brings the buttons and readings back.
    func wake() {
        guard ambient else { return }
        wokeAt = CACurrentMediaTime()
        if verbose { print("song page: awake") }
        withAnimation(.easeOut(duration: 0.45)) { ambient = false }
    }

    /// Seconds since the last mouse or keyboard input anywhere.
    private static var idleSeconds: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    /// Called every second: the song's page goes ambient once nobody has touched anything for `ambientAfter`.
    private func checkAmbient(now: Date) {
        guard !ambient, case .song = display(for: identifier.state), now.timeIntervalSince(shownAt) >= Self.ambientAfter,
              Self.idleSeconds >= Self.ambientAfter else { return }
        if verbose { print("song page: ambient") }
        withAnimation(.easeInOut(duration: 1.4)) { ambient = true }
        NSCursor.setHiddenUntilMouseMoves(true)
    }

    private func stateChanged(_ state: SongIdentifier.State) {
        switch state {
        case .found(let song):
            history.add(song)
            cover.load(song.artworkURL)
            lastFound = song
            checking = false
            nextCheck = Date().addingTimeInterval(Self.recheckInterval)
            #if !APP_STORE
            if showLyrics { LyricsStore.shared.load(song) }
            #endif
        case .notFound, .failed:
            checking = false
            nextCheck = Date().addingTimeInterval(Self.retryInterval)
        case .idle:
            close()   // cancelled
        case .listening:
            break
        }
    }

    /// Once a second while the page is up: a single look fades out when the song ends; Now Playing checks again when
    /// the song ends, every `recheckInterval`, after a miss, and when music comes back after a pause.
    private func startTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        let now = Date()
        checkAmbient(now: now)
        let live = SongPageLive.shared
        let sound = max(live.meterLeft, live.meterRight) > 0.04
        if sound {
            if staysUp, let quiet = quietSince, now.timeIntervalSince(quiet) >= 3 {
                quietSince = nil
                return recheck(because: "the music came back")
            }
            quietSince = nil
        } else if quietSince == nil {
            quietSince = now
        }
        let due = nextCheck.map { now >= $0 } ?? false
        switch identifier.state {
        case .found(let song):
            if !staysUp {
                if Self.hasEnded(song) { close() }
            } else if sound, Self.hasEnded(song) {
                recheck(because: "the song ended")
            } else if sound, due {
                recheck(because: "time for a check")
            }
        case .notFound, .failed:
            if staysUp, sound, due { recheck(because: "trying again") }
        case .listening, .idle:
            break
        }
    }

    /// Now Playing asks Shazam again, in the background.
    private func recheck(because reason: String) {
        guard staysUp, !identifier.isListening else { return }
        checking = lastFound != nil
        nextCheck = nil
        if verbose { print("song page: checking again (\(reason))") }
        identifier.identify()
    }

    // MARK: Snapshots

    /// `--song-snapshot out.png [found|listening|notfound|failed|waiting]` (`--song-stay-up` for Now Playing) draws the page offscreen (1440 x 900, or
    /// `--song-size WxH`) with a made-up song (`--song-art picture` for its cover), then quits. With `--identify` it
    /// waits for the real lookup (`--demo-file song` feeds one in) and draws what came back.
    func snapshot(to path: String, kind: String, waitForMatch: Bool) {
        snapshotting = true
        let args = CommandLine.arguments
        showLyrics = args.contains("--song-lyrics")
        staysUp = args.contains("--song-stay-up") || kind == "waiting"
        ambient = args.contains("--song-ambient")
        let delay = args.firstIndex(of: "--snapshot-delay").flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil } ?? 3
        if waitForMatch {
            var waited = 0.0
            func check() {
                switch identifier.state {
                case .found, .notFound, .failed:
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self.render(to: path) }
                default:
                    waited += 0.5
                    if waited > 60 {
                        render(to: path)
                    } else {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { check() }
                    }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { check() }
            return
        }
        let art = args.firstIndex(of: "--song-art").flatMap { $0 + 1 < args.count ? URL(fileURLWithPath: args[$0 + 1]) : nil }
        let now = Date()
        func sample(_ title: String, _ artist: String, minutesAgo: Double, art: URL? = nil) -> SongInfo {
            SongInfo(title: title, artist: artist, album: nil, genres: [], artworkURL: art, appleMusicURL: nil, webURL: nil,
                     isrc: nil, shazamID: nil, explicit: false, matchOffset: 30,
                     matchedAt: now.addingTimeInterval(-minutesAgo * 60), secondsToMatch: 3, secondsHeard: 3)
        }
        switch kind {
        case "listening":
            identifier.pretend(.listening(since: now.addingTimeInterval(-7)))
        case "notfound":
            identifier.pretend(.notFound(silent: false))
        case "failed":
            identifier.pretend(.failed("Barbeat isn't listening to anything right now."))
        case "waiting":
            identifier.pretend(.notFound(silent: false))
        default:
            var song = sample("Paper Satellites", "Lumen Drift", minutesAgo: 0.1, art: art)
            song.album = "Static Bloom"
            song.genres = ["Electronic", "Synth-pop"]
            song.appleMusicURL = URL(string: "https://music.apple.com/")
            song.webURL = URL(string: "https://www.shazam.com/")
            song.videoURL = URL(string: "https://music.apple.com/")
            song.isrc = "USLMN2504117"
            song.matchOffset = 65
            song.secondsToMatch = 2.8
            song.releaseDate = DateComponents(calendar: .current, year: 2025, month: 3, day: 14).date
            song.duration = 228
            song.composer = "L. Drift, R. Okafor"
            identifier.pretend(.found(song))
            history.pretend([song, sample("Velvet Reruns", "Harbor Kids", minutesAgo: 12),
                             sample("Low Orbit Lullaby", "Juno Kestrel", minutesAgo: 33),
                             sample("Glasshouse Weather", "The Quiet Arcs", minutesAgo: 61),
                             sample("Tin Roof Static", "Mara Ellison", minutesAgo: 78)])
            cover.load(art)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self.render(to: path) }
    }

    private func render(to path: String) {
        MainActor.assumeIsolated {
            let args = CommandLine.arguments
            var size = CGSize(width: 1440, height: 900)
            if let i = args.firstIndex(of: "--song-size"), i + 1 < args.count {
                let parts = args[i + 1].split(separator: "x").compactMap { Double($0) }
                if parts.count == 2 { size = CGSize(width: parts[0], height: parts[1]) }
            }
            let s = min(size.width / 1440, size.height / 900)
            stripSnapshot = SongPageStrip.picture(
                size: CGSize(width: size.width - SongPageView.stripInset * 2 * s,
                             height: SongPageView.stripHeight(ambient: showsAmbient) * s),
                colors: colors)
            let view = SongPageView(identifier: identifier, cover: cover, history: history, page: self,
                                    onClose: {}, onBackgroundTap: {})
                .frame(width: size.width, height: size.height)
            let renderer = ImageRenderer(content: view)
            renderer.scale = args.firstIndex(of: "--snapshot-scale")
                .flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil }.map { CGFloat($0) } ?? 1
            if let image = renderer.cgImage, PNGFile.write(image, to: path) {
                print("song snapshot: wrote \(path) (\(Int(size.width))×\(Int(size.height)) pt)")
            } else {
                print("song snapshot: couldn't draw the page")
            }
            NSApp.terminate(nil)
        }
    }
}

/// Covers one whole screen, menu bar included, above everything. Esc closes it.
private final class SongPageWindow: NSPanel {
    var onClose: (() -> Void)?
    /// Clicks right after opening don't count (the click that opened it, or closing the panel).
    private let opened = CACurrentMediaTime()
    var takesClicks: Bool { CACurrentMediaTime() - opened > 0.6 }

    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        // Opens on the desktop in use, also over an app in full screen.
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        appearance = NSAppearance(named: .darkAqua)
        // Mouse moves wake the page from ambient mode.
        acceptsMouseMovedEvents = true
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onClose?() } else { super.keyDown(with: event) }   // Esc
    }

    override func cancelOperation(_ sender: Any?) { onClose?() }
}

// MARK: - Look

private enum PageColors {
    static let background = Color(red: 7 / 255, green: 7 / 255, blue: 12 / 255)
    static let surface = Color(red: 16 / 255, green: 16 / 255, blue: 26 / 255).opacity(0.8)
    static let raised = Color(red: 16 / 255, green: 16 / 255, blue: 26 / 255)
    static let line = Color(red: 38 / 255, green: 38 / 255, blue: 56 / 255)
    static let text = Color(red: 236 / 255, green: 236 / 255, blue: 244 / 255)
    static let muted = Color(red: 163 / 255, green: 164 / 255, blue: 184 / 255)
    static let label = Color(red: 141 / 255, green: 142 / 255, blue: 166 / 255)
    static let onColor = Color(red: 10 / 255, green: 10 / 255, blue: 18 / 255)
}

/// The page's colors, from the cover (or Barbeat's own).
private struct PagePalette {
    let colors: [RGB]

    func at(_ t: CGFloat) -> Color { GradientMath.sample(GradientMath.evenlySpaced(colors), at: t).color }
    var gradient: LinearGradient { LinearGradient(colors: colors.map(\.color), startPoint: .leading, endPoint: .trailing) }
    /// The brightest color, lifted if needed so it reads as text on the dark page.
    var accent: Color {
        let best = colors.max { $0.luminance < $1.luminance } ?? RGB(r: 0.13, g: 0.83, b: 0.93)
        return (best.luminance < 0.45 ? best.mixed(with: .white, 0.35) : best).color
    }
    /// Chips and main buttons: the middle color, with black or white text, whichever reads better on it.
    var primary: PrimaryStyle {
        let fill = colors[colors.count / 2]
        func linear(_ c: CGFloat) -> CGFloat { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let luminance = 0.2126 * linear(fill.r) + 0.7152 * linear(fill.g) + 0.0722 * linear(fill.b)
        // Black text needs the fill at 0.2 or above for 5:1; below that white reads better.
        return PrimaryStyle(fill: fill.color, text: luminance >= 0.2 ? PageColors.onColor : .white)
    }
    /// The strip's colors: the cover's, darkest (bass) to brightest, across the frequencies.
    var stripColors: ResolvedGradient { ResolvedGradient(stops: GradientMath.evenlySpaced(colors), axis: .horizontal) }
    var glow: Color { colors[colors.count / 2].color.opacity(0.34) }
    var glowStrong: Color { colors[colors.count / 2].color.opacity(0.75) }
    var frame: Color { colors[min(1, colors.count - 1)].color.opacity(0.55) }
}

private struct PrimaryStyle {
    let fill: Color
    let text: Color
}

private struct PageScaleKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }

private extension EnvironmentValues {
    /// Screen points per design point (the layout is drawn for 1440 x 900).
    var pageScale: CGFloat {
        get { self[PageScaleKey.self] }
        set { self[PageScaleKey.self] = newValue }
    }
}

private func clock(_ seconds: TimeInterval) -> String {
    let total = max(0, Int(seconds.rounded(.down)))
    return "\(total / 60):" + String(format: "%02d", total % 60)
}

// MARK: - The page

struct SongPageView: View {
    @ObservedObject var identifier: SongIdentifier
    @ObservedObject var cover: CoverArt
    @ObservedObject var history: SongHistory
    @ObservedObject var page: SongPage
    let onClose: () -> Void
    let onBackgroundTap: () -> Void

    /// The strip's height in design points: low under the page, tall when it's ambient.
    static func stripHeight(ambient: Bool) -> CGFloat { ambient ? 250 : 104 }
    /// The strip's distance from the screen's sides and bottom.
    static let stripInset: CGFloat = 24

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width / 1440, geo.size.height / 900)
            let palette = PagePalette(colors: page.colors)
            let ambient = page.showsAmbient
            ZStack {
                PageColors.background
                if let backdrop {
                    Backdrop(image: backdrop)
                        .transition(.opacity)
                } else {
                    Ellipse()
                        .fill(palette.glow)
                        .frame(width: geo.size.width * 0.7, height: geo.size.height * 0.9)
                        .blur(radius: 140 * s)
                        .position(x: geo.size.width * 0.25, y: geo.size.height * 0.25)
                        .transition(.opacity)
                }
                RoundedRectangle(cornerRadius: 20 * s)
                    .strokeBorder(palette.frame, lineWidth: 1)
                    .shadow(color: palette.glow, radius: 18 * s)
                    .padding(10 * s)
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    PageStripView(palette: palette, snapshot: page.stripSnapshot)
                        .frame(height: Self.stripHeight(ambient: ambient) * s)
                        .padding(.horizontal, Self.stripInset * s)
                        .padding(.bottom, 14 * s)
                        .opacity(ambient ? 1 : 0.85)
                }
                content(palette: palette)
                    .frame(width: 1440 * s, height: 900 * s)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
            .animation(.easeInOut(duration: 1.2), value: backdrop)
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .onTapGesture(perform: onBackgroundTap)
            .environment(\.pageScale, s)
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(PageColors.text)
        .ignoresSafeArea()
    }

    /// The shown song's blurred cover (nil while listening, or before the cover has loaded).
    private var backdrop: NSImage? {
        if case .song(let song, _) = page.display(for: identifier.state), cover.url == song.artworkURL { return cover.backdrop }
        return nil
    }

    @ViewBuilder private func content(palette: PagePalette) -> some View {
        switch page.display(for: identifier.state) {
        case .song(let song, let checking):
            // The same song found again (Now Playing's checks) keeps its page; a new one gets a fresh page.
            if page.ambient {
                AmbientPage(song: song, cover: cover, page: page, palette: palette)
                    .id([song.title, song.artist ?? ""])
                    .transition(.opacity)
            } else {
                FoundPage(song: song, checking: checking, cover: cover, history: history, identifier: identifier, page: page,
                          palette: palette, onClose: onClose)
                    .id([song.title, song.artist ?? ""])
                    .transition(.opacity)
            }
        case .listening(let since):
            ListeningPage(since: since, waiting: false, nowPlaying: page.staysUp, palette: palette,
                          onCancel: { identifier.cancel() })
        case .waiting:
            ListeningPage(since: Date(), waiting: true, nowPlaying: true, palette: palette, onCancel: onClose)
        case .problem(let icon, let title, let message):
            ProblemPage(icon: icon, title: title, message: message, palette: palette,
                        onRetry: { identifier.identify() }, onClose: onClose)
        case .nothing:
            Color.clear
        }
    }
}

// MARK: Song found

private struct FoundPage: View {
    let song: SongInfo
    /// Now Playing is checking again in the background.
    let checking: Bool
    @ObservedObject var cover: CoverArt
    @ObservedObject var history: SongHistory
    let identifier: SongIdentifier
    @ObservedObject var page: SongPage
    let palette: PagePalette
    let onClose: () -> Void
    @Environment(\.pageScale) private var s
    @State private var copied = false
    /// The right side shows the lyrics instead of the details.
    private var showLyrics: Bool { page.showLyrics }
    #if !APP_STORE
    @ObservedObject private var lyrics = LyricsStore.shared
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.bottom, 26 * s)
            HStack(alignment: .top, spacing: 48 * s) {
                VStack(alignment: .leading, spacing: 22 * s) {
                    CoverView(image: coverImage, palette: palette, label: coverLabel)
                    SongProgress(song: song, palette: palette)
                    CoverColors(palette: palette, available: coverImage != nil)
                }
                .frame(width: 360 * s, alignment: .leading)
                Group {
                    #if !APP_STORE
                    if showLyrics { lyricsSide } else { details }
                    #else
                    details
                    #endif
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer(minLength: 20 * s)
            footer
        }
        .padding(.top, 30 * s)
        .padding(.horizontal, 40 * s)
        .padding(.bottom, 120 * s)
        #if !APP_STORE
        .onAppear { if page.showLyrics { lyrics.load(song) } }
        #endif
    }

    private var coverImage: NSImage? { cover.url == song.artworkURL ? cover.image : nil }
    private var coverLabel: String { "Cover of " + (song.album ?? song.title) + (song.artist.map { " by \($0)" } ?? "") }

    private var header: some View {
        HStack(spacing: 14 * s) {
            BarbeatMark().frame(width: 26 * s, height: 26 * s)
            Text("Now playing").font(.system(size: 17 * s, weight: .bold))
            if checking {
                Label("Checking what's playing…", systemImage: "waveform")
                    .font(.system(size: 13 * s, weight: .semibold))
                    .foregroundStyle(PageColors.muted)
                    .padding(.horizontal, 11 * s)
                    .padding(.vertical, 4 * s)
                    .overlay(Capsule().strokeBorder(PageColors.line, lineWidth: 1))
            } else {
                Text(String(format: "Identified in %.1f s", song.secondsToMatch))
                    .font(.system(size: 13 * s, weight: .semibold))
                    .foregroundStyle(palette.primary.text)
                    .padding(.horizontal, 11 * s)
                    .padding(.vertical, 4 * s)
                    .background(Capsule().fill(palette.primary.fill))
            }
            Text("Heard from \(AudioStatus.shared.sourceName)")
                .font(.system(size: 14 * s))
                .foregroundStyle(PageColors.muted)
                .lineLimit(1)
            Spacer(minLength: 16 * s)
            PageButton(page.staysUp ? "Staying up" : "Stay up", icon: page.staysUp ? "pin.fill" : "pin", height: 44) {
                page.setStaysUp(!page.staysUp)
            }
            .help(page.staysUp ? "Lets the page fade out when the song ends"
                               : "Keeps this page up and follows each new song, like a visualizer")
            PageButton("Identify again", icon: "arrow.clockwise", height: 44) { identifier.identify() }
            PageIconButton(icon: "xmark", label: "Close", action: onClose)
        }
    }

    private var titleSize: CGFloat { Self.titleSize(for: song) }

    static func titleSize(for song: SongInfo) -> CGFloat {
        switch song.title.count {
        case ..<17: return 80
        case ..<27: return 66
        case ..<41: return 54
        default: return 46
        }
    }

    /// Release dates are days, given as midnight UTC: read them in UTC so they don't move a day back or forward.
    private static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }

    private var albumLine: String { Self.albumLine(for: song) }

    static func albumLine(for song: SongInfo) -> String {
        let year = song.releaseDate.map { String(utc.component(.year, from: $0)) }
        return [song.album, year].compactMap { $0 }.joined(separator: " · ")
    }

    /// Up to three genres, without Shazam's catch-all "Music".
    private var genres: [String] {
        Array(song.genres.filter { $0.caseInsensitiveCompare("Music") != .orderedSame }.prefix(3))
    }

    private var facts: [(label: String, value: String)] {
        var list: [(String, String)] = []
        if let date = song.releaseDate {
            var style = Date.FormatStyle(date: .long, time: .omitted)
            style.timeZone = Self.utc.timeZone
            list.append(("Released", date.formatted(style)))
        }
        if let duration = song.duration, duration > 0 { list.append(("Length", clock(duration))) }
        if let composer = song.composer, !composer.isEmpty { list.append(("Written by", composer)) }
        if let isrc = song.isrc { list.append(("ISRC", isrc)) }
        return list
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 24 * s) {
            VStack(alignment: .leading, spacing: 10 * s) {
                if !genres.isEmpty || song.explicit {
                    HStack(spacing: 8 * s) {
                        ForEach(genres, id: \.self) { Chip(text: $0) }
                        if song.explicit { Chip(text: "Explicit") }
                    }
                }
                Text(song.title)
                    .font(.system(size: titleSize * s, weight: .heavy))
                    .tracking(-0.025 * titleSize * s)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let artist = song.artist {
                    Text(artist)
                        .font(.system(size: 30 * s, weight: .medium))
                        .foregroundStyle(palette.accent)
                        .lineLimit(1)
                }
                if !albumLine.isEmpty {
                    Text(albumLine)
                        .font(.system(size: 18 * s))
                        .foregroundStyle(PageColors.muted)
                        .lineLimit(1)
                }
            }
            if !facts.isEmpty {
                HStack(spacing: 12 * s) {
                    ForEach(facts, id: \.label) { FactBox(label: $0.label, value: $0.value) }
                }
            }
            actions
            VStack(alignment: .leading, spacing: 12 * s) {
                SectionLabel(text: "Live from Barbeat")
                HStack(spacing: 12 * s) {
                    TempoTile(palette: palette)
                    Tile(title: "Spectrum") {
                        LiveBars(palette: palette, gap: 3 * s, corner: 2 * s)
                            .frame(height: 64 * s)
                    }
                    if VoiceSettings.shared.enabled { VoiceTile(palette: palette) }
                    LoudnessTile(palette: palette)
                }
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 10 * s) {
            if let url = song.appleMusicURL {
                PageButton("Open in Apple Music", icon: "music.note", primary: palette.primary) { open(url) }
            }
            if let url = song.videoURL {
                PageButton("Watch the video", icon: "play.rectangle") { open(url) }
            }
            #if !APP_STORE
            PageButton(showLyrics ? "Details" : "Lyrics", icon: showLyrics ? "info.circle" : "text.quote") {
                if !showLyrics { lyrics.load(song) }
                withAnimation(.easeInOut(duration: 0.25)) { page.showLyrics.toggle() }
            }
            .help(showLyrics ? "Back to the song's details" : "Shows the lyrics here, in time with the song (from LRCLIB)")
            #endif
            if let link = song.appleMusicURL ?? song.webURL {
                PageButton(copied ? "Copied" : "Copy link", icon: copied ? "checkmark" : "link") { copy(link) }
            }
            if let url = song.webURL {
                PageButton("Shazam page", icon: "arrow.up.right.square") { open(url) }
            }
        }
    }

    #if !APP_STORE
    /// The right side while the lyrics show: the song in short, the buttons, then the lyrics.
    private var lyricsSide: some View {
        VStack(alignment: .leading, spacing: 20 * s) {
            VStack(alignment: .leading, spacing: 6 * s) {
                Text(song.title)
                    .font(.system(size: 40 * s, weight: .heavy))
                    .tracking(-1 * s)
                    .lineLimit(1)
                Text([song.artist, song.album].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 20 * s, weight: .medium))
                    .foregroundStyle(palette.accent)
                    .lineLimit(1)
            }
            actions
            LyricsPanel(song: song, state: lyrics.state(for: song), palette: palette)
                .frame(height: 430 * s)
        }
    }
    #endif

    /// "Found earlier" makes room for the lyrics.
    private var showsEarlier: Bool { !earlier.isEmpty && !showLyrics }

    private var earlier: [SongInfo] {
        Array(history.songs.filter { !($0.title == song.title && $0.artist == song.artist) }.prefix(4))
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 12 * s) {
            HStack(alignment: .firstTextBaseline) {
                if showsEarlier { SectionLabel(text: "Found earlier") }
                Spacer()
                Text(page.staysUp ? "Esc or a click closes this · it follows each new song"
                     : song.duration == nil ? "Esc or a click closes this"
                     : "Esc or a click closes this · it fades out when the song ends")
                    .font(.system(size: 13 * s))
                    .foregroundStyle(PageColors.label)
            }
            if showsEarlier {
                HStack(spacing: 12 * s) {
                    ForEach(earlier, id: \.matchedAt) { HistoryCard(song: $0) }
                }
            }
        }
    }

    /// Opens a link in its app, and steps aside so it shows.
    private func open(_ url: URL) {
        NSWorkspace.shared.open(url)
        onClose()
    }

    private func copy(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
        copied = true
    }
}

private struct CoverView: View {
    let image: NSImage?
    let palette: PagePalette
    let label: String
    /// Its side in design points.
    var size: CGFloat = 360
    @Environment(\.pageScale) private var s

    var body: some View {
        ZStack {
            // A glow behind the cover that swells on each beat.
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
                let pulse = SongPageLive.shared.pulse
                RoundedRectangle(cornerRadius: 34 * s)
                    .fill(palette.glowStrong)
                    .padding(-18 * s)
                    .blur(radius: 34 * s)
                    .opacity(0.35 + 0.5 * pulse)
                    .scaleEffect(1 + 0.04 * pulse)
            }
            Group {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        LinearGradient(colors: palette.colors.map(\.color), startPoint: .topLeading, endPoint: .bottomTrailing)
                        Image(systemName: "music.note")
                            .font(.system(size: size * 0.3 * s, weight: .bold))
                            .foregroundStyle(Color.white.opacity(0.55))
                    }
                }
            }
            .frame(width: size * s, height: size * s)
            .clipShape(RoundedRectangle(cornerRadius: 18 * s))
            .shadow(color: .black.opacity(0.55), radius: 30 * s, y: 24 * s)
            .accessibilityElement()
            .accessibilityLabel(label)
        }
        .frame(width: size * s, height: size * s)
    }
}

private struct SongProgress: View {
    let song: SongInfo
    let palette: PagePalette
    /// The line saying where the time comes from.
    var caption = true
    @Environment(\.pageScale) private var s

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let position = song.position
            VStack(alignment: .leading, spacing: 10 * s) {
                if let duration = song.duration, duration > 0 {
                    Meter(value: CGFloat(position / duration), fill: palette.gradient)
                        .frame(height: 6 * s)
                    HStack {
                        Text(clock(min(position, duration)))
                        Spacer()
                        Text(clock(duration))
                    }
                    .font(.system(size: 14 * s).monospacedDigit())
                    .foregroundStyle(PageColors.muted)
                } else {
                    Text(clock(position))
                        .font(.system(size: 14 * s).monospacedDigit())
                        .foregroundStyle(PageColors.muted)
                }
                if caption {
                    Text("Follows the song from where Shazam matched it")
                        .font(.system(size: 13 * s))
                        .foregroundStyle(PageColors.label)
                }
            }
        }
    }
}

private struct CoverColors: View {
    let palette: PagePalette
    /// The colors are the cover's (not Barbeat's stand-ins).
    let available: Bool
    @Environment(\.pageScale) private var s
    @State private var applied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12 * s) {
            SectionLabel(text: "Colors from the cover")
            HStack(spacing: 8 * s) {
                ForEach(Array(palette.colors.enumerated()), id: \.offset) { item in
                    Circle()
                        .fill(item.element.color)
                        .frame(width: 26 * s, height: 26 * s)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                }
                if available {
                    Spacer(minLength: 8 * s)
                    PageButton(applied ? "In use" : "Use in Barbeat",
                               icon: applied ? "checkmark" : "paintpalette", height: 40) { apply() }
                        .help(Settings.shared.screenColors
                              ? "Makes them Barbeat's Custom colors and turns Screen colors off"
                              : "Makes them Barbeat's Custom colors")
                }
            }
        }
    }

    /// Barbeat's Custom colors are four, spread over the cover's colors.
    private func apply() {
        let list = palette.colors.map { HSB($0) }
        guard !list.isEmpty else { return }
        let four = (0..<4).map { list[min(list.count - 1, Int((Double($0) * Double(list.count - 1) / 3).rounded()))] }
        let settings = Settings.shared
        settings.customGradient = CustomGradient(colors: four, byHeight: false)
        settings.palette = .custom
        if settings.screenColors { settings.screenColors = false }
        applied = true
    }
}

// MARK: Live tiles

private struct Tile<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    @Environment(\.pageScale) private var s

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 13 * s))
                .foregroundStyle(PageColors.muted)
            Spacer(minLength: 6 * s)
            content()
        }
        .padding(16 * s)
        .frame(maxWidth: .infinity, minHeight: 120 * s, maxHeight: 120 * s, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16 * s).fill(PageColors.surface))
        .overlay(RoundedRectangle(cornerRadius: 16 * s).strokeBorder(PageColors.line, lineWidth: 1))
    }
}

private struct TempoTile: View {
    let palette: PagePalette
    @Environment(\.pageScale) private var s

    var body: some View {
        Tile(title: "Tempo") {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
                let live = SongPageLive.shared
                VStack(alignment: .leading, spacing: 12 * s) {
                    if live.tempoSure {
                        Text("\(Int(live.bpm.rounded())) ").font(.system(size: 30 * s, weight: .bold).monospacedDigit())
                            + Text("BPM").font(.system(size: 15 * s, weight: .semibold)).foregroundColor(PageColors.muted)
                    } else {
                        Text("Finding the beat…")
                            .font(.system(size: 18 * s, weight: .semibold))
                            .foregroundStyle(PageColors.muted)
                    }
                    HStack(spacing: 8 * s) {
                        ForEach(0..<4, id: \.self) { i in
                            let lit = live.tempoSure && live.beat % 4 == i
                            let flash = lit ? CGFloat(exp(-live.phase * 4)) : 0
                            Circle()
                                .fill(palette.accent)
                                .frame(width: 12 * s, height: 12 * s)
                                .opacity(lit ? 0.75 + 0.25 * flash : 0.2)
                                .scaleEffect(1 + 0.4 * flash)
                        }
                    }
                }
            }
        }
    }
}

private struct VoiceTile: View {
    let palette: PagePalette
    @Environment(\.pageScale) private var s

    private var word: String {
        switch VoiceSettings.shared.target {
        case .singing: return "Singing"
        case .speech: return "Speaking"
        case .both: return "Voice"
        }
    }

    var body: some View {
        Tile(title: "Voice") {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                let live = SongPageLive.shared
                let present = live.voice > 0.5
                let t = context.date.timeIntervalSinceReferenceDate
                VStack(alignment: .leading, spacing: 10 * s) {
                    Text(present ? word : "No voice")
                        .font(.system(size: 24 * s, weight: .bold))
                        .foregroundStyle(present ? PageColors.text : PageColors.muted)
                    HStack(spacing: 4 * s) {
                        ForEach(0..<9, id: \.self) { i in
                            let wave = 0.5 + 0.5 * sin(t * (5 + Double(i) * 0.7) + Double(i))
                            let height = 22 * s * CGFloat(live.voiceLevel) * CGFloat(0.4 + 0.6 * wave)
                            Capsule()
                                .fill(palette.accent)
                                .frame(width: 5 * s, height: max(4 * s, height))
                        }
                    }
                    .frame(height: 22 * s)
                }
            }
        }
    }
}

private struct LoudnessTile: View {
    let palette: PagePalette
    @Environment(\.pageScale) private var s

    var body: some View {
        Tile(title: "Loudness") {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
                let live = SongPageLive.shared
                VStack(spacing: 10 * s) {
                    channel("L", live.meterLeft)
                    channel("R", live.meterRight)
                }
            }
        }
    }

    private func channel(_ side: String, _ value: Float) -> some View {
        HStack(spacing: 10 * s) {
            Text(side)
                .font(.system(size: 12 * s, weight: .bold))
                .foregroundStyle(PageColors.muted)
                .frame(width: 12 * s)
            Meter(value: CGFloat(value), fill: palette.gradient)
                .frame(height: 8 * s)
        }
    }
}

/// The Spectrum tile's bars, following what Barbeat hears.
private struct LiveBars: View {
    let palette: PagePalette
    let gap: CGFloat
    let corner: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            Canvas { context, size in
                let live = SongPageLive.shared
                let levels = live.tile
                let n = levels.count
                guard n > 0, size.width > 0 else { return }
                let width = (size.width - gap * CGFloat(n - 1)) / CGFloat(n)
                for i in 0..<n {
                    let height = max(size.height * 0.04, size.height * CGFloat(min(1, max(0, levels[i]))))
                    let rect = CGRect(x: CGFloat(i) * (width + gap), y: size.height - height, width: width, height: height)
                    let color = palette.at(CGFloat(i) / CGFloat(max(1, n - 1)))
                    context.fill(Path(roundedRect: rect, cornerRadius: min(corner, width / 2)), with: .color(color))
                }
            }
        }
    }
}

// MARK: Strip and backdrop

/// Barbeat's strip along the bottom: the live Metal view, or its picture in a snapshot.
private struct PageStripView: View {
    let palette: PagePalette
    let snapshot: CGImage?

    var body: some View {
        if let snapshot {
            Image(decorative: snapshot, scale: 1).resizable()
        } else {
            PageStrip(palette: palette)
        }
    }
}

private struct PageStrip: NSViewRepresentable {
    let palette: PagePalette

    func makeNSView(context: Context) -> EQView {
        let view = EQView(settings: .shared)
        view.pageColors = palette.stripColors
        view.analyzer = SongPageStrip.analyzer
        view.sparks = SongPageStrip.sparks
        SongPageStrip.view = view
        return view
    }

    func updateNSView(_ view: EQView, context: Context) {
        view.pageColors = palette.stripColors
        SongPageStrip.view = view
    }

    static func dismantleNSView(_ view: EQView, coordinator: ()) {
        if SongPageStrip.view === view { SongPageStrip.view = nil }
    }
}

/// The cover, blurred, filling the screen behind everything: it drifts and turns slowly, and brightens on the beat.
private struct Backdrop: View {
    let image: NSImage

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                let pulse = SongPageLive.shared.pulse
                // Big enough to cover the screen however it's turned and moved.
                let side = max(w, h) * 1.32
                ZStack {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: side, height: side)
                        .scaleEffect(1 + 0.06 * sin(t / 23) + 0.02 * pulse)
                        .rotationEffect(.degrees(5 * sin(t / 41)))
                        .offset(x: w * 0.04 * sin(t / 29), y: h * 0.04 * cos(t / 37))
                        .opacity(0.4 + 0.12 * pulse)
                    // Darker toward the bottom, so the page and the strip read on any cover.
                    LinearGradient(colors: [.black.opacity(0.42), .black.opacity(0.58), .black.opacity(0.78)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .frame(width: w, height: h)
            }
        }
        .clipped()
        .allowsHitTesting(false)
    }
}

// MARK: Ambient

/// The song's page left alone: the cover, title and artist large, where the song is, and the beat, with a clock.
/// Everything drifts a little over the minutes, so nothing sits still on the screen for hours.
private struct AmbientPage: View {
    let song: SongInfo
    @ObservedObject var cover: CoverArt
    @ObservedObject var page: SongPage
    let palette: PagePalette
    @Environment(\.pageScale) private var s
    #if !APP_STORE
    @ObservedObject private var lyrics = LyricsStore.shared
    #endif

    var body: some View {
        TimelineView(.periodic(from: .now, by: 4)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            layout
                .offset(x: 16 * s * sin(t / 131), y: 10 * s * sin(t / 97))
                .animation(.linear(duration: 4), value: t)
        }
    }

    private var layout: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12 * s) {
                BarbeatMark().frame(width: 22 * s, height: 22 * s)
                Text("Now playing")
                    .font(.system(size: 15 * s, weight: .semibold))
                    .foregroundStyle(PageColors.muted)
                Spacer()
                AmbientClock()
            }
            Spacer(minLength: 0)
            HStack(alignment: .center, spacing: 56 * s) {
                CoverView(image: coverImage, palette: palette, label: coverLabel, size: 420)
                Group {
                    #if !APP_STORE
                    if page.showLyrics { lyricsSide } else { details }
                    #else
                    details
                    #endif
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 34 * s)
        .padding(.horizontal, 64 * s)
        .padding(.bottom, (SongPageView.stripHeight(ambient: true) + 40) * s)
    }

    private var coverImage: NSImage? { cover.url == song.artworkURL ? cover.image : nil }
    private var coverLabel: String { "Cover of " + (song.album ?? song.title) + (song.artist.map { " by \($0)" } ?? "") }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12 * s) {
            let size = FoundPage.titleSize(for: song) * 1.15
            Text(song.title)
                .font(.system(size: size * s, weight: .heavy))
                .tracking(-0.025 * size * s)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
            if let artist = song.artist {
                Text(artist)
                    .font(.system(size: 36 * s, weight: .medium))
                    .foregroundStyle(palette.accent)
                    .lineLimit(1)
            }
            let album = FoundPage.albumLine(for: song)
            if !album.isEmpty {
                Text(album)
                    .font(.system(size: 20 * s))
                    .foregroundStyle(PageColors.muted)
                    .lineLimit(1)
            }
            SongProgress(song: song, palette: palette, caption: false)
                .frame(width: 480 * s)
                .padding(.top, 22 * s)
            BeatLine(palette: palette)
                .padding(.top, 6 * s)
        }
    }

    #if !APP_STORE
    /// With the lyrics on, they stay: the song in short above them.
    private var lyricsSide: some View {
        VStack(alignment: .leading, spacing: 14 * s) {
            Text(song.title)
                .font(.system(size: 44 * s, weight: .heavy))
                .tracking(-1 * s)
                .lineLimit(1)
            if let artist = song.artist {
                Text(artist)
                    .font(.system(size: 22 * s, weight: .medium))
                    .foregroundStyle(palette.accent)
                    .lineLimit(1)
            }
            LyricsPanel(song: song, state: lyrics.state(for: song), palette: palette)
                .frame(height: 330 * s)
        }
    }
    #endif
}

/// The time, large and quiet, for the ambient page.
private struct AmbientClock: View {
    @Environment(\.pageScale) private var s

    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(alignment: .trailing, spacing: 2 * s) {
                Text(context.date, format: .dateTime.hour().minute())
                    .font(.system(size: 40 * s, weight: .light).monospacedDigit())
                Text(context.date, format: .dateTime.weekday(.wide).month(.wide).day())
                    .font(.system(size: 14 * s, weight: .medium))
                    .foregroundStyle(PageColors.muted)
            }
        }
    }
}

/// The tempo and the four beats, on one line.
private struct BeatLine: View {
    let palette: PagePalette
    @Environment(\.pageScale) private var s

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            let live = SongPageLive.shared
            HStack(spacing: 14 * s) {
                HStack(spacing: 8 * s) {
                    ForEach(0..<4, id: \.self) { i in
                        let lit = live.tempoSure && live.beat % 4 == i
                        let flash = lit ? CGFloat(exp(-live.phase * 4)) : 0
                        Circle()
                            .fill(palette.accent)
                            .frame(width: 10 * s, height: 10 * s)
                            .opacity(lit ? 0.75 + 0.25 * flash : 0.2)
                            .scaleEffect(1 + 0.4 * flash)
                    }
                }
                if live.tempoSure {
                    Text("\(Int(live.bpm.rounded())) BPM")
                        .font(.system(size: 15 * s, weight: .semibold).monospacedDigit())
                        .foregroundStyle(PageColors.muted)
                }
            }
        }
    }
}

// MARK: Listening

private struct ListeningPage: View {
    let since: Date
    /// Now Playing between songs: nothing to look up right now.
    let waiting: Bool
    let nowPlaying: Bool
    let palette: PagePalette
    let onCancel: () -> Void
    @Environment(\.pageScale) private var s

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14 * s) {
                BarbeatMark().frame(width: 26 * s, height: 26 * s)
                Text(nowPlaying ? "Now Playing" : "Identify Song").font(.system(size: 17 * s, weight: .bold))
                Text("Hearing \(AudioStatus.shared.sourceName)")
                    .font(.system(size: 14 * s))
                    .foregroundStyle(PageColors.muted)
                Spacer()
                PageButton(waiting ? "Close" : "Cancel", icon: "xmark", height: 44, action: onCancel)
            }
            Spacer(minLength: 0)
            VStack(spacing: 34 * s) {
                Rings(palette: palette)
                    .frame(width: 280 * s, height: 280 * s)
                VStack(spacing: 10 * s) {
                    Text(waiting ? "Waiting for a song" : "Listening…")
                        .font(.system(size: 64 * s, weight: .heavy))
                        .tracking(-0.03 * 64 * s)
                    Text(waiting ? "Barbeat looks again when the music changes" : "Asking Shazam what's playing")
                        .font(.system(size: 20 * s))
                        .foregroundStyle(PageColors.muted)
                }
                if !waiting {
                    ListeningSteps(since: since, palette: palette)
                        .frame(width: 560 * s)
                }
                Text("Studio recordings usually come back in about 3 seconds. Live concert recordings often aren't in Shazam's catalog, so they may not be found.")
                    .font(.system(size: 15 * s))
                    .lineSpacing(4 * s)
                    .foregroundStyle(PageColors.muted)
                    .padding(.horizontal, 18 * s)
                    .padding(.vertical, 16 * s)
                    .frame(width: 560 * s, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 14 * s).fill(PageColors.surface))
                    .overlay(RoundedRectangle(cornerRadius: 14 * s).strokeBorder(PageColors.line, lineWidth: 1))
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 30 * s)
        .padding(.horizontal, 40 * s)
        .padding(.bottom, 120 * s)
    }
}

private struct Rings: View {
    let palette: PagePalette
    @Environment(\.pageScale) private var s

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
            let t0 = context.date.timeIntervalSinceReferenceDate / 2.4
            let live = SongPageLive.shared
            ZStack {
                ForEach(0..<3, id: \.self) { k in
                    let t = (t0 + Double(k) / 3).truncatingRemainder(dividingBy: 1)
                    Circle()
                        .strokeBorder(palette.at(CGFloat(k) / 2), lineWidth: 2 * s)
                        .scaleEffect(0.45 + 1.15 * t)
                        .opacity(0.9 * (1 - t))
                }
                Circle()
                    .fill(PageColors.raised)
                    .overlay(Circle().strokeBorder(Color(red: 51 / 255, green: 51 / 255, blue: 74 / 255), lineWidth: 1))
                    .shadow(color: palette.glow, radius: 30 * s)
                    .frame(width: 128 * s, height: 128 * s)
                HStack(alignment: .bottom, spacing: 6 * s) {
                    ForEach(0..<5, id: \.self) { i in
                        let level = CGFloat(live.tile[min(live.tile.count - 1, i * 4 + 1)])
                        Capsule()
                            .fill(palette.at(CGFloat(i) / 4))
                            .frame(width: 10 * s, height: max(10 * s, 52 * s * min(1, level)))
                    }
                }
                .frame(height: 52 * s, alignment: .bottom)
            }
        }
    }
}

private struct ListeningSteps: View {
    let since: Date
    let palette: PagePalette
    @Environment(\.pageScale) private var s

    var body: some View {
        TimelineView(.periodic(from: since, by: 0.25)) { context in
            let elapsed = context.date.timeIntervalSince(since)
            VStack(spacing: 12 * s) {
                Meter(value: CGFloat(elapsed / SongIdentifier.timeout), fill: palette.gradient)
                    .frame(height: 6 * s)
                HStack {
                    step("Quick try at 3 s", done: elapsed >= 3, current: elapsed < 3)
                    Spacer()
                    step("Longer try at 12 s", done: elapsed >= 12, current: elapsed >= 3 && elapsed < 12)
                    Spacer()
                    step("Gives up at \(Int(SongIdentifier.timeout)) s", done: false, current: elapsed >= 12)
                }
            }
        }
    }

    private func step(_ text: String, done: Bool, current: Bool) -> some View {
        HStack(spacing: 7 * s) {
            if done {
                Image(systemName: "checkmark")
                    .font(.system(size: 12 * s, weight: .bold))
                    .foregroundStyle(palette.at(0))
            } else {
                Circle()
                    .fill(current ? palette.at(0.66) : Color.clear)
                    .overlay(Circle().strokeBorder(current ? Color.clear : PageColors.label, lineWidth: 1.5))
                    .frame(width: 9 * s, height: 9 * s)
            }
            Text(text)
                .font(.system(size: 14 * s, weight: current ? .semibold : .regular))
                .foregroundStyle(done || current ? PageColors.text : PageColors.label)
        }
    }
}

// MARK: No match

private struct ProblemPage: View {
    let icon: String
    let title: String
    let message: String
    let palette: PagePalette
    let onRetry: () -> Void
    let onClose: () -> Void
    @Environment(\.pageScale) private var s

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14 * s) {
                BarbeatMark().frame(width: 26 * s, height: 26 * s)
                Text("Identify Song").font(.system(size: 17 * s, weight: .bold))
                Spacer()
                PageIconButton(icon: "xmark", label: "Close", action: onClose)
            }
            Spacer(minLength: 0)
            VStack(spacing: 22 * s) {
                Image(systemName: icon)
                    .font(.system(size: 64 * s, weight: .semibold))
                    .foregroundStyle(palette.accent)
                Text(title)
                    .font(.system(size: 56 * s, weight: .heavy))
                    .tracking(-0.03 * 56 * s)
                Text(message)
                    .font(.system(size: 20 * s))
                    .foregroundStyle(PageColors.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 720 * s)
                HStack(spacing: 12 * s) {
                    PageButton("Try again", icon: "arrow.clockwise", primary: palette.primary, action: onRetry)
                    PageButton("Close", icon: "xmark", action: onClose)
                }
                .padding(.top, 8 * s)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 30 * s)
        .padding(.horizontal, 40 * s)
        .padding(.bottom, 120 * s)
    }
}

#if !APP_STORE
// MARK: Lyrics

private struct LyricsPanel: View {
    let song: SongInfo
    let state: LyricsStore.State
    let palette: PagePalette
    @Environment(\.pageScale) private var s

    var body: some View {
        VStack(alignment: .leading, spacing: 12 * s) {
            Group {
                switch state {
                case .idle, .loading:
                    note("Looking up the lyrics…", icon: "text.quote")
                case .missing:
                    note("LRCLIB has no lyrics for this song.", icon: "text.badge.xmark")
                case .failed(let why):
                    note(why, icon: "wifi.exclamationmark")
                case .found(let lyrics):
                    if lyrics.isSynced {
                        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                            LyricLines(lines: lyrics.synced, current: lyrics.lineIndex(at: song.position), palette: palette)
                        }
                    } else if lyrics.plain.contains(where: { !$0.isEmpty }) {
                        PlainLyrics(lines: lyrics.plain)
                    } else {
                        note("This one is instrumental.", icon: "music.note")
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Text("Lyrics from LRCLIB (lrclib.net), a community lyrics library")
                .font(.system(size: 12 * s))
                .foregroundStyle(PageColors.label)
        }
    }

    private func note(_ text: String, icon: String) -> some View {
        HStack(spacing: 12 * s) {
            Image(systemName: icon).font(.system(size: 22 * s, weight: .semibold))
            Text(text).font(.system(size: 22 * s, weight: .medium))
        }
        .foregroundStyle(PageColors.muted)
        .padding(.top, 40 * s)
    }
}

/// Synced lyrics: the line being sung, large and bright, a third of the way down; the others smaller and fading
/// with distance. The lines glide up as the song moves on.
private struct LyricLines: View {
    let lines: [SongLyrics.Line]
    let current: Int?
    let palette: PagePalette
    @Environment(\.pageScale) private var s

    var body: some View {
        GeometryReader { geo in
            let pitch = 54 * s
            let focus = CGFloat(current ?? 0)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { item in
                    let i = item.offset
                    let lit = current == i
                    let distance = abs(CGFloat(i) - focus)
                    Text(item.element.text.isEmpty ? "♪" : item.element.text)
                        .font(.system(size: 38 * s, weight: .heavy))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .foregroundStyle(lit ? PageColors.text : PageColors.muted)
                        .shadow(color: lit ? palette.glowStrong : .clear, radius: 18 * s)
                        .scaleEffect(lit ? 1 : 0.7, anchor: .leading)
                        .opacity(lit ? 1 : max(0.12, 0.72 - 0.17 * distance))
                        .frame(width: geo.size.width, height: pitch, alignment: .leading)
                }
            }
            .offset(y: geo.size.height * 0.3 - focus * pitch - pitch / 2)
            .animation(.easeInOut(duration: 0.45), value: current)
        }
        .clipped()
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.1),
                                     .init(color: .black, location: 0.8), .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
    }
}

/// Lyrics without time stamps: all of them, to scroll through.
private struct PlainLyrics: View {
    let lines: [String]
    @Environment(\.pageScale) private var s

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8 * s) {
                ForEach(Array(lines.enumerated()), id: \.offset) { item in
                    Text(item.element.isEmpty ? " " : item.element)
                        .font(.system(size: 22 * s, weight: .semibold))
                        .foregroundStyle(PageColors.text.opacity(0.85))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
    }
}
#endif

// MARK: Small parts

/// Barbeat's three bars.
private struct BarbeatMark: View {
    var body: some View {
        Canvas { context, size in
            let k = size.width / 24
            let bars: [(CGFloat, CGFloat, CGFloat, Color)] = [
                (3, 11, 10, Color(red: 0.133, green: 0.827, blue: 0.933)),
                (10, 5, 16, Color(red: 0.659, green: 0.333, blue: 0.969)),
                (17, 8, 13, Color(red: 0.925, green: 0.282, blue: 0.6)),
            ]
            for (x, y, h, color) in bars {
                let rect = CGRect(x: x * k, y: y * k, width: 4 * k, height: h * k)
                context.fill(Path(roundedRect: rect, cornerRadius: 1.5 * k), with: .color(color))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct Meter: View {
    let value: CGFloat
    let fill: LinearGradient

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(PageColors.line)
                Capsule().fill(fill).frame(width: geo.size.width * min(1, max(0, value)))
            }
        }
    }
}

private struct SectionLabel: View {
    let text: String
    @Environment(\.pageScale) private var s

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 13 * s, weight: .semibold))
            .tracking(1 * s)
            .foregroundStyle(PageColors.label)
    }
}

private struct Chip: View {
    let text: String
    @Environment(\.pageScale) private var s

    var body: some View {
        Text(text)
            .font(.system(size: 13 * s, weight: .semibold))
            .foregroundStyle(Color(red: 201 / 255, green: 202 / 255, blue: 219 / 255))
            .padding(.horizontal, 12 * s)
            .padding(.vertical, 5 * s)
            .overlay(Capsule().strokeBorder(Color(red: 51 / 255, green: 51 / 255, blue: 74 / 255), lineWidth: 1))
    }
}

private struct FactBox: View {
    let label: String
    let value: String
    @Environment(\.pageScale) private var s

    var body: some View {
        VStack(alignment: .leading, spacing: 6 * s) {
            Text(label.uppercased())
                .font(.system(size: 12 * s, weight: .semibold))
                .tracking(1 * s)
                .foregroundStyle(PageColors.label)
            Text(value)
                .font(.system(size: 17 * s, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 16 * s)
        .padding(.vertical, 14 * s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14 * s).fill(PageColors.surface))
        .overlay(RoundedRectangle(cornerRadius: 14 * s).strokeBorder(PageColors.line, lineWidth: 1))
    }
}

private struct HistoryCard: View {
    let song: SongInfo
    @Environment(\.pageScale) private var s

    var body: some View {
        HStack(spacing: 14 * s) {
            AsyncImage(url: song.artworkURL) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                PageColors.line
            }
            .frame(width: 52 * s, height: 52 * s)
            .clipShape(RoundedRectangle(cornerRadius: 9 * s))
            VStack(alignment: .leading, spacing: 3 * s) {
                Text(song.title)
                    .font(.system(size: 15 * s, weight: .semibold))
                    .lineLimit(1)
                Text([song.artist, song.matchedAt.formatted(date: .omitted, time: .shortened)].compactMap { $0 }
                        .joined(separator: " · "))
                    .font(.system(size: 13 * s))
                    .foregroundStyle(PageColors.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(12 * s)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 14 * s).fill(PageColors.surface))
        .overlay(RoundedRectangle(cornerRadius: 14 * s).strokeBorder(PageColors.line, lineWidth: 1))
    }
}

private struct PageButton: View {
    let title: String
    let icon: String
    let primary: PrimaryStyle?
    let height: CGFloat
    let action: () -> Void
    @Environment(\.pageScale) private var s
    @State private var hover = false

    init(_ title: String, icon: String, primary: PrimaryStyle? = nil, height: CGFloat = 48, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.primary = primary
        self.height = height
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9 * s) {
                Image(systemName: icon).font(.system(size: 15 * s, weight: .semibold))
                Text(title).font(.system(size: 15 * s, weight: primary == nil ? .semibold : .bold))
            }
            .padding(.horizontal, 18 * s)
            .frame(height: height * s)
            .foregroundStyle(primary?.text ?? PageColors.text)
            .background {
                if let primary {
                    RoundedRectangle(cornerRadius: 12 * s).fill(primary.fill)
                } else {
                    RoundedRectangle(cornerRadius: 12 * s)
                        .fill(PageColors.surface)
                        .overlay(RoundedRectangle(cornerRadius: 12 * s).strokeBorder(PageColors.line, lineWidth: 1))
                }
            }
            .brightness(hover ? 0.08 : 0)
            .contentShape(RoundedRectangle(cornerRadius: 12 * s))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

private struct PageIconButton: View {
    let icon: String
    let label: String
    let action: () -> Void
    @Environment(\.pageScale) private var s
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16 * s, weight: .bold))
                .frame(width: 44 * s, height: 44 * s)
                .background(RoundedRectangle(cornerRadius: 12 * s).fill(PageColors.surface))
                .overlay(RoundedRectangle(cornerRadius: 12 * s).strokeBorder(PageColors.line, lineWidth: 1))
                .brightness(hover ? 0.08 : 0)
                .contentShape(RoundedRectangle(cornerRadius: 12 * s))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel(label)
        .help(label)
    }
}
