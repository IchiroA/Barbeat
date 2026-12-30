// Barbeat, a light show for the Mac's menu bar · @IchiroA · MIT License
import SwiftUI
import AppKit
import Combine
import Metal
import MetalKit
import CoreVideo
import ScreenCaptureKit
import UniformTypeIdentifiers
import os

// Barbeat · Ichiro Ashihara (@IchiroA) · MIT License
//
// The kaleidoscope: a show mode that turns the screen into a kaleidoscope moving with the music. It captures the
// screen it plays on (DisplayOutput) below the menu bar (everything but itself, so Barbeat's edge glow spins along), mirrors
// it into wedges on the GPU and draws that over the whole screen, menu bar included. With a camera or capture device
// chosen under Screen colors › What it watches, it mirrors that picture instead (and needs no Screen Recording). Pointing at the top of the
// screen brings the menu bar back, as in a full-screen app. It stays on the desktop it started on (and rests while
// another one shows). Click anywhere or press Esc to stop.
// Its options are saved (`kaleidoscope.*`); whether it's running is not, so it never starts by itself.

/// What the kaleidoscope did, in the system log (Console, or `log show --predicate 'subsystem == "com.ia.MenuBarEQ"'`).
private let kaleidoscopeLog = Logger(subsystem: "com.ia.MenuBarEQ", category: "kaleidoscope")

/// The kaleidoscope's shape: flat on the screen, or a tube in 3D.
enum KaleidoscopeShape: String, CaseIterable, Identifiable {
    case flat, tube
    var id: String { rawValue }

    var title: String {
        switch self {
        case .flat: return "Flat"
        case .tube: return "3D tube"
        }
    }

    var help: String {
        switch self {
        case .flat: return "Fills the screen. Drag it while it runs to turn it into a 3D tube."
        case .tube: return "The kaleidoscope becomes the walls of a tube floating in the dark. Drag to turn it; scroll or pinch to move closer or farther."
        }
    }
}

/// How the kaleidoscope's colors look.
enum KaleidoscopeColors: String, CaseIterable, Identifiable {
    case natural, vivid, barbeat
    var id: String { rawValue }

    var title: String {
        switch self {
        case .natural: return "Natural"
        case .vivid: return "Vivid"
        case .barbeat: return "Barbeat's colors"
        }
    }
}

/// The kaleidoscope's options, saved to UserDefaults as they change.
final class KaleidoscopeSettings: ObservableObject {
    static let shared = KaleidoscopeSettings()
    private let defaults = UserDefaults.standard

    @Published var pattern: KaleidoscopePattern { didSet { defaults.set(pattern.rawValue, forKey: Key.pattern) } }
    /// How many mirrored wedges make the circle.
    @Published var segments: Int { didSet { defaults.set(segments, forKey: Key.segments) } }
    @Published var colors: KaleidoscopeColors { didSet { defaults.set(colors.rawValue, forKey: Key.colors) } }
    /// A flower of the music's spectrum in Barbeat's colors, opening and closing with the sound.
    @Published var flower: Bool { didSet { defaults.set(flower, forKey: Key.flower) } }
    /// A soft glow around bright parts that swells on the beat.
    @Published var glow: Bool { didSet { defaults.set(glow, forKey: Key.glow) } }
    /// How fast it turns (with the tempo), 0...1.
    @Published var spin: Double { didSet { defaults.set(spin, forKey: Key.spin) } }
    /// How far it zooms in on each beat, 0...1.
    @Published var beatZoom: Double { didSet { defaults.set(beatZoom, forKey: Key.beatZoom) } }
    /// The middle of the pattern drifts slowly across the screen, so the picture keeps changing.
    @Published var wander: Bool { didSet { defaults.set(wander, forKey: Key.wander) } }
    /// Flat, or a 3D tube to turn by dragging.
    @Published var shape: KaleidoscopeShape { didSet { defaults.set(shape.rawValue, forKey: Key.shape) } }
    /// How far out the pattern is seen (flat): 1 as before, up to 4 for a huge canvas (an ultrawide screen shows
    /// much more of it), down to 0.5 for close up.
    @Published var zoom: Double { didSet { defaults.set(zoom, forKey: Key.zoom) } }
    /// Spirals the wedges: -1...1, 0 straight.
    @Published var twist: Double { didSet { defaults.set(twist, forKey: Key.twist) } }
    /// How much the twist moves with the music, 0...1: each beat throws the spiral one way, then the other, and it
    /// sways with how loud it is.
    @Published var twistBeat: Double { didSet { defaults.set(twistBeat, forKey: Key.twistBeat) } }
    /// How strong the glow and the music flower are when on (0...2, 1 as before), how fast it wanders (0...3) and
    /// how vivid Vivid and Barbeat's colors are (0...2).
    @Published var glowLevel: Double { didSet { defaults.set(glowLevel, forKey: Key.glowLevel) } }
    @Published var flowerLevel: Double { didSet { defaults.set(flowerLevel, forKey: Key.flowerLevel) } }
    @Published var wanderSpeed: Double { didSet { defaults.set(wanderSpeed, forKey: Key.wanderSpeed) } }
    @Published var vividLevel: Double { didSet { defaults.set(vividLevel, forKey: Key.vividLevel) } }

    // The stamp: your own picture (a PNG with see-through parts), repeated by the mirrors.
    /// Whether it shows (when there is a picture).
    @Published var stamp: Bool { didSet { defaults.set(stamp, forKey: Key.stamp) } }
    /// The picture's file name as you chose it, for the Settings page (nil: none chosen yet).
    @Published var stampName: String? { didSet { defaults.set(stampName, forKey: Key.stampName) } }
    /// Half its longer side, in screen heights.
    @Published var stampSize: Double { didSet { defaults.set(stampSize, forKey: Key.stampSize) } }
    /// How far from the middle each copy sits, in screen heights.
    @Published var stampDistance: Double { didSet { defaults.set(stampDistance, forKey: Key.stampDistance) } }
    /// Each copy turns in place: -1...1 (0 still).
    @Published var stampSpin: Double { didSet { defaults.set(stampSpin, forKey: Key.stampSpin) } }
    /// How much it grows on the beat, 0...1.
    @Published var stampPulse: Double { didSet { defaults.set(stampPulse, forKey: Key.stampPulse) } }
    @Published var stampOpacity: Double { didSet { defaults.set(stampOpacity, forKey: Key.stampOpacity) } }
    /// 0 its own colors ... 1 Barbeat's colors.
    @Published var stampTint: Double { didSet { defaults.set(stampTint, forKey: Key.stampTint) } }
    /// Goes up each time a new picture is chosen, so the show loads it.
    @Published private(set) var stampVersion = 0

    static let segmentChoices = [4, 6, 8, 10, 12, 16]
    static let zoomRange = 0.5...4.0
    static let stampSizeRange = 0.03...0.5
    static let stampDistanceRange = 0.0...0.7

    var summary: String {
        "\(pattern.title)\(shape == .tube ? " tube" : "") · \(segments) mirrors\(stamp && stampName != nil ? " · image" : "")"
    }

    private enum Key {
        static let segments = "kaleidoscope.segments", spin = "kaleidoscope.spin", beatZoom = "kaleidoscope.beatZoom"
        static let wander = "kaleidoscope.wander", pattern = "kaleidoscope.pattern", colors = "kaleidoscope.colors"
        static let flower = "kaleidoscope.flower", glow = "kaleidoscope.glow"
        static let shape = "kaleidoscope.shape", zoom = "kaleidoscope.zoom", twist = "kaleidoscope.twist"
        static let glowLevel = "kaleidoscope.glowLevel", flowerLevel = "kaleidoscope.flowerLevel"
        static let wanderSpeed = "kaleidoscope.wanderSpeed", vividLevel = "kaleidoscope.vividLevel"
        static let stamp = "kaleidoscope.stamp", stampName = "kaleidoscope.stampName", stampSize = "kaleidoscope.stampSize"
        static let stampDistance = "kaleidoscope.stampDistance", stampSpin = "kaleidoscope.stampSpin"
        static let stampPulse = "kaleidoscope.stampPulse", stampOpacity = "kaleidoscope.stampOpacity"
        static let stampTint = "kaleidoscope.stampTint", twistBeat = "kaleidoscope.twistBeat"
    }

