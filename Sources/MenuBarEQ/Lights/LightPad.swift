// Barbeat, a light show for the Mac's menu bar · @IchiroA · MIT License
import AppKit
import SwiftUI

// The Light Pad: a small floating board of pads that fire the lights' Moments by hand, plus Flash, Blackout,
// Glow and Stop. While it has the keyboard, the number keys 1–9 and 0 are its pads. Each pad's button shows a
// little animation of what it does, drawn with the same math as the lights.

/// One pad on the Light Pad.
enum LightPad: Hashable, Identifiable {
    case moment(LightMoment), flash, blackout, glow, stop

    /// In order, keys 1, 2 … 9, 0.
    static let all: [LightPad] = LightMoment.allCases.map { .moment($0) } + [.flash, .blackout, .glow, .stop]

    var id: String { title }

    var title: String {
        switch self {
        case .moment(let kind): return kind.title
        case .flash: return "Flash"
        case .blackout: return "Blackout"
        case .glow: return "Glow"
        case .stop: return "Stop"
        }
    }

    var help: String {
        switch self {
        case .moment(let kind): return kind.help + " Tap to play it for its Length, or hold it as long as you like."
        case .flash: return "One white hit on every light."
        case .blackout: return "The lights go dark while you hold it."
        case .glow: return "The dim, steady Quiet glow while you hold it."
        case .stop: return "Ends the running pattern and goes straight back to the music."
        }
    }

    /// The number key: "1" … "9", then "0".
    var key: String {
        let i = Self.all.firstIndex(of: self) ?? 0
        return i == 9 ? "0" : "\(i + 1)"
    }

    static func forKey(_ characters: String) -> LightPad? {
        guard let digit = Int(characters), (0...9).contains(digit) else { return nil }
        let i = digit == 0 ? 9 : digit - 1
        return i < all.count ? all[i] : nil
    }
}

// MARK: - The window

enum LightPadWindow {
    private static var panel: LightPadPanel?

    static func show() {
        let panel = Self.panel ?? LightPadPanel()
        Self.panel = panel
        if !panel.isVisible {
            panel.place(on: NSScreen.main ?? NSScreen.screens.first)
        }
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    static func toggle() {
        if let panel, panel.isVisible { panel.close() } else { show() }
    }
}

/// Floats over other windows without bringing Barbeat forward, and takes the number keys while it's the key window.
final class LightPadPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 520, height: 360),
                   styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        title = "Light Pad"
        isFloatingPanel = true
        level = .floating   // (set after isFloatingPanel, which resets it)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        becomesKeyOnlyIfNeeded = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        let host = NSHostingView(rootView: LightPadView(settings: .shared, hub: .shared))
        host.sizingOptions = [.intrinsicContentSize]
        contentView = host
    }

    override var canBecomeKey: Bool { true }

    /// Near the bottom right of `screen`.
    func place(on screen: NSScreen?) {
        if let host = contentView { setContentSize(host.fittingSize) }
        guard let f = screen?.visibleFrame else { center(); return }
        setFrameOrigin(NSPoint(x: f.maxX - frame.width - 40, y: f.minY + 60))
    }

    override func keyDown(with event: NSEvent) {
        guard !event.modifierFlags.contains(.command), let chars = event.charactersIgnoringModifiers,
              let pad = LightPad.forKey(chars) else { super.keyDown(with: event); return }
        if !event.isARepeat { LightHub.shared.padDown(pad) }
    }

    override func keyUp(with event: NSEvent) {
        guard let chars = event.charactersIgnoringModifiers, let pad = LightPad.forKey(chars) else {
            super.keyUp(with: event); return
        }
        LightHub.shared.padUp(pad)
    }

    override func resignKey() {
        super.resignKey()
        // A key held while the window loses the keyboard never sends its key up.
        LightHub.shared.padsAllUp()
    }

    override func close() {
        LightHub.shared.padsAllUp()
        super.close()
    }

    override func cancelOperation(_ sender: Any?) {
        close()
    }
}

// MARK: - The board

struct LightPadView: View {
    @ObservedObject var settings: LightSettings
    @ObservedObject var hub: LightHub

    private let columns = Array(repeating: GridItem(.fixed(92), spacing: 10), count: 5)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Circle().fill(hub.health.color).frame(width: 7, height: 7)
                Text(settings.enabled ? hub.summary : "Lights are off")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Toggle("Auto Moments", isOn: $settings.moments)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.caption)
                    .help("Moments also come on their own, every so often (set in the Lights window).")
            }
            TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                let time = Float(context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600))
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(LightPad.all) { pad in
                        PadButton(pad: pad, time: time, speed: Float(settings.momentSpeed), tint: settings.momentColor,
                                  pressed: hub.padsDown.contains(pad), running: isRunning(pad),
                                  down: { hub.padDown(pad) }, up: { hub.padUp(pad) })
                    }
                }
            }
            VStack(spacing: 6) {
                row("Speed", value: $settings.momentSpeed, in: LightSettings.momentSpeedRange,
                    text: String(format: "%.1f×", settings.momentSpeed))
                row("Strength", value: $settings.momentStrength, in: 0.2...1,
                    text: "\(Int((settings.momentStrength * 100).rounded()))%")
                row("Tap length", value: $settings.momentLength, in: LightSettings.momentLengthRange, step: 0.5,
                    text: String(format: "%.1f s", settings.momentLength))
            }
            Text("Tap a pad to play it, or hold it. Keys 1–9 and 0 work while this window is in front.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 5 * 92 + 4 * 10 + 32)
    }

    private func isRunning(_ pad: LightPad) -> Bool {
        if case .moment(let kind) = pad { return hub.runningMoment == kind }
        return false
    }

    private func row(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double? = nil,
                     text: String) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.callout).frame(width: 74, alignment: .leading)
            if let step { Slider(value: value, in: range, step: step) } else { Slider(value: value, in: range) }
            Text(text)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
        }
    }
}

