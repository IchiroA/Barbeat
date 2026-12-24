// Part of Barbeat, by Ichiro Ashihara (@IchiroA). MIT License.
import AppKit
import SwiftUI

/// The Effects Pad: a floating board with a pad for each full-screen effect, like the Light Pad.
enum EffectsPadWindow {
    private static var panel: EffectsPadPanel?

    static func show() {
        let panel = Self.panel ?? EffectsPadPanel()
        Self.panel = panel
        let opening = !panel.isVisible
        if opening {
            let pointer = NSEvent.mouseLocation
            panel.place(on: NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main)
        }
        keepInFront()
        panel.orderFrontRegardless()
        panel.makeKey()
        if opening { EffectsController.shared.padChanged() }
    }

    static func toggle() {
        if let panel, panel.isVisible { panel.close() } else { show() }
    }

    /// Above a running effect; an ordinary floating window otherwise.
    static func keepInFront() {
        let showing = EffectsController.shared.running || KaleidoscopeController.shared.running
        panel?.level = showing ? KaleidoscopeControlsPanel.aboveShow : .floating
        if panel?.isVisible == true { panel?.orderFrontRegardless() }
    }

    /// For leaving the pad out of effects that bend the screen.
    static var windowID: CGWindowID? {
        guard let panel, panel.isVisible, panel.windowNumber > 0 else { return nil }
        return CGWindowID(panel.windowNumber)
    }
}

final class EffectsPadPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: EffectsPadView.width, height: 300),
                   styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "Effects Pad"
        // (Not isFloatingPanel: setting it puts the level back under the effects.)
        level = KaleidoscopeControlsPanel.aboveShow
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        becomesKeyOnlyIfNeeded = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        let host = NSHostingView(rootView: EffectsPadView(effects: .shared, kaleidoscope: .shared, settings: .shared))
        host.sizingOptions = [.intrinsicContentSize]
        contentView = host
    }

    override var canBecomeKey: Bool { true }

    func place(on screen: NSScreen?) {
        if let host = contentView { setContentSize(host.fittingSize) }
        guard let f = screen?.visibleFrame else { center(); return }
        setFrameOrigin(NSPoint(x: f.maxX - frame.width - 40, y: f.minY + 60))
    }

    override func keyDown(with event: NSEvent) {
        if !EffectsController.shared.handleKey(event) { super.keyDown(with: event) }
    }

    /// Esc stops the effect; with none running it closes the pad.
    override func cancelOperation(_ sender: Any?) {
        if EffectsController.shared.running || KaleidoscopeController.shared.running { EffectsController.shared.stopAll() } else { close() }
    }

    override func close() {
        EffectsController.shared.releaseAll()
        super.close()
        EffectsController.shared.padChanged()
    }
}

struct EffectsPadView: View {
    @ObservedObject var effects: EffectsController
    @ObservedObject var kaleidoscope: KaleidoscopeController
    @ObservedObject var settings: EffectsSettings

    static let width: CGFloat = 4 * 112 + 3 * 10 + 32
    private let columns = Array(repeating: GridItem(.fixed(112), spacing: 10), count: 4)