    /// The defaults of everything the sliders change (Reset puts these back).
    private static let sliderDefaults: [String: Double] = [
        Key.spin: 0.5, Key.beatZoom: 0.5, Key.zoom: 1.0, Key.twist: 0.0, Key.glowLevel: 1.0, Key.flowerLevel: 1.0,
        Key.wanderSpeed: 1.0, Key.vividLevel: 1.0, Key.stampSize: 0.12, Key.stampDistance: 0.3, Key.stampSpin: 0.0,
        Key.stampPulse: 0.5, Key.stampOpacity: 1.0, Key.stampTint: 0.0, Key.twistBeat: 0.0,
    ]

    private init() {
        var registered: [String: Any] = [
            Key.segments: 8, Key.wander: true, Key.pattern: KaleidoscopePattern.crystal.rawValue,
            Key.colors: KaleidoscopeColors.vivid.rawValue, Key.flower: true, Key.glow: true,
            Key.shape: KaleidoscopeShape.flat.rawValue, Key.stamp: true,
        ]
        for (key, value) in Self.sliderDefaults { registered[key] = value }
        defaults.register(defaults: registered)
        let saved = defaults.integer(forKey: Key.segments)
        segments = Self.segmentChoices.contains(saved) ? saved : 8
        spin = min(1, max(0, defaults.double(forKey: Key.spin)))
        beatZoom = min(1, max(0, defaults.double(forKey: Key.beatZoom)))
        wander = defaults.bool(forKey: Key.wander)
        pattern = KaleidoscopePattern(rawValue: defaults.string(forKey: Key.pattern) ?? "") ?? .crystal
        colors = KaleidoscopeColors(rawValue: defaults.string(forKey: Key.colors) ?? "") ?? .vivid
        flower = defaults.bool(forKey: Key.flower)
        glow = defaults.bool(forKey: Key.glow)
        shape = KaleidoscopeShape(rawValue: defaults.string(forKey: Key.shape) ?? "") ?? .flat
        zoom = min(Self.zoomRange.upperBound, max(Self.zoomRange.lowerBound, defaults.double(forKey: Key.zoom)))
        twist = min(1, max(-1, defaults.double(forKey: Key.twist)))
        let store = UserDefaults.standard
        func level(_ key: String, _ range: ClosedRange<Double>) -> Double {
            min(range.upperBound, max(range.lowerBound, store.double(forKey: key)))
        }
        glowLevel = level(Key.glowLevel, 0...2)
        flowerLevel = level(Key.flowerLevel, 0...2)
        wanderSpeed = level(Key.wanderSpeed, 0...3)
        vividLevel = level(Key.vividLevel, 0...2)
        stamp = defaults.bool(forKey: Key.stamp)
        stampSize = level(Key.stampSize, Self.stampSizeRange)
        stampDistance = level(Key.stampDistance, Self.stampDistanceRange)
        stampSpin = level(Key.stampSpin, -1...1)
        stampPulse = level(Key.stampPulse, 0...1)
        stampOpacity = level(Key.stampOpacity, 0...1)
        stampTint = level(Key.stampTint, 0...1)
        twistBeat = level(Key.twistBeat, 0...1)
        // The name only counts while Barbeat's copy of the picture is there.
        let name = defaults.string(forKey: Key.stampName)
        stampName = name != nil && FileManager.default.fileExists(atPath: KaleidoscopeStamp.storedURL.path) ? name : nil
    }

    /// Puts every slider back to how it started (the pattern, shape, mirrors, colors and the picture stay).
    func resetSliders() {
        spin = Self.sliderDefaults[Key.spin]!
        beatZoom = Self.sliderDefaults[Key.beatZoom]!
        zoom = Self.sliderDefaults[Key.zoom]!
        twist = Self.sliderDefaults[Key.twist]!
        glowLevel = Self.sliderDefaults[Key.glowLevel]!
        flowerLevel = Self.sliderDefaults[Key.flowerLevel]!
        wanderSpeed = Self.sliderDefaults[Key.wanderSpeed]!
        vividLevel = Self.sliderDefaults[Key.vividLevel]!
        stampSize = Self.sliderDefaults[Key.stampSize]!
        stampDistance = Self.sliderDefaults[Key.stampDistance]!
        stampSpin = Self.sliderDefaults[Key.stampSpin]!
        stampPulse = Self.sliderDefaults[Key.stampPulse]!
        stampOpacity = Self.sliderDefaults[Key.stampOpacity]!
        stampTint = Self.sliderDefaults[Key.stampTint]!
        twistBeat = Self.sliderDefaults[Key.twistBeat]!
    }

    /// Makes `url` the stamp: Barbeat keeps its own copy (so it still works if the file moves). Returns why not, if not.
    @discardableResult
    func useStamp(from url: URL) -> String? {
        if let problem = KaleidoscopeStamp.store(from: url) { return problem }
        stampName = url.lastPathComponent
        stamp = true
        stampVersion += 1
        return nil
    }

    /// Forgets the picture (and deletes Barbeat's copy).
    func removeStamp() {
        try? FileManager.default.removeItem(at: KaleidoscopeStamp.storedURL)
        stampName = nil
        stampVersion += 1
    }
}

// MARK: - Drawing