/// One pad: a row of little lights acting out the effect, its name and its key.
private struct PadButton: View {
    let pad: LightPad
    let time: Float
    let speed: Float
    let tint: LightAccentColor
    let pressed: Bool
    let running: Bool
    let down: () -> Void
    let up: () -> Void

    private static let dots = 7
    private var lit: Bool { pressed || running }

    var body: some View {
        VStack(spacing: 8) {
            if pad == .stop {
                Image(systemName: "stop.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(height: 14)
            } else {
                dotRow
            }
            Text(pad.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(lit ? 1 : 0.85))
        }
        .padding(.top, 14)
        .frame(width: 92, height: 80)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.black.opacity(lit ? 0.75 : 0.85))
                .overlay(RoundedRectangle(cornerRadius: 10)
                    .stroke(lit ? Color.accentColor : Color.white.opacity(0.12), lineWidth: lit ? 2 : 1))
                .shadow(color: lit ? Color.accentColor.opacity(0.6) : .clear, radius: 8)
        )
        .overlay(alignment: .topLeading) {
            Text(pad.key)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.55))
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).stroke(Color.white.opacity(0.25), lineWidth: 0.8))
                .padding(6)
        }
        .scaleEffect(pressed ? 0.95 : 1)
        .animation(.easeOut(duration: 0.08), value: pressed)
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in if !pressed { down() } }
            .onEnded { _ in up() })
        .help(pad.help)
        .accessibilityElement()
        .accessibilityLabel(pad.title)
        .accessibilityHint(pad.help)
        .accessibilityAddTraits(.isButton)
    }

    private var dotRow: some View {
            HStack(spacing: 4) {
                ForEach(0..<Self.dots, id: \.self) { i in
                    let look = Self.look(pad, dot: i, time: time, speed: speed, tint: tint)
                    Circle()
                        .fill(look.color.opacity(Double(look.level)))
                        .overlay(Circle().stroke(Color.white.opacity(0.08), lineWidth: 0.5))
                        .shadow(color: look.color.opacity(Double(look.level) * (lit ? 0.9 : 0.5)), radius: lit ? 4 : 2)
                        .frame(width: 8, height: 8)
                }
            }
            .frame(height: 14)
    }

    /// The little lights' color and brightness at `time`, a rough copy of what the real lights do.
    static func look(_ pad: LightPad, dot i: Int, time: Float, speed: Float, tint: LightAccentColor)
        -> (color: Color, level: Float) {
        let u = Float(i) / Float(dots - 1)
        let base = color(at: u, tint: tint)
        switch pad {
        case .moment(.rainbow):
            let h = LightShow.rainbowHue(at: u, time: time * speed)
            return (Color(hue: Double(h), saturation: 1, brightness: 1), 0.95)
        case .moment(let kind):
            let v = LightShow.momentValue(kind, at: u, rank: i, lightCount: dots, time: time * speed)
            return (base, 0.1 + 0.9 * v)
        case .flash:
            // A white hit every 1.2 s, fading fast, over a gentle glow.
            let t = time.truncatingRemainder(dividingBy: 1.2)
            let hit = exp(-t / 0.12)
            return (hit > 0.3 ? .white : base, max(0.3, hit))
        case .blackout:
            // Playing, then cut to dark, then back.
            let t = time.truncatingRemainder(dividingBy: 2.4)
            return (base, t < 1.2 ? 0.75 : 0.04)
        case .glow:
            // Steady and dim, with the faintest breath so it reads as on.
            return (Color(red: 1, green: 0.75, blue: 0.45), 0.42 + 0.04 * sin(time * 1.5))
        case .stop:
            return (base, 0.12)
        }
    }

    /// The pads' colors: the Moments color (White, Warm white), or for Palette a cyan to pink sweep.
    private static func color(at u: Float, tint: LightAccentColor) -> Color {
        switch tint {
        case .white: return .white
        case .warm: return Color(red: 1, green: 0.66, blue: 0.36)
        case .palette:
            let stops: [SIMD3<Double>] = [SIMD3(0, 0.9, 1), SIMD3(0.55, 0.35, 1), SIMD3(1, 0.2, 0.75)]
            let x = Double(u) * 2, k = min(1, Int(x)), f = x - Double(k)
            let c = stops[k] + (stops[k + 1] - stops[k]) * f
            return Color(red: c.x, green: c.y, blue: c.z)
        }
    }
}