    private func isOn(_ kind: EffectKind) -> Bool {
        kind == .kaleidoscope ? kaleidoscope.running : effects.running && effects.current == kind
    }
    private var anyOn: Bool { effects.running || kaleidoscope.running }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                let time = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600)
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(Array(EffectKind.allCases.enumerated()), id: \.element) { i, kind in
                        EffectPadButton(title: kind.title, key: "\(i + 1)", help: kind.help, on: isOn(kind), picked: settings.picked == kind,
                                        action: { effects.toggle(kind) }) {
                            EffectIcon(kind: kind, time: time)
                        }
                    }
                    EffectPadButton(title: "Stop", key: "0", help: "Fades back to your screen.", on: false, picked: false,
                                    action: { effects.stopAll() }) {
                        Image(systemName: "stop.fill").font(.system(size: 15)).foregroundStyle(.white.opacity(anyOn ? 0.95 : 0.4))
                    }
                }
            }
            controls
            if let problem = effects.problem {
                Text(problem).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            Text("Keys 1–\(EffectKind.allCases.count) switch effects, H hides this window, Esc or a click on the effect stops it.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: Self.width)
    }

    @ViewBuilder private var controls: some View {
        let kind = settings.picked
        VStack(alignment: .leading, spacing: 6) {
            Text(kind.title).font(.callout.weight(.semibold))
            if kind == .kaleidoscope {
                HStack {
                    Text("Drag to turn it in 3D, scroll to zoom.").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if kaleidoscope.running { Button("Sliders") { kaleidoscope.toggleControls() }.controlSize(.small) }
                    Button("Options…") { SettingsWindow.show(.kaleidoscope) }.controlSize(.small)
                }
            }
            if kind == .club {
                HStack(spacing: 10) {
                    ForEach(ClubHold.allCases) { what in HoldButton(what: what, effects: effects) }
                }
                .disabled(!(effects.running && effects.current == .club))
                .padding(.bottom, 4)
            }
            ForEach(kind.sliders) { slider in
                let value = settings.binding(kind, slider)
                HStack(spacing: 8) {
                    Text(slider.title).font(.callout).frame(width: 92, alignment: .leading)
                    Slider(value: value, in: 0...1)
                    Text("\(Int((value.wrappedValue * 100).rounded()))%")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 38, alignment: .trailing)
                }
                .help(slider.help)
            }
            if kind == .club {
                HStack(spacing: 8) {
                    Text("Stage dancers").font(.callout).frame(width: 92, alignment: .leading)
                    Picker("Stage dancers", selection: $settings.stage) {
                        ForEach(StageDancers.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                .help("Four dancers who rise through the stage on podiums. Big moments: from a build-up through the drop and a little longer.")
                HStack(spacing: 8) {
                    Text("Camera").font(.callout).frame(width: 92, alignment: .leading)
                    Picker("Camera", selection: $settings.shot) {
                        Text("Auto").tag(ClubShot?.none)
                        ForEach(ClubShot.allCases) { Text($0.title).tag(ClubShot?.some($0)) }
                    }
                    .labelsHidden()
                }
                .help("Auto cuts between the cameras with the music. The C key goes to the next one.")
            }
        }
    }
}

/// Fires for as long as it's pressed.
private struct HoldButton: View {
    let what: ClubHold
    @ObservedObject var effects: EffectsController

    private var title: String { switch what { case .co2: return "CO2"; case .laser: return "Lasers"; case .haze: return "Haze"; case .hands: return "Hands up" } }
    private var icon: String { switch what { case .co2: return "wind"; case .laser: return "rays"; case .haze: return "smoke.fill"; case .hands: return "hands.sparkles.fill" } }
    private var help: String {
        switch what {
        case .co2: return "Hold to fire the CO2 jets."
        case .laser: return "Hold to turn the lasers on, whatever the Lasers slider says."
        case .haze: return "Hold to fill the room with haze. It thins out slowly when you let go."
        case .hands: return "Hold to get everyone's hands in the air."
        }
    }

    var body: some View {
        Button {} label: { Label(title, systemImage: icon) }
            .buttonStyle(HoldStyle(changed: { effects.hold(what, $0) }))
            .help(help)
            .accessibilityHint(help)
    }

    private struct HoldStyle: ButtonStyle {
        let changed: (Bool) -> Void
        @Environment(\.isEnabled) private var enabled

        func makeBody(configuration: Configuration) -> some View {
            let on = configuration.isPressed && enabled
            configuration.label
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(on ? 1 : enabled ? 0.9 : 0.4))
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(RoundedRectangle(cornerRadius: 10).fill(on ? Color.accentColor.opacity(0.55) : Color.black.opacity(0.85))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? Color.accentColor : Color.white.opacity(0.15), lineWidth: on ? 2 : 1))
                    .shadow(color: on ? Color.accentColor.opacity(0.6) : .clear, radius: 8))
                .contentShape(RoundedRectangle(cornerRadius: 10))
                .onChange(of: configuration.isPressed) { _, down in changed(down) }
        }
    }
}