extension KaleidoscopeRenderer {
    /// `--kaleidoscope-image picture.png out.png [mirrors] [mirror|crystal|tunnel]`: the kaleidoscope of a picture,
    /// drawn offscreen (no screen capture or permission needed), at 1280 x 800, with a made-up spectrum and Neon's colors.
    static func writeSnapshot(from input: String, to output: String, segments: Int, pattern: KaleidoscopePattern) {
        guard let renderer = shared,
              let source = try? MTKTextureLoader(device: renderer.device).newTexture(
                URL: URL(fileURLWithPath: input), options: [.SRGB: false, .textureUsage: MTLTextureUsage.shaderRead.rawValue]) else {
            print("kaleidoscope snapshot: couldn't read \(input)")
            return
        }
        // `--snapshot-scale N` makes it N times bigger (2.25 gives 2880 x 1800, the Mac App Store's screenshot size).
        let args = CommandLine.arguments
        let scale = args.firstIndex(of: "--snapshot-scale").flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil } ?? 1
        // `--k-size WxH` for another screen shape (1280x360 is a 32:9 ultrawide).
        var base = (1280.0, 800.0)
        if let i = args.firstIndex(of: "--k-size"), i + 1 < args.count {
            let parts = args[i + 1].split(separator: "x").compactMap { Double($0) }
            if parts.count == 2 { base = (parts[0], parts[1]) }
        }
        let width = Int((base.0 * min(max(scale, 0.5), 4)).rounded()), height = Int((base.1 * min(max(scale, 0.5), 4)).rounded())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height,
                                                                  mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard let target = renderer.device.makeTexture(descriptor: descriptor),
              let commands = renderer.queue.makeCommandBuffer() else { return }
        renderer.take(source, commands: commands)
        var params = Params()
        params.aspect = Float(width) / Float(height)
        params.sourceAspect = Float(source.width) / Float(source.height)
        params.segments = Float(segments)
        params.rotation = 0.3
        params.pattern = Float(KaleidoscopePattern.allCases.firstIndex(of: pattern) ?? 1)
        params.beat = 0.6
        params.fold = 0.4
        params.travel = 0.2
        // `--k-tube --k-yaw A --k-pitch B --k-near N` (the 3D tube), `--k-zoom Z`, `--k-twist T`.
        func number(_ flag: String) -> Float? { args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? Float(args[$0 + 1]) : nil } }
        params.shape = args.contains("--k-tube") ? 1 : 0
        params.yaw = number("--k-yaw") ?? 0
        params.pitch = number("--k-pitch") ?? 0
        params.distance = tubeDistance(yaw: params.yaw, pitch: params.pitch, nearness: number("--k-near") ?? 1)
        params.scale = number("--k-zoom") ?? 1
        params.twist = number("--k-twist") ?? 0
        // `--k-stamp picture.png` adds the stamp, with `--k-stamp-size S --k-stamp-distance D --k-stamp-turn A
        // --k-stamp-tint T` (defaults as in Settings).
        if let i = args.firstIndex(of: "--k-stamp"), i + 1 < args.count {
            guard let image = KaleidoscopeStamp.image(at: URL(fileURLWithPath: args[i + 1])) else {
                print("kaleidoscope snapshot: couldn't read the stamp \(args[i + 1])")
                return
            }
            renderer.setStamp(image)
            params.stampOpacity = 1
            params.stampAspect = renderer.stampAspect ?? 1
            params.stampSize = number("--k-stamp-size") ?? 0.12
            params.stampDistance = number("--k-stamp-distance") ?? 0.3
            params.stampTurn = number("--k-stamp-turn") ?? 0
            params.stampTint = number("--k-stamp-tint") ?? 0
        }
        var extras = Extras()
        let neon: [SIMD4<Float>] = [SIMD4(0, 0.9, 1, 1), SIMD4(0.3, 0.6, 1, 1), SIMD4(0.55, 0.35, 1, 1), SIMD4(1, 0.2, 0.75, 1)]
        extras.palette = neon
        extras.bands = (0..<bandCount).map { i in Float(0.9 * exp(-Double(i) / 12) + 0.25 * abs(sin(Double(i) * 0.7))) }
        renderer.encode(into: target, params: params, extras: extras, commands: commands)
        commands.commit()
        commands.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        target.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue
                                                           | CGBitmapInfo.byteOrder32Little.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return }
        PNGFile.write(image, to: output)
        print("kaleidoscope snapshot: wrote \(output) (\(pattern.title), \(segments) mirrors, from \(source.width)x\(source.height))")
    }
}

/// The kaleidoscope's drawing surface.
private final class KaleidoscopeView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // Drop a picture on the show to make it the stamp.
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError() }

    private func droppedPicture(_ info: NSDraggingInfo) -> URL? {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true,
                                                              .urlReadingContentsConformToTypes: [UTType.image.identifier]]
        return (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL])?.first
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedPicture(sender) == nil ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let url = droppedPicture(sender) else { return false }
        if let problem = KaleidoscopeSettings.shared.useStamp(from: url) {
            kaleidoscopeLog.notice("dropped picture not used: \(problem, privacy: .public)")
            return false
        }
        return true
    }

    override func makeBackingLayer() -> CALayer {
        let layer = CAMetalLayer()
        layer.device = KaleidoscopeRenderer.shared?.device
        layer.pixelFormat = .bgra8Unorm
        // Not opaque, to macOS: an app whose windows are all covered by an opaque window is told it's hidden, and
        // browsers then stop drawing video, which would freeze what the show (and Screen colors) sees. Every pixel
        // is drawn at full strength anyway, except while fading in and out.
        layer.isOpaque = false
        layer.backgroundColor = CGColor(gray: 0, alpha: 0)
        layer.framebufferOnly = true
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.maximumDrawableCount = 3
        return layer
    }

    var metalLayer: CAMetalLayer? { layer as? CAMetalLayer }

    /// A click stops the show even when the window isn't the key one (after switching desktops, say).
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard let metalLayer else { return }
        let scale = window?.backingScaleFactor ?? 2
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: (newSize.width * scale).rounded(), height: (newSize.height * scale).rounded())
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        setFrameSize(frame.size)
    }
}

/// Covers one whole screen, menu bar included. Takes clicks and keys (so a click or Esc can stop the show).
private final class KaleidoscopeWindow: NSPanel {
    let view = KaleidoscopeView(frame: .zero)
    var onStop: (() -> Void)?
    /// Clicks right after starting don't count (the click that started it, or closing the panel).
    private let opened = CACurrentMediaTime()

    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false   // see KaleidoscopeView.makeBackingLayer
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        level = Self.coverLevel
        // Lives on the desktop it opens on (also one with an app in full screen), and slides away with it.
        collectionBehavior = [.managed, .ignoresCycle, .fullScreenAuxiliary]
        contentView = view
        setFrame(screen.frame, display: false)
    }

    /// Above apps, the Dock, the menu bar and all of Barbeat's other windows (menus still open over it).
    private static let coverLevel = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
    /// While the menu bar is in use: under it, still above apps, the Dock and Barbeat's edge glow.
    private static let underMenuBarLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 2)

    /// The pointer is at the top of the screen (or a menu is open): the menu bar shows over the kaleidoscope.
    var menuBarShowing = false {
        didSet {
            guard menuBarShowing != oldValue else { return }
            level = menuBarShowing ? Self.underMenuBarLevel : Self.coverLevel
        }
    }
    /// When the menu bar stops counting as in use (CACurrentMediaTime), after the pointer leaves it.
    var menuBarShowingUntil: CFTimeInterval = 0

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// Gets the drags, the scrolling and the R and F keys.
    weak var controller: KaleidoscopeController?
    private var pressedAt: NSPoint?
    private var lastPoint = NSPoint.zero
    private var lastTime: TimeInterval = 0
    private var dragging = false

    // A click stops the show; a drag (more than a few points) turns it in 3D instead.
    override func mouseDown(with event: NSEvent) {
        pressedAt = event.locationInWindow
        lastPoint = event.locationInWindow
        lastTime = event.timestamp
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = pressedAt else { return }
        let point = event.locationInWindow
        if !dragging {
            guard hypot(point.x - start.x, point.y - start.y) > 4 else { return }
            dragging = true
            controller?.dragBegan()
        }
        controller?.dragged(dx: point.x - lastPoint.x, dy: point.y - lastPoint.y, dt: event.timestamp - lastTime)
        lastPoint = point
        lastTime = event.timestamp
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            pressedAt = nil
            dragging = false
        }
        if dragging {
            controller?.dragEnded(stillFor: event.timestamp - lastTime)
        } else if pressedAt != nil, CACurrentMediaTime() - opened > 0.6 {
            // With the "?" panel open a click only closes it.
            if controller?.controlsShowing == true { controller?.closeControls() } else { onStop?() }
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if CACurrentMediaTime() - opened > 0.6 { onStop?() }
    }

    override func scrollWheel(with event: NSEvent) {
        controller?.zoom(by: exp(Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.01 : 0.08)))
    }

    override func magnify(with event: NSEvent) {
        controller?.zoom(by: 1 + Double(event.magnification))
    }

    override func keyDown(with event: NSEvent) {
        guard let controller else {
            if event.keyCode == 53 { onStop?() } else { super.keyDown(with: event) }
            return
        }
        if !controller.handleKey(event, in: self) { super.keyDown(with: event) }
    }

    override func cancelOperation(_ sender: Any?) {
        if controller?.controlsShowing == true { controller?.closeControls() } else { onStop?() }
    }
}

