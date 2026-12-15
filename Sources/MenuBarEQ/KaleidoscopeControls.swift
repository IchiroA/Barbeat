// Barbeat, a light show for the Mac's menu bar · @IchiroA · MIT License
import SwiftUI
import AppKit
import Metal
import ImageIO
import UniformTypeIdentifiers

// The kaleidoscope's stamp (your own picture, ideally a PNG with see-through parts, repeated once in every wedge)
// and the "?" panel: sliders for the whole design, floating over the show while it runs.

// MARK: - The stamp picture

enum KaleidoscopeStamp {
    /// Barbeat's own copy of the chosen picture (so it still works if the original moves or goes).
    static var storedURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        // Test copies (com.ia.MenuBarEQ.test) keep theirs apart, like their settings.
        let folder = Bundle.main.bundleIdentifier?.hasSuffix(".test") == true ? "Barbeat Test" : "Barbeat"
        return support.appendingPathComponent(folder, isDirectory: true)
            .appendingPathComponent("Kaleidoscope image.png")
    }

    /// The longest side kept: plenty for a stamp, and quick to load.
    static let maxSide = 1024

    /// The picture at `url`, made no bigger than `maxSide`.
    static func image(at url: URL) -> CGImage? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,   // photos turned the way they were taken
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Copies the picture at `url` as Barbeat's stamp. Returns why not, if it can't.
    static func store(from url: URL) -> String? {
        guard let image = image(at: url) else { return "\(url.lastPathComponent) isn't a picture Barbeat can read." }
        let target = storedURL
        do {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            return "Barbeat couldn't save the picture: \(error.localizedDescription)"
        }
        guard let destination = CGImageDestinationCreateWithURL(target as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return "Barbeat couldn't save the picture." }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? nil : "Barbeat couldn't save the picture."
    }

    /// The picture as a texture for the shader: premultiplied RGBA, with smaller versions (so it stays smooth small).
    static func texture(of image: CGImage, device: MTLDevice, queue: MTLCommandQueue) -> MTLTexture? {
        let width = image.width, height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                        | CGBitmapInfo.byteOrder32Big.rawValue),
              let bytes = { () -> UnsafeMutableRawPointer? in
                  context.clear(CGRect(x: 0, y: 0, width: width, height: height))
                  context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                  return context.data
              }()
        else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height,
                                                                  mipmapped: true)
        descriptor.usage = [.shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: width * 4)
        if let commands = queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
            commands.commit()
            commands.waitUntilCompleted()
        }
        return texture
    }

    /// Asks for a picture (over the show, if it runs) and makes it the stamp. `done` gets why not, if it didn't.
    static func choose(done: @escaping (String?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose a picture for the kaleidoscope. A PNG with see-through parts works best."
        panel.prompt = "Use Picture"
        // Above the show, which covers the whole screen.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3)
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            done(KaleidoscopeSettings.shared.useStamp(from: url))
        }
    }
}

// MARK: - Controls shared by the panel and the Settings page

/// The stamp's controls: choose or remove the picture, and its sliders.
struct KaleidoscopeStampControls: View {
    @ObservedObject var settings: KaleidoscopeSettings
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let name = settings.stampName {
                HStack(spacing: 8) {
                    Toggle("Show \(name)", isOn: $settings.stamp)
                        .toggleStyle(.checkbox)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    Button("Change…") { choose() }.controlSize(.small)
                    Button("Remove") { settings.removeStamp() }.controlSize(.small)
                }
                Group {
                    SettingsSlider("Size", value: $settings.stampSize, in: KaleidoscopeSettings.stampSizeRange,
                                   text: "\(Int((settings.stampSize * 100).rounded()))%")
                    SettingsSlider("Distance", value: $settings.stampDistance, in: KaleidoscopeSettings.stampDistanceRange,
                                   text: settings.stampDistance < 0.01 ? "Middle" : "\(Int((settings.stampDistance * 100).rounded()))%")
                    SettingsSlider("Spin", value: $settings.stampSpin, in: -1...1,
                                   text: abs(settings.stampSpin) < 0.03 ? "None" : "\(Int((settings.stampSpin * 100).rounded()))%")
                    SettingsSlider("Beat pulse", value: $settings.stampPulse, in: 0...1,
                                   text: "\(Int((settings.stampPulse * 100).rounded()))%")
                    SettingsSlider("Opacity", value: $settings.stampOpacity, in: 0...1,
                                   text: "\(Int((settings.stampOpacity * 100).rounded()))%")
                    SettingsSlider("Color", value: $settings.stampTint, in: 0...1,
                                   text: settings.stampTint < 0.03 ? "Its own" : settings.stampTint > 0.97 ? "Barbeat's"
                                       : "\(Int((settings.stampTint * 100).rounded()))%")
                }
                .disabled(!settings.stamp)
            } else {
                HStack(spacing: 8) {
                    Button("Choose Picture…") { choose() }
                    Text("or drop one on the running kaleidoscope.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let problem {
                Text(problem).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func choose() {
        KaleidoscopeStamp.choose { problem = $0 }
    }
}

extension KaleidoscopeSettings {
    /// A slider for an option that can be off: 0 turns it off, anything else turns it on at that strength.
    func strength(_ on: ReferenceWritableKeyPath<KaleidoscopeSettings, Bool>,
                  _ level: ReferenceWritableKeyPath<KaleidoscopeSettings, Double>) -> Binding<Double> {
        Binding(get: { self[keyPath: on] ? self[keyPath: level] : 0 },
                set: { value in
                    self[keyPath: on] = value > 0.02
                    if value > 0.02 { self[keyPath: level] = value }
                })
    }
}

func percentText(_ value: Double, off: String = "Off") -> String {
    value < 0.02 ? off : "\(Int((value * 100).rounded()))%"
}

// MARK: - The "?" panel

/// The sliders, in a small dark panel floating over the show (press ? to open or close it).
final class KaleidoscopeControlsPanel: NSPanel {
    /// Above the show (statusBar + 1) and the menu bar.
    static let aboveShow = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)

    /// The show's keys (?, Esc, R, F) also work while the panel has them. Returns false for others.
    var onKey: ((NSEvent) -> Bool)?

    init(settings: KaleidoscopeSettings, controller: KaleidoscopeController) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 380, height: 600),
                   styleMask: [.titled, .closable, .utilityWindow, .hudWindow, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        title = "Kaleidoscope"
        // Above the show (and the menu bar, which the show covers).
        level = Self.aboveShow
        collectionBehavior = [.managed, .ignoresCycle, .fullScreenAuxiliary]
        // (Not isFloatingPanel: setting it puts the level back to .floating, under the show.)
        becomesKeyOnlyIfNeeded = true   // dragging a slider leaves the keys with the show
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .utilityWindow
        let host = NSHostingView(rootView: KaleidoscopeControlsView(settings: settings, controller: controller))
        host.sizingOptions = [.intrinsicContentSize]
        contentView = host
    }

    /// At the right of `screen`, halfway down.
    func place(on screen: NSScreen) {
        if let host = contentView { setContentSize(host.fittingSize) }
        // Always above the show, whatever else changed the level.
        level = Self.aboveShow
        let f = screen.frame
        setFrameOrigin(NSPoint(x: f.maxX - frame.width - 40, y: (f.midY - frame.height / 2).rounded()))
    }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }

    override func cancelOperation(_ sender: Any?) {
        orderOut(nil)
    }
}

struct KaleidoscopeControlsView: View {
    @ObservedObject var settings: KaleidoscopeSettings
    @ObservedObject var controller: KaleidoscopeController

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            row("Pattern") {
                Picker("Pattern", selection: $settings.pattern) {
                    ForEach(KaleidoscopePattern.allCases) { Text($0.title).tag($0) }
                }
            }
            row("Shape") {
                Picker("Shape", selection: $settings.shape) {
                    ForEach(KaleidoscopeShape.allCases) { Text($0.title).tag($0) }
                }
            }
            row("Mirrors") {
                Picker("Mirrors", selection: $settings.segments) {
                    ForEach(KaleidoscopeSettings.segmentChoices, id: \.self) { Text("\($0)").tag($0) }
                }
            }
            section("Motion") {
                SettingsSlider("Turning", value: $settings.spin, in: 0...1, text: percentText(settings.spin, off: "Still"))
                SettingsSlider("Beat zoom", value: $settings.beatZoom, in: 0...1, text: percentText(settings.beatZoom))
                SettingsSlider("Wander", value: settings.strength(\.wander, \.wanderSpeed), in: 0...3,
                               text: settings.wander ? String(format: "%.1f×", settings.wanderSpeed) : "Off")
                SettingsSlider("Twist", value: $settings.twist, in: -1...1,
                               text: abs(settings.twist) < 0.03 ? "None" : "\(Int((settings.twist * 100).rounded()))%")
                SettingsSlider("Twist on beat", value: $settings.twistBeat, in: 0...1, text: percentText(settings.twistBeat))
                    .help("Each beat throws the spiral one way, then the other, and it sways with how loud the music is.")
                if settings.shape == .tube {
                    SettingsSlider("Distance", value: Binding(get: { Double(controller.nearness) },
                                                              set: { controller.nearness = Float($0) }),
                                   in: Double(KaleidoscopeController.nearnessRange.lowerBound)...Double(KaleidoscopeController.nearnessRange.upperBound),
                                   text: String(format: "%.1f×", controller.nearness))
                } else {
                    SettingsSlider("Zoom out", value: $settings.zoom, in: KaleidoscopeSettings.zoomRange,
                                   text: String(format: "%.1f×", settings.zoom))
                }
            }
            section("Look") {
                row("Colors") {
                    Picker("Colors", selection: $settings.colors) {
                        ForEach(KaleidoscopeColors.allCases) { Text($0.title).tag($0) }
                    }
                }
                if settings.colors != .natural {
                    SettingsSlider("Vivid", value: $settings.vividLevel, in: 0...2, text: percentText(settings.vividLevel, off: "Plain"))
                }
                SettingsSlider("Glow", value: settings.strength(\.glow, \.glowLevel), in: 0...2,
                               text: settings.glow ? percentText(settings.glowLevel) : "Off")
                SettingsSlider("Music flower", value: settings.strength(\.flower, \.flowerLevel), in: 0...2,
                               text: settings.flower ? percentText(settings.flowerLevel) : "Off")
            }
            section("Your picture") {
                KaleidoscopeStampControls(settings: settings)
            }
            HStack {
                Button("Reset Sliders") { settings.resetSliders() }
                    .help("Puts every slider back to how it started. The pattern, shape, mirrors, colors and picture stay.")
                Spacer()
            }
            Text("? or Esc closes this · drag to turn in 3D · scroll to zoom · R faces the tube · F flat or tube")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .pickerStyle(.segmented)
        .padding(16)
        .frame(width: 380)
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(title).frame(width: 110, alignment: .leading)
            content().labelsHidden()
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            content()
        }
    }
}