private struct EffectPadButton<Icon: View>: View {
    let title: String
    let key: String
    let help: String
    let on: Bool
    let picked: Bool
    let action: () -> Void
    @ViewBuilder let icon: Icon

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                icon.frame(width: 84, height: 40)
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(on ? 1 : 0.85))
            }
            .padding(.top, 10)
            .frame(width: 112, height: 84)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(on ? 0.75 : 0.85))
                .overlay(RoundedRectangle(cornerRadius: 10)
                    .stroke(on ? Color.accentColor : Color.white.opacity(picked ? 0.35 : 0.12), lineWidth: on ? 2 : 1))
                .shadow(color: on ? Color.accentColor.opacity(0.6) : .clear, radius: 8))
            .overlay(alignment: .topLeading) {
                Text(key).font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.55))
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4).stroke(Color.white.opacity(0.25), lineWidth: 0.8))
                    .padding(6)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(title)
        .accessibilityHint(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A little moving picture of each effect.
private struct EffectIcon: View {
    let kind: EffectKind
    let time: Double

    private static let cyan = Color(red: 0.2, green: 0.85, blue: 1), pink = Color(red: 1, green: 0.35, blue: 0.8)
    private static let violet = Color(red: 0.55, green: 0.4, blue: 1)

    var body: some View {
        Canvas { g, size in
            let beat: Double = time * 2
            let hit: Double = exp(-(beat - beat.rounded(.down)) * 3.5)
            switch kind {
            case .kaleidoscope: petals(g, size, hit)
            case .liquid: waves(g, size, hit)
            case .club: party(g, size, beat)
            }
        }
        .accessibilityHidden(true)
    }

    private func petals(_ g: GraphicsContext, _ size: CGSize, _ hit: Double) {
        let colors = [Self.cyan, Self.violet, Self.pink, Self.violet]
        for i in 0..<8 {
            var c = g
            c.translateBy(x: size.width / 2, y: size.height / 2)
            c.rotate(by: .radians(Double(i) * .pi / 4 + time * 0.4))
            let petal = CGRect(x: 4, y: -2.5, width: 15 + 3 * hit, height: 5)
            c.fill(Path(ellipseIn: petal), with: .color(colors[i % 4].opacity(0.85)))
        }
    }

    private func waves(_ g: GraphicsContext, _ size: CGSize, _ hit: Double) {
        for i in 0..<4 {
            let k = Double(i), middle: Double = size.height * (0.2 + 0.2 * k)
            let speed: Double = time * (1.4 + 0.3 * k) + k
            var p = Path()
            for x in stride(from: 0.0, through: size.width, by: 2) {
                let y: Double = middle + sin(x * 0.12 + speed) * (2 + 2.5 * hit)
                if x == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
            }
            g.stroke(p, with: .color((i < 2 ? Self.cyan : Self.violet).opacity(0.9 - 0.15 * k)), lineWidth: 2)
        }
    }

    private func party(_ g: GraphicsContext, _ size: CGSize, _ beat: Double) {
        let w = size.width, h = size.height, colors = [Self.cyan, Self.pink, Self.violet]
        for i in 0..<3 {
            let from: Double = w * (0.2 + 0.3 * Double(i))
            let to: Double = from + w * 0.22 * sin(beat * 0.8 + Double(i) * 2)
            var beam = Path()
            beam.move(to: CGPoint(x: from, y: 0))
            beam.addLine(to: CGPoint(x: to - 8, y: h))
            beam.addLine(to: CGPoint(x: to + 8, y: h))
            beam.closeSubpath()
            let fade = Gradient(colors: [colors[i].opacity(0.95), colors[i].opacity(0.1)])
            g.fill(beam, with: .linearGradient(fade, startPoint: CGPoint(x: from, y: 0), endPoint: CGPoint(x: to, y: h)))
        }
        for i in 0..<7 {
            let x: Double = w * (0.08 + 0.14 * Double(i))
            let lift: Double = abs(sin(beat * .pi / 2 + Double(i) * 0.9)) * 3
            let y: Double = h - 13 - lift + Double(i % 3) * 1.5
            g.fill(Path(ellipseIn: CGRect(x: x - 2.6, y: y, width: 5.2, height: 5.6)), with: .color(.black))
            g.fill(Path(roundedRect: CGRect(x: x - 4, y: y + 6, width: 8, height: 14), cornerRadius: 3), with: .color(.black))
            guard i % 2 == 0 else { continue }
            var arm = Path()
            arm.move(to: CGPoint(x: x + 3, y: y + 8))
            arm.addLine(to: CGPoint(x: x + 6, y: y - 5 - lift))
            g.stroke(arm, with: .color(.black), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
        }
    }
}

/// The Effects Pad row in the menu bar panel.
struct EffectsRow: View {
    @ObservedObject var effects: EffectsController
    @ObservedObject var kaleidoscope: KaleidoscopeController

    private var name: String? {
        kaleidoscope.running ? EffectKind.kaleidoscope.title : effects.running ? effects.current?.title : nil
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "square.grid.2x2.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(name != nil ? Color.accentColor : Color.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text("Effects Pad").font(.callout)
                Text(name.map { "\($0) is playing. Click it or press Esc to stop." } ?? "Kaleidoscope and more, full screen")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if name != nil { Button("Stop") { effects.stopAll() }.controlSize(.small) }
            Button("Open") { EffectsPadWindow.show() }.controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
        .help("Full-screen effects that move with the music")
    }
}