/// Receives the screen's frames on its own queue and keeps the newest.
final class KaleidoscopeCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private let queue = DispatchQueue(label: "com.ia.Barbeat.kaleidoscope", qos: .userInteractive)
    private let lock = NSLock()
    private var newest: CVPixelBuffer?
    var onStop: ((Error) -> Void)?

    var latest: CVPixelBuffer? {
        lock.lock(); defer { lock.unlock() }
        return newest
    }

    /// Captures `display` without `window` (the kaleidoscope itself) and without the top `topBand` points (the menu
    /// bar, or the band where it would be), at half the screen's pixels.
    /// The window only shows up in macOS's list a moment after it opens, so this asks a few times.
    /// `alsoWithout`: more windows to leave out, if they're open (the Effects Pad).
    func start(display: CGDirectDisplayID, without window: CGWindowID, alsoWithout: [CGWindowID] = [], topBand: CGFloat,
               frameRate: Int, attempt: Int = 0) {
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { [weak self] content, error in
            DispatchQueue.main.async {
                guard let self else { return }
                guard let content, let scDisplay = content.displays.first(where: { $0.displayID == display }) else {
                    self.onStop?(error ?? NSError(domain: "Barbeat", code: 1,
                                                  userInfo: [NSLocalizedDescriptionKey: "That screen isn't available."]))
                    return
                }
                let mine = content.windows.first(where: { $0.windowID == window })
                if mine == nil, attempt < 5 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        self.start(display: display, without: window, alsoWithout: alsoWithout, topBand: topBand, frameRate: frameRate,
                                   attempt: attempt + 1)
                    }
                    return
                }
                let filter: SCContentFilter
                if let mine {
                    filter = SCContentFilter(display: scDisplay, excludingWindows: [mine] + content.windows.filter { alsoWithout.contains($0.windowID) })
                    if CommandLine.arguments.contains("--verbose") { print("kaleidoscope: capturing everything but itself") }
                } else {
                    if CommandLine.arguments.contains("--verbose") { print("kaleidoscope: capturing everything but Barbeat") }
                    // Not listed yet: leave out all of Barbeat instead (its own visuals then don't show in the pattern).
                    let me = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
                    filter = SCContentFilter(display: scDisplay, excludingApplications: me, exceptingWindows: [])
                }
                let config = SCStreamConfiguration()
                let scale = NSScreen.screens.first { $0.displayID == display }?.backingScaleFactor ?? 1
                // The menu bar stays out of the picture (in display points, measured from the top).
                let band = min(max(0, topBand), CGFloat(scDisplay.height) / 4)
                let source = CGRect(x: 0, y: band, width: CGFloat(scDisplay.width), height: CGFloat(scDisplay.height) - band)
                config.sourceRect = source
                config.width = max(64, Int(source.width * scale / 2))
                config.height = max(64, Int(source.height * scale / 2))
                config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(frameRate))
                config.pixelFormat = kCVPixelFormatType_32BGRA
                config.colorSpaceName = CGColorSpace.sRGB
                config.showsCursor = false
                config.queueDepth = 4
                let stream = SCStream(filter: filter, configuration: config, delegate: self)
                do {
                    try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.queue)
                } catch {
                    self.onStop?(error)
                    return
                }
                self.stream = stream
                stream.startCapture { [weak self] error in
                    guard let error else { return }
                    DispatchQueue.main.async { self?.onStop?(error) }
                }
            }
        }
    }

    func stop() {
        let stream = self.stream
        stream?.stopCapture { _ in withExtendedLifetime(stream) {} }
        self.stream = nil
        lock.lock(); newest = nil; lock.unlock()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        // Frames only come when something changed; "idle" ones carry no picture, so the last one stays.
        guard type == .screen, sampleBuffer.isValid,
              let info = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = info.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let pixels = sampleBuffer.imageBuffer else { return }
        lock.lock(); let first = newest == nil; newest = pixels; lock.unlock()
        if first, CommandLine.arguments.contains("--verbose") {
            print("kaleidoscope: first screen frame \(CVPixelBufferGetWidth(pixels))x\(CVPixelBufferGetHeight(pixels))")
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in self?.onStop?(error) }
    }
}

// MARK: - Drawing off the main thread

/// Draws the kaleidoscope on its own queue. Waiting for the screen to take a frame can stall (for up to a second
/// while macOS switches desktops), and that must never hold up the rest of Barbeat: while a frame is still being
/// drawn (or waiting for a drawable), the next one is skipped.
private final class KaleidoscopeDrawer {
    private let queue = DispatchQueue(label: "com.ia.Barbeat.kaleidoscope.draw", qos: .userInteractive)
    private let lock = NSLock()
    private var busy = false
    /// The last screen frame handed to the renderer (only touched on `queue`).
    private var takenFrame: CVPixelBuffer?
    /// Called on the main thread when the screen kept a frame waiting (seconds waited).
    var onStall: ((Double) -> Void)?

    /// Starts drawing one frame, unless the last one is still on its way. Returns false if it skipped.
    @discardableResult
    func draw(into layer: CAMetalLayer, pixels: CVPixelBuffer?, params: KaleidoscopeRenderer.Params,
              extras: KaleidoscopeRenderer.Extras) -> Bool {
        lock.lock()
        if busy { lock.unlock(); return false }
        busy = true
        lock.unlock()
        queue.async { [self] in
            defer { lock.lock(); busy = false; lock.unlock() }
            guard let renderer = KaleidoscopeRenderer.shared, let commands = renderer.queue.makeCommandBuffer() else { return }
            var params = params
            if let pixels, pixels !== takenFrame {
                takenFrame = pixels
                renderer.take(pixels, commands: commands)
            }
            params.sourceAspect = renderer.pictureAspect
            let asked = CACurrentMediaTime()
            let drawable = layer.nextDrawable()
            let waited = CACurrentMediaTime() - asked
            if waited > 0.2 {
                DispatchQueue.main.async { [weak self] in self?.onStall?(waited) }
            }
            guard let drawable else {
                commands.commit()
                return
            }
            if renderer.hasPicture {
                renderer.encode(into: drawable.texture, params: params, extras: extras, commands: commands)
            } else {
                renderer.clear(drawable.texture, commands: commands)
            }
            commands.present(drawable)
            commands.commit()
        }
        return true
    }

    /// Before a new show: forget the last show's pictures.
    func reset() {
        queue.async { [self] in
            takenFrame = nil
            KaleidoscopeRenderer.shared?.forget()
        }
    }
}

// MARK: - The show

/// Starts and stops the kaleidoscope, and draws it every frame from the render loop.
final class KaleidoscopeController: ObservableObject {
    static let shared = KaleidoscopeController()

    @Published private(set) var running = false
    /// Why the last start didn't work, for the Settings page (nil when fine).
    @Published private(set) var problem: String?
    /// Called when `running` changes (the render loop runs while the kaleidoscope does).
    var onRunningChange: (() -> Void)?

    private let settings = KaleidoscopeSettings.shared
    private var window: KaleidoscopeWindow?
    private var capture: KaleidoscopeCapture?
    /// The camera being mirrored instead of the screen, if any.
    private var camera: CameraCapture.Config?
    private var cameraWarned = false
    private let drawer = KaleidoscopeDrawer()
    private let beat = BeatPulse()
    private var params = KaleidoscopeRenderer.Params()
    private var clock: Double = 0
    private var silence: Double = .infinity
    private var stopping = false
    private var extras = KaleidoscopeRenderer.Extras()
    private let verbose = CommandLine.arguments.contains("--verbose")
    private var lastLog: Double = 0
    private var frames = 0
    private var skipped = 0
    /// The display the show is on, and how tall its menu bar (or the band where it would be) is, in points.
    private var displayID: CGDirectDisplayID = 0
    private var topBand: CGFloat = 0
    /// When the screen capture last broke (it's restarted a few times before the show gives up).
    private var captureFailures: [CFTimeInterval] = []
    private var lastMenuCheck: CFTimeInterval = 0
    private var spaceObserver: NSObjectProtocol?
    /// Whether the show's desktop is the one showing. On another one it rests: no capture, no drawing.
    private var onItsDesktop = true
    // The 3D tube: how it's turned, how fast it still turns after a drag, how near it is (scroll and pinch),
    // and how far the picture is into 3D (0 flat ... 1 tube).
    private var yaw: Float = 0
    private var pitch: Float = 0
    private var yawSpeed: Float = 0
    private var pitchSpeed: Float = 0
    /// How near the tube is (scroll, pinch or the Distance slider): below 1 closer, above farther.
    @Published var nearness: Float = 1
    static let nearnessRange: ClosedRange<Float> = 0.45...2.6
    private var shapeMix: Float = 0
    /// The wander's own clock (Wander speed sets how fast it runs), and how far each stamp has turned.
    private var wanderClock: Double = 0
    private var stampTurn: Float = 0
    /// The twist as it moves with the music: now, which way the last beat threw it, and the beats counted.
    private var twistNow: Float = 0
    private var twistSide: Float = 1
    private var twistBeats = 0
    /// The stamp picture loaded for the show (its settings version), so a new one is loaded once.
    private var loadedStamp: Int?
    /// The "?" panel with the sliders, while it's open.
    private var controls: KaleidoscopeControlsPanel?
    private var dragging = false
    /// R was pressed: turning back to face down the tube.
    private var straightening = false
    /// A tube let go keeps drifting slowly (not while it faces you straight).
    private var drifts = false
    private var lastDesktopCheck: CFTimeInterval = 0
    /// Set by the render loop: on battery the screen is captured at 30 frames a second instead of 60.
    var onBattery = false

    /// Its display is gone: hidden until it's back.
    private var waiting = false

    private init() {
        DisplayOutput.shared.onChange.append { [weak self] in self?.displaysChanged() }
        drawer.onStall = { [weak self] waited in self?.stalled(waited: waited) }
    }

    private func measure(_ screen: NSScreen) {
        displayID = screen.displayID
        // The menu bar's height here; without one (it hides itself, or an app is in full screen) the band around the
        // notch, and at least a standard menu bar's height, since the menu bar can still slide in.
        topBand = max(OverlayWindow.menuBarHeight(on: screen) ?? 0, screen.safeAreaInsets.top.rounded(.up),
                      NSStatusBar.system.thickness)
        params.aspect = Float(screen.frame.width / max(1, screen.frame.height))
        params.sourceAspect = params.aspect
    }

    private func setWaiting(_ on: Bool) {
        waiting = on
        if DisplayOutput.shared.waiting != on { DisplayOutput.shared.waiting = on }
    }

    /// Displays came or went, or another was chosen: move the show, or hide it until its display is back.
    private func displaysChanged() {
        guard running, let window else { return }
        switch DisplayOutput.shared.move(from: displayID, frame: window.frame, waiting: waiting) {
        case .stay: return
        case .wait:
            guard !waiting else { return }
            kaleidoscopeLog.notice("its display is gone: waiting")
            closeControls()
            window.orderOut(nil)
            capture?.stop()
            capture = nil
            setWaiting(true)
        case .to(let screen):
            kaleidoscopeLog.notice("moving to display \(screen.displayID, privacy: .public)")
            closeControls()
            capture?.stop()
            capture = nil
            captureFailures = []
            measure(screen)
            setWaiting(false)
            onItsDesktop = true
            let key = window.isKeyWindow
            openWindow(on: screen)
            if !key { NSApp.windows.first { $0 is EffectsPadPanel && $0.isVisible }?.makeKey() }
            window.orderOut(nil)
            startCapture()
        }
        EffectsPadWindow.keepInFront()
    }

    /// Starts the show on the display chosen on the Effects Pad, or the one the pointer is on. Asks for Screen Recording first if needed.
    func start() {
        guard !running else { return }
        guard KaleidoscopeRenderer.shared != nil else {
            problem = "This Mac's graphics couldn't start the kaleidoscope."
            return
        }
        camera = PictureChoice.camera(settings: .shared)
        if let camera {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized:
                break
            case .notDetermined:
                CameraAccess.ask { [weak self] allowed in
                    self?.problem = allowed ? nil : "Barbeat needs camera access to mirror \(camera.name)."
                }
                problem = "Allow the camera, then start the kaleidoscope again."
                return
            default:
                problem = "Barbeat needs camera access to mirror \(camera.name). Allow it under Privacy & Security › Camera, or watch the screen instead."
                return
            }
        } else if !CGPreflightScreenCaptureAccess() {
            let alert = NSAlert()
            alert.messageText = "Let Barbeat see your screen for the kaleidoscope?"
            alert.informativeText = """
                The kaleidoscope mirrors what's on your screen, so Barbeat needs to see it. Each frame goes straight to the graphics chip and is thrown away: nothing is recorded, saved or sent.

                Next, macOS asks you to allow Barbeat under Screen & System Audio Recording. Then start the kaleidoscope again.
                """
            alert.addButton(withTitle: "Continue")
            alert.addButton(withTitle: "Not Now")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn { CGRequestScreenCaptureAccess() }
            problem = CGPreflightScreenCaptureAccess() ? nil : "Barbeat needs Screen Recording for the kaleidoscope."
            return
        }
        problem = nil
        guard let screen = DisplayOutput.shared.startScreen else { return }

        // Close the menu bar panel if it's open, so the click that closes it doesn't stop the show.
        NSApp.windows.filter { $0.isVisible && $0.className.contains("MenuBarExtra") }.forEach { $0.orderOut(nil) }

        params = KaleidoscopeRenderer.Params()
        measure(screen)
        setWaiting(false)
        params.fade = 0
        let tube = settings.shape == .tube
        shapeMix = tube ? 1 : 0
        yaw = tube ? 0.55 : 0
        pitch = tube ? -0.3 : 0
        yawSpeed = 0
        pitchSpeed = 0
        nearness = 1
        dragging = false
        straightening = false
        drifts = tube
        beat.reset()
        drawer.reset()
        clock = 0
        frames = 0
        skipped = 0
        captureFailures = []
        stopping = false
        onItsDesktop = true
        cameraWarned = false
        wanderClock = 0
        stampTurn = 0
        twistNow = Float(settings.twist)
        loadStampIfNeeded()
        NSApp.activate(ignoringOtherApps: true)
        openWindow(on: screen)
        startCapture()
        // Switching desktops: keep the show in front and the keys coming to it (another app becomes active there).
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.spaceChanged()
        }
        running = true
        onRunningChange?()
        kaleidoscopeLog.notice("started on display \(self.displayID, privacy: .public), menu bar band \(Double(self.topBand), privacy: .public) pt")
        if verbose { print("kaleidoscope: started on display \(screen.displayID), \(settings.segments) mirrors, menu bar band \(topBand) pt") }
    }

    /// Fades out, then closes.
    func stop() {
        guard running, !stopping else { return }
        stopping = true
    }

    private func openWindow(on screen: NSScreen) {
        let window = KaleidoscopeWindow(screen: screen)
        window.onStop = { [weak self] in self?.stop() }
        window.controller = self
        self.window = window
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    private func startCapture() {
        guard let window else { return }
        if let camera {
            // The camera is shared with Screen colors; the show just asks for every frame.
            CameraCapture.shared.use(.show, camera)
            return
        }
        capture?.stop()
        let capture = KaleidoscopeCapture()
        capture.onStop = { [weak self, weak capture] error in
            guard let self, let capture, capture === self.capture else { return }
            self.captureBroke(error)
        }
        self.capture = capture
        capture.start(display: displayID, without: CGWindowID(window.windowNumber),
                      alsoWithout: EffectsPadWindow.windowID.map { [$0] } ?? [], topBand: topBand,
                      frameRate: onBattery ? 30 : 60)
    }

    /// The screen capture stopped by itself: start it again, unless it keeps breaking.
    private func captureBroke(_ error: Error) {
        guard running, !stopping, onItsDesktop else { return }
        let now = CACurrentMediaTime()
        captureFailures = captureFailures.filter { now - $0 < 10 } + [now]
        kaleidoscopeLog.error("screen capture stopped (\(self.captureFailures.count, privacy: .public) in 10 s): \(error.localizedDescription, privacy: .public)")
        if verbose { print("kaleidoscope: screen capture stopped: \(error.localizedDescription)") }
        guard captureFailures.count <= 3 else {
            problem = "The screen capture stopped: \(error.localizedDescription)"
            finish()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.running, !self.stopping, self.onItsDesktop else { return }
            self.startCapture()
        }
    }

    /// Another desktop: the show stays on its own one. While another shows, it rests (no capture, no drawing);
    /// back on its desktop it captures again and takes the keys (Esc). Barbeat isn't made the active app here,
    /// which could pull you to another desktop.
    private func spaceChanged() {
        guard running, !waiting, let window else { return }
        lastDesktopCheck = CACurrentMediaTime()
        let here = window.isOnActiveSpace
        guard here != onItsDesktop else { return }
        onItsDesktop = here
        kaleidoscopeLog.notice("\(here ? "back on its desktop" : "another desktop: resting", privacy: .public)")
        if verbose { print("kaleidoscope: \(here ? "back on its desktop" : "another desktop: resting")") }
        if here {
            startCapture()
            window.makeKey()
        } else {
            capture?.stop()
            capture = nil
            if camera != nil { CameraCapture.shared.use(.show, nil) }
        }
    }

    /// The camera the show mirrors went away, or can't be read: say so on the Settings page (the show stays up).
    private func checkCamera() {
        guard camera != nil, !cameraWarned else { return }
        let text: String?
        switch CameraCapture.shared.state {
        case .missing(let name): text = "\(name) isn't connected, so there's nothing to mirror."
        case .waiting(let name): text = "No picture is coming from \(name)."
        case .failed(let message): text = message
        case .denied, .needsPermission: text = "Barbeat needs camera access to mirror the camera."
        default: text = nil
        }
        if let text {
            cameraWarned = true
            problem = text
            kaleidoscopeLog.notice("camera: \(text, privacy: .public)")
        }
    }

    /// The screen kept a frame waiting: macOS holds the frames while it switches desktops. The show skips frames
    /// meanwhile and carries on by itself; this only notes it.
    private func stalled(waited: Double) {
        guard running else { return }
        kaleidoscopeLog.notice("the screen held its frames for \(waited, format: .fixed(precision: 2), privacy: .public) s")
        if verbose { print(String(format: "kaleidoscope: the screen held its frames for %.2f s", waited)) }
    }

    /// Like a full-screen app: pointing at the top of the screen brings the menu bar back; it goes again once the
    /// pointer leaves it and no menu is open.
    private func updateMenuBar(_ window: KaleidoscopeWindow, now: CFTimeInterval) {
        let pointer = NSEvent.mouseLocation, f = window.frame
        let inBar = pointer.x >= f.minX && pointer.x <= f.maxX && pointer.y <= f.maxY + 1 && pointer.y >= f.maxY - topBand - 2
        if inBar && (window.menuBarShowing || pointer.y >= f.maxY - 2) {
            window.menuBarShowingUntil = now + 0.6
        } else if now < window.menuBarShowingUntil, now - lastMenuCheck > 0.25 {
            // Still showing: keep it while a menu or Barbeat's panel is open (looked up a few times a second).
            lastMenuCheck = now
            let panelOpen = NSApp.windows.contains { $0.isVisible && $0.className.contains("MenuBarExtra") }
            if panelOpen || OverlayWindow.otherAppMenuIsOpen() { window.menuBarShowingUntil = now + 0.5 }
        }
        window.menuBarShowing = now < window.menuBarShowingUntil
    }

    /// Every frame from the render loop: moves the pattern with the music and draws it.
    func tick(analyzer: SpectrumAnalyzer, sound: Float, colors: FrameColors, tempo: BeatTracker, dt: Double) {
        guard running, let window, KaleidoscopeRenderer.shared != nil else { return }
        // Now and then, look whether its desktop is showing (in case a desktop switch went unannounced).
        let now = CACurrentMediaTime()
        if now - lastDesktopCheck > 1 { spaceChanged() }
        guard onItsDesktop, !waiting else {
            // Stopped from another desktop: nothing to fade, it isn't showing.
            if stopping { finish() }
            return
        }
        clock += dt
        silence = sound > 0.0005 ? 0 : silence + dt
        let playing = silence < 1.2
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let value = beat.frame(kick: analyzer.mid.kick, intensity: analyzer.mid.pulse, playing: playing,
                               reduceMotion: reduceMotion, dt: dt, tempo: tempo)
        let dtf = Float(dt), t = Float(clock)
        let loud = min(1, analyzer.mid.pulse)

        // Fade in at the start (half a second) and out when stopping (a third of one).
        params.fade = stopping ? max(0, params.fade - dtf * 3) : min(1, params.fade + dtf * 2)
        if stopping, params.fade <= 0 {
            finish()
            return
        }
        updateMenuBar(window, now: CACurrentMediaTime())
        // Turning: with a steady tempo, one wedge every bar (four beats) at the middle setting, a bit faster when
        // the music is loud; without one, a slow drift that speeds up with the music.
        let spin = Float(settings.spin) * (reduceMotion ? 0.3 : 1)
        let wedge = 2 * Float.pi / Float(settings.segments)
        let speed: Float = tempo.confidence >= BeatTracker.sure && tempo.bpm > 0
            ? wedge / (4 * 60 / tempo.bpm) * spin * 2 * (0.6 + 0.6 * loud)
            : spin * (0.08 + 0.7 * loud)
        params.rotation = (params.rotation + dtf * speed).truncatingRemainder(dividingBy: 2 * .pi)
        // Beats zoom in a little, push the tunnel on and bend the crystal.
        let zoomTarget = 1 + (reduceMotion ? 0 : Float(settings.beatZoom) * 0.24 * value)
        params.zoom += (zoomTarget - params.zoom) * min(1, dtf * 14)
        params.travel += dtf * (0.04 + 0.9 * value * (reduceMotion ? 0.3 : 1)) * (0.3 + Float(settings.spin))
        params.travel = params.travel.truncatingRemainder(dividingBy: 1000)
        params.fold = 0.35 + 0.25 * sin(t * 0.11) + 0.12 * value
        params.segments = Float(settings.segments)
        params.pattern = Float(KaleidoscopePattern.allCases.firstIndex(of: settings.pattern) ?? 1)
        params.time = t
        params.beat = value
        params.vivid = settings.colors == .natural ? 0 : Float(settings.vividLevel)
        params.tint = settings.colors == .barbeat ? 1 : 0
        params.flower = settings.flower ? Float(settings.flowerLevel) : 0
        params.glow = settings.glow ? Float(settings.glowLevel) : 0
        // The stamp: grows on the beat, each copy turning in place.
        loadStampIfNeeded()
        let stampAspect = KaleidoscopeRenderer.shared?.stampAspect
        params.stampOpacity = settings.stamp && stampAspect != nil ? Float(settings.stampOpacity) : 0
        params.stampAspect = stampAspect ?? 1
        params.stampSize = Float(settings.stampSize) * (1 + (reduceMotion ? 0 : 0.45 * Float(settings.stampPulse) * value))
        params.stampDistance = Float(settings.stampDistance)
        stampTurn = (stampTurn + dtf * Float(settings.stampSpin) * 2.2 * (reduceMotion ? 0.3 : 1))
            .truncatingRemainder(dividingBy: 2 * .pi)
        params.stampTurn = stampTurn
        params.stampTint = Float(settings.stampTint)
        params.scale = Float(settings.zoom)
        // Twist with the music: each beat throws the spiral the other way, and it sways with the loudness.
        if beat.beats != twistBeats {
            twistBeats = beat.beats
            twistSide = -twistSide
        }
        let react = Float(settings.twistBeat) * (reduceMotion ? 0.3 : 1)
        let twistGoal = Float(settings.twist)
            + react * (0.9 * value * twistSide + 0.35 * loud * sin(t * 0.6))
        twistNow += (twistGoal - twistNow) * min(1, dtf * 10)
        params.twist = twistNow
        // 3D: eases toward the chosen shape; a tube let go keeps turning, slowing to a gentle drift.
        shapeMix += ((settings.shape == .tube ? 1 : 0) - shapeMix) * min(1, dtf * 4)
        if straightening {
            let yawGoal = (yaw / .pi).rounded() * .pi, pitchGoal = (pitch / .pi).rounded() * .pi
            yaw += (yawGoal - yaw) * min(1, dtf * 4)
            pitch += (pitchGoal - pitch) * min(1, dtf * 4)
            yawSpeed = 0
            pitchSpeed = 0
            if abs(yawGoal - yaw) < 0.002, abs(pitchGoal - pitch) < 0.002 { straightening = false }
        } else if !dragging {
            yaw += yawSpeed * dtf
            pitch += pitchSpeed * dtf
            let keep = exp(-dtf * 1.1)
            let drift: Float = drifts && settings.shape == .tube && !reduceMotion
                ? 0.18 * Float(settings.spin) * (yawSpeed < 0 ? -1 : 1) : 0
            yawSpeed = drift + (yawSpeed - drift) * keep
            pitchSpeed *= keep
        }
        yaw = yaw.truncatingRemainder(dividingBy: 2 * .pi)
        pitch = pitch.truncatingRemainder(dividingBy: 2 * .pi)
        params.shape = shapeMix
        params.yaw = yaw
        params.pitch = pitch
        params.distance = KaleidoscopeRenderer.tubeDistance(yaw: yaw, pitch: pitch, nearness: nearness)
        wanderClock += dt * settings.wanderSpeed
        if settings.wander {
            let w = Float(wanderClock)
            params.center = SIMD2(0.5 + 0.22 * sin(w * 0.071) * cos(w * 0.023), 0.5 + 0.18 * sin(w * 0.053 + 1.3))
        } else {
            params.center += (SIMD2(0.5, 0.5) - params.center) * min(1, dtf * 2)
        }

        // Barbeat's colors and the spectrum (32 bands: quick to open, slower to close).
        for (i, u) in [0, 1.0 / 3, 2.0 / 3, 1].enumerated() {
            let c = colors.gradient.color(at: CGFloat(u))
            extras.palette[i] = SIMD4(Float(c.r), Float(c.g), Float(c.b), 1)
        }
        let levels = analyzer.mid.levels
        let count = KaleidoscopeRenderer.bandCount
        for i in 0..<count {
            var level: Float = 0
            if !levels.isEmpty {
                let from = i * levels.count / count, to = max(from + 1, (i + 1) * levels.count / count)
                level = levels[from..<min(to, levels.count)].max() ?? 0
            }
            let old = extras.bands[i]
            extras.bands[i] = old + (level - old) * (level > old ? 0.6 : 0.15)
        }

        guard let metalLayer = window.view.metalLayer else { return }
        if camera != nil, Int(clock * 2) != Int((clock - dt) * 2) { checkCamera() }
        let pixels = camera != nil ? CameraCapture.shared.latestFrame : capture?.latest
        if drawer.draw(into: metalLayer, pixels: pixels, params: params, extras: extras) {
            frames += 1
        } else {
            skipped += 1
        }
        if verbose, clock - lastLog >= 1 {
            lastLog = clock
            print(String(format: "kaleidoscope: %d frames (%d skipped), %@, beat %.2f, zoom %.3f, tempo %.1f BPM (sure %.2f), beats %d%@",
                         frames, skipped, settings.pattern.rawValue, value, params.zoom, tempo.bpm, tempo.confidence, beat.beats,
                         window.menuBarShowing ? ", menu bar showing" : ""))
        }
    }

    // MARK: Turning it by hand

    /// A drag started on the show: a flat kaleidoscope becomes the 3D tube.
    func dragBegan() {
        dragging = true
        straightening = false
        yawSpeed = 0
        pitchSpeed = 0
        if settings.shape == .flat { settings.shape = .tube }
    }

    /// The pointer moved by (dx, dy) points (up is positive) in `dt` seconds: the tube turns with it.
    func dragged(dx: CGFloat, dy: CGFloat, dt: Double) {
        let perPoint: Float = 0.0055
        let turnYaw = Float(dx) * perPoint, turnPitch = -Float(dy) * perPoint
        yaw += turnYaw
        pitch += turnPitch
        if dt > 0.001 {
            yawSpeed = yawSpeed * 0.6 + turnYaw / Float(dt) * 0.4
            pitchSpeed = pitchSpeed * 0.6 + turnPitch / Float(dt) * 0.4
        }
    }

    /// Let go: it keeps turning the way it was thrown (not if the pointer had stopped first).
    func dragEnded(stillFor: Double) {
        dragging = false
        drifts = true
        if stillFor > 0.08 {
            yawSpeed = 0
            pitchSpeed = 0
        }
        yawSpeed = max(-6, min(6, yawSpeed))
        pitchSpeed = max(-6, min(6, pitchSpeed))
    }

    /// Scroll or pinch; `factor` above 1 is closer. The tube comes nearer, a flat kaleidoscope zooms in.
    func zoom(by factor: Double) {
        guard factor.isFinite, factor > 0 else { return }
        if settings.shape == .tube {
            nearness = min(Self.nearnessRange.upperBound, max(Self.nearnessRange.lowerBound, nearness / Float(factor)))
        } else {
            let range = KaleidoscopeSettings.zoomRange
            settings.zoom = min(range.upperBound, max(range.lowerBound, settings.zoom / factor))
        }
    }

    /// R: the tube turns back to face down its middle.
    func straighten() {
        straightening = true
        drifts = false
    }

    /// F: between flat and the 3D tube (the tube swings into view).
    func toggleShape() {
        settings.shape = settings.shape == .flat ? .tube : .flat
        if settings.shape == .tube {
            straightening = false
            drifts = true
            yawSpeed = 0.9
            pitchSpeed = -0.4
        }
    }

    /// Loads the stamp picture when it changed (or for the first show).
    private func loadStampIfNeeded() {
        guard loadedStamp != settings.stampVersion, let renderer = KaleidoscopeRenderer.shared else { return }
        loadedStamp = settings.stampVersion
        renderer.setStamp(settings.stampName == nil ? nil : KaleidoscopeStamp.image(at: KaleidoscopeStamp.storedURL))
    }

    // MARK: The "?" panel

    var controlsShowing: Bool { controls?.isVisible == true }

    /// ?: opens or closes the panel with the sliders, at the right of the show's screen.
    func toggleControls() {
        if controlsShowing {
            closeControls()
            return
        }
        guard let window, let screen = window.screen else { return }
        let panel = controls ?? KaleidoscopeControlsPanel(settings: settings, controller: self)
        panel.onKey = { [weak self, weak window] event in
            guard let self else { return false }
            return window.map { self.handleKey(event, in: $0) } ?? false
        }
        controls = panel
        panel.place(on: screen)
        panel.orderFrontRegardless()
        kaleidoscopeLog.notice("controls opened at level \(panel.level.rawValue, privacy: .public) (show at \(window.level.rawValue, privacy: .public)), \(Int(panel.frame.width), privacy: .public)x\(Int(panel.frame.height), privacy: .public) pt, visible \(panel.isVisible, privacy: .public)")
    }

    func closeControls() {
        controls?.orderOut(nil)
        window?.makeKey()
    }

    /// Keys while the show (or its panel) is in front. Returns false for keys it doesn't use.
    fileprivate func handleKey(_ event: NSEvent, in window: KaleidoscopeWindow) -> Bool {
        if event.keyCode == 53 {   // Esc: closes the panel first, then the show
            controlsShowing ? closeControls() : stop()
            return true
        }
        // ? (or / without Shift) opens and closes the panel.
        if let typed = event.characters, typed == "?" || typed == "/" {
            kaleidoscopeLog.notice("? pressed")
            toggleControls()
            return true
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "r": straighten()
        case "f": toggleShape()
        // H and the number keys are the Effects Pad's.
        case let key? where key == "h" || Int(key) != nil: return EffectsController.shared.handleKey(event)
        default: return false
        }
        return true
    }

    /// Takes everything down at once.
    private func finish() {
        controls?.orderOut(nil)
        controls = nil
        capture?.stop()
        capture = nil
        if camera != nil { CameraCapture.shared.use(.show, nil) }
        camera = nil
        window?.orderOut(nil)
        window = nil
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        spaceObserver = nil
        stopping = false
        setWaiting(false)
        guard running else { return }
        running = false
        onRunningChange?()
        kaleidoscopeLog.notice("stopped after \(self.frames, privacy: .public) frames (\(self.skipped, privacy: .public) skipped)")
        if verbose { print("kaleidoscope: stopped after \(frames) frames, \(skipped) skipped") }
    }
}

// MARK: - The panel row

/// The Kaleidoscope row in the menu bar panel.
struct KaleidoscopeRow: View {
    @ObservedObject var controller: KaleidoscopeController
    @ObservedObject var settings: KaleidoscopeSettings

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "circle.hexagongrid")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(controller.running ? Color.accentColor : Color.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text("Kaleidoscope").font(.callout)
                Text(controller.running ? "Press ? for sliders. Drag to turn it in 3D, scroll to zoom. Click or Esc stops it."
                                        : "Show mode · \(settings.summary)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button("Options…") { SettingsWindow.show(.kaleidoscope) }
                .controlSize(.small)
            Button(controller.running ? "Stop" : "Start") {
                controller.running ? controller.stop() : controller.start()
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
        .help("Turns your screen into a kaleidoscope that moves with the music")
    }
}

// MARK: - The Settings page

struct KaleidoscopePage: View {
    @ObservedObject var settings: KaleidoscopeSettings
    @ObservedObject var controller: KaleidoscopeController

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 12) {
                Button(controller.running ? "Stop" : "Start Kaleidoscope") {
                    controller.running ? controller.stop() : controller.start()
                }
                .controlSize(.large)
                Text("Press ? while it runs for sliders. Drag to turn it in 3D, scroll or pinch to zoom. Click or press Esc to stop.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                if controller.running { TempoBadge() }
            }
            if let problem = controller.problem {
                Text(problem).font(.callout).foregroundStyle(.orange)
            }
            SettingsSection("Pattern", caption: settings.pattern.help) {
                Picker("Pattern", selection: $settings.pattern) {
                    ForEach(KaleidoscopePattern.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            SettingsSection("Shape", caption: settings.shape.help) {
                Picker("Shape", selection: $settings.shape) {
                    ForEach(KaleidoscopeShape.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            SettingsSection("Size and twist", caption: "Zoom out to see much more of the pattern, like a giant canvas (great on an ultrawide screen); scrolling or pinching while it runs does the same. Twist turns the wedges into a spiral; Twist on beat makes it swing with the music.") {
                SettingsSlider("Zoom out", value: $settings.zoom, in: KaleidoscopeSettings.zoomRange,
                               text: String(format: "%.1f×", settings.zoom))
                SettingsSlider("Twist", value: $settings.twist, in: -1...1,
                               text: abs(settings.twist) < 0.03 ? "None" : "\(Int((settings.twist * 100).rounded()))%")
                SettingsSlider("Twist on beat", value: $settings.twistBeat, in: 0...1, text: percentText(settings.twistBeat))
                    .help("Each beat throws the spiral one way, then the other, and it sways with how loud the music is.")
            }
            SettingsSection("Colors") {
                Picker("Colors", selection: $settings.colors) {
                    ForEach(KaleidoscopeColors.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                if settings.colors != .natural {
                    SettingsSlider("Vivid", value: $settings.vividLevel, in: 0...2, text: percentText(settings.vividLevel, off: "Plain"))
                }
                Toggle("Music flower: the spectrum in Barbeat's colors, opening with the sound", isOn: $settings.flower)
                    .toggleStyle(.checkbox)
                SettingsSlider("Flower strength", value: $settings.flowerLevel, in: 0...2, text: percentText(settings.flowerLevel))
                    .disabled(!settings.flower)
                Toggle("Glow that swells on the beat", isOn: $settings.glow)
                    .toggleStyle(.checkbox)
                SettingsSlider("Glow strength", value: $settings.glowLevel, in: 0...2, text: percentText(settings.glowLevel))
                    .disabled(!settings.glow)
            }
            SettingsSection("Your picture", caption: "Your own picture, once in every wedge: the mirrors repeat it around the middle, every other copy flipped. A PNG with see-through parts works best (a heart, a star, a logo); your screen shows through around it. It pulses on the beat, can spin, and in the tunnel flows toward you.") {
                KaleidoscopeStampControls(settings: settings)
            }
            SettingsSection("Mirrors", caption: "How many mirrored wedges make the circle.") {
                Picker("Mirrors", selection: $settings.segments) {
                    ForEach(KaleidoscopeSettings.segmentChoices, id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            SettingsSection("Motion", caption: "It follows the music's tempo: at the middle setting it turns one wedge every bar, and every beat zooms in a little (and pushes the tunnel on).") {
                SettingsSlider("Turning", value: $settings.spin, in: 0...1, text: "\(Int((settings.spin * 100).rounded()))%")
                SettingsSlider("Beat zoom", value: $settings.beatZoom, in: 0...1,
                               text: "\(Int((settings.beatZoom * 100).rounded()))%")
                Toggle("Wander slowly across the screen", isOn: $settings.wander)
                    .toggleStyle(.checkbox)
                    .help("The middle of the pattern drifts over your screen, so the picture keeps changing.")
                SettingsSlider("Wander speed", value: $settings.wanderSpeed, in: 0...3,
                               text: String(format: "%.1f×", settings.wanderSpeed))
                    .disabled(!settings.wander)
                Button("Reset Sliders") { settings.resetSliders() }
                    .help("Puts every slider back to how it started. The pattern, shape, mirrors, colors and picture stay.")
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                note("It covers the whole screen the pointer is on, menu bar included. Point at the top of the screen to bring the menu bar back. Barbeat's edge glow is mirrored in too.")
                note("It stays on the desktop you start it on. Other desktops look as usual, and the show picks up again when you come back.")
                note("It mirrors the same picture as Screen colors: your screen, or the camera or capture device chosen under Screen colors › What it watches (an HDMI capture device makes a console or Apple TV the kaleidoscope).")
                note("Watching the screen needs Screen Recording (the same permission as Screen colors); a camera needs camera access. Frames go straight to the graphics chip and are thrown away: nothing is recorded, saved or sent. Copy-protected video shows as black.")
                note("While it runs: press ? for a panel of sliders that change it live (? or Esc closes it). Drag to turn it in 3D (a flat one becomes the tube), let go to set it spinning, scroll or pinch to zoom. R turns the tube back to face you; F switches between flat and the tube. Drop a picture on it to make it your picture.")
                note("With Reduce motion on it turns slowly and doesn't zoom.")
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
