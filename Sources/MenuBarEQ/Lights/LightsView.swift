// Barbeat · Ichiro Ashihara (@IchiroA) · MIT License
import SwiftUI
import AppKit

/// The Lights settings now live in the Settings window, as a page.
enum LightsWindow {
    static func show() { SettingsWindow.show(.lights) }
}

/// The Lights row in the menu bar panel.
struct LightsRow: View {
    @ObservedObject var settings: LightSettings
    @ObservedObject var hub: LightHub

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "lightbulb.2.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(settings.enabled ? Color.accentColor : Color.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text("Lights").font(.callout)
                HStack(spacing: 5) {
                    Circle().fill(hub.health.color).frame(width: 6, height: 6)
                    Text(hub.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            if settings.hasDevices || hub.sleepUntil != nil {
                SleepTimerControl(hub: hub, compact: true)
            }
            if settings.enabled {
                Button { LightPadWindow.show() } label: { Image(systemName: "square.grid.3x2.fill") }
                    .controlSize(.small)
                    .help("Light Pad: fire chases, ripples, flashes and more by hand (keys 1–9 and 0)")
            }
            Button("Set Up…") { LightsWindow.show() }
                .controlSize(.small)
            Toggle("Lights", isOn: Binding(get: { settings.enabled }, set: { on in
                settings.enabled = on
                if on && !settings.hasDevices { LightsWindow.show() }
            }))
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
        .help("Hue and Art-Net lights that move with the music, in Barbeat's colors")
    }
}

extension LightHub.Health {
    var color: Color {
        switch self {
        case .off: return .gray
        case .waiting: return .yellow
        case .live: return .green
        case .problem: return .red
        }
    }
}

extension LightOutputState {
    var color: Color {
        switch self {
        case .idle: return .gray
        case .connecting, .givingBack: return .yellow
        case .live: return .green
        case .failed, .needsSetup: return .red
        }
    }

    var text: String {
        switch self {
        case .idle: return "Waiting for music"
        case .connecting: return "Taking over…"
        case .live: return "Playing"
        case .givingBack: return "Putting the lights back…"
        case .failed(let message), .needsSetup(let message): return message
        }
    }
}

struct LightsView: View {
    @ObservedObject var settings: LightSettings
    @ObservedObject var hub: LightHub
    @ObservedObject var app: Settings
    @ObservedObject var voiceSettings = VoiceSettings.shared
    /// False for offscreen snapshots, which can't measure a scroll view.
    var scrolls = true
    @StateObject private var pairing = HuePairing()
    @State private var adding: Adding?
    @State private var manualHost = ""
    @State private var editing: UUID?
    @State private var nodes: [ArtNet.Node] = []
    @State private var findingNodes = false
    @State private var nodeMessage: String?
    @State private var removing: String?

    private enum Adding { case hue, artNet }

    var body: some View {
        Group {
            if scrolls {
                ScrollView(.vertical) { content }
                    .frame(minWidth: 460, idealWidth: 500, minHeight: 480, idealHeight: 720)
            } else {
                content
            }
        }
        .confirmationDialog("Remove this device?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) { if let removing { remove(removing) } }
        } message: {
            Text("Its lights go back to how they were first. A Hue Bridge needs its button pressed again to pair later.")
        }
    }

    private var content: some View {
            VStack(alignment: .leading, spacing: 18) {
                header
                Divider()
                showSection
                Divider()
                momentsSection
                Divider()
                quietSection
                Divider()
                devicesSection
                addSection
                Text("Barbeat talks to your lights only on your local network. When it lets go (music stops, Lights off, a device switched off, quit or sleep), Hue lights go back to how they were.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "lightbulb.2.fill").foregroundStyle(.tint)
                Text("Lights").font(.title3.weight(.semibold))
                Spacer()
                Toggle("Lights", isOn: $settings.enabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            HStack(spacing: 6) {
                Circle().fill(hub.health.color).frame(width: 7, height: 7)
                Text(settings.enabled ? hub.summary : "Off").font(.callout)
            }
            caption("The lights use Barbeat's colors (\(app.screenColors ? "Screen colors" : app.palette.title) now) and take over when music plays.")
        }
    }

    // MARK: - Light show

    private var showSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Light show")
            Picker("Mode", selection: $settings.mode) {
                ForEach(LightMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            caption(settings.mode.subtitle)
            slider("Base glow", value: $settings.baseGlow, in: 0...0.6, text: percent(settings.baseGlow),
                   help: "How bright the lights stay between beats, so the room never goes dark.")
            slider("Beat flash", value: $settings.beatFlash, in: 0...1, text: percent(settings.beatFlash),
                   help: "How hard beats punch. Never more than 3 big flashes a second.")
            slider("Brightness", value: $settings.maxBrightness, in: 0.1...1, text: percent(settings.maxBrightness),
                   help: "The brightest the lights get.")
            slider("Delay", value: $settings.delayMs, in: 0...2000, text: "\(Int((settings.delayMs / 10).rounded()) * 10) ms",
                   help: "If the lights hit before you hear the beat (AirPlay or Bluetooth speakers), delay them.")
            HStack(spacing: 8) {
                Text("Give back after")
                    .font(.callout)
                    .frame(width: 110, alignment: .leading)
                Picker("Give back after", selection: $settings.releaseAfter) {
                    ForEach(ReleaseAfter.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .help("How long it's quiet before Barbeat hands the lights back.")
            caption("Seconds of silence before the lights go back to how they were.")
            HStack(spacing: 8) {
                Text("Sleep timer")
                    .font(.callout)
                    .frame(width: 110, alignment: .leading)
                SleepTimerControl(hub: hub)
            }
            caption("For falling asleep to music: the lights fade out over the last minute and stay off, even if the music ends first.")
            Button("Reset Light Show") { settings.resetShow() }
                .controlSize(.small)
        }
    }

    // MARK: - Moments

    private var momentsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionTitle("Moments")
                Spacer()
                Toggle("Moments", isOn: $settings.moments)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
            }
            caption("Once in a while a pattern takes over the lights for a few seconds, then hands back to the music. All devices play it together.")
            Button {
                LightPadWindow.show()
            } label: {
                Label("Open Light Pad", systemImage: "square.grid.3x2.fill")
            }
            .controlSize(.small)
            .help("A board of pads to fire Moments, Flash, Blackout and Glow by hand. Keys 1–9 and 0 while it's in front.")
            if settings.moments {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), alignment: .leading)], alignment: .leading, spacing: 6) {
                    ForEach(LightMoment.allCases) { kind in
                        HStack(spacing: 4) {
                            Toggle(kind.title, isOn: Binding(
                                get: { settings.momentKinds.contains(kind) },
                                set: { on in
                                    if on { settings.momentKinds.insert(kind) } else { settings.momentKinds.remove(kind) }
                                }))
                            .toggleStyle(.checkbox)
                            Button {
                                hub.tryMoment = kind
                            } label: {
                                Image(systemName: "play.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("Try \(kind.title) now on your lights")
                        }
                        .help(kind.help)
                    }
                }
                if settings.momentKinds.isEmpty {
                    problem("Pick at least one pattern.")
                }
                HStack(spacing: 8) {
                    Text("When")
                        .font(.callout)
                        .frame(width: 110, alignment: .leading)
                    Picker("When", selection: $settings.momentTiming) {
                        ForEach(MomentTiming.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                .help("Timed: at random within the Every range. Automatic: when the music changes — a build-up, a drop, a breakdown or a new tempo — with a Moment that suits it.")
                HStack(spacing: 8) {
                    Text(settings.momentTiming == .automatic ? "Gap" : "Every")
                        .font(.callout)
                        .frame(width: 110, alignment: .leading)
                    RangeSlider(low: $settings.momentEveryMin, high: $settings.momentEveryMax,
                                range: LightSettings.momentEveryRange, snap: Self.snapSeconds)
                    Text(everyText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                        .frame(width: 64, alignment: .trailing)
                }
                .help(settings.momentTiming == .automatic
                      ? "Never closer together than the left end, and never longer than the right end without one (then one plays anyway)."
                      : "Each gap between Moments is picked at random between the two ends. Put them together for a fixed gap.")
                if settings.momentTiming == .automatic {
                    caption("Listens for build-ups (Chase or Wave, speeding up), drops (Ripple or Rainbow, on the beat), breakdowns (a slow Wave) and tempo changes (Bounce). Uses the patterns you picked above.")
                }
                slider("Length", value: $settings.momentLength, in: LightSettings.momentLengthRange, step: 0.5,
                       text: String(format: "%.1f s", settings.momentLength),
                       help: "How long each Moment lasts.")
                slider("Speed", value: $settings.momentSpeed, in: LightSettings.momentSpeedRange,
                       text: String(format: "%.1f×", settings.momentSpeed),
                       help: "How fast the patterns move. Never more than 3 big flashes a second on any light.")
                slider("Strength", value: $settings.momentStrength, in: 0.2...1, text: percent(settings.momentStrength),
                       help: "How much the pattern covers the music. Lower lets the beat show through.")
                accentPicker("Color", selection: $settings.momentColor,
                             help: "Palette: each light keeps Barbeat's color. Rainbow always uses its own colors.")
                Toggle("Start on a beat", isOn: $settings.momentOnBeat)
                    .help("Waits for the next beat (up to 4 seconds) so the Moment lands with the music.")
                Button("Reset Moments") { settings.resetMoments() }
                    .controlSize(.small)
            }
        }
    }

    // MARK: - Quiet glow

    private var quietSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionTitle("Quiet glow")
                Spacer()
                Toggle("Quiet glow", isOn: $settings.quiet)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
            }
            caption("When the music gets quiet, the lights settle into a very dim, steady glow instead of flickering. They come back the moment it gets louder.")
            if settings.quiet {
                VStack(alignment: .leading, spacing: 4) {
                    slider("Below", value: $settings.quietThresholdDB, in: LightSettings.quietThresholdRange, step: 1,
                           text: "\(Int(settings.quietThresholdDB)) dB",
                           help: "The loudness line. Music under it for the Hold time brings on the Quiet glow.")
                    LevelMeter(level: hub.levelDB, line: settings.quietThresholdDB, range: LightSettings.quietThresholdRange,
                               quiet: hub.quietNow)
                        .padding(.leading, 118)
                        .padding(.trailing, 64)
                }
                slider("Hold", value: $settings.quietHold, in: LightSettings.quietHoldRange, step: 0.5,
                       text: String(format: "%.1f s", settings.quietHold),
                       help: "How long it has to stay quiet first, so short breaks in a song don't dim the lights.")
                slider("Glow", value: $settings.quietBrightness, in: LightSettings.quietBrightnessRange, step: 0.01,
                       text: percent(settings.quietBrightness),
                       help: "How bright the steady glow is.")
                slider("Fade", value: $settings.quietFade, in: LightSettings.quietFadeRange, step: 0.1,
                       text: String(format: "%.1f s", settings.quietFade),
                       help: "How long the lights take to settle down into the glow.")
                accentPicker("Color", selection: $settings.quietColor,
                             help: "Palette: each light keeps a slowly changing Barbeat color.")
                Button("Reset Quiet glow") { settings.resetQuiet() }
                    .controlSize(.small)
            }
        }
    }

    private func accentPicker(_ title: String, selection: Binding<LightAccentColor>, help: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.callout)
                .frame(width: 110, alignment: .leading)
            Picker(title, selection: selection) {
                ForEach(LightAccentColor.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .help(help)
    }

    private var everyText: String {
        let low = settings.momentEveryMin, high = max(low, settings.momentEveryMax)
        if low == high { return duration(low) }
        if high <= 120 { return "\(Int(low))–\(Int(high)) s" }
        return "\(duration(low))–\(duration(high))"
    }

    /// Every's steps: 1 s up to 30 s, 5 s up to 2 minutes, then 15 s.
    private static func snapSeconds(_ v: Double) -> Double {
        if v < 30 { return v.rounded() }
        if v < 120 { return (v / 5).rounded() * 5 }
        return (v / 15).rounded() * 15
    }

    private func duration(_ seconds: Double) -> String {
        seconds < 60 ? "\(Int(seconds)) s" : String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }

    // MARK: - Devices

    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Devices")
            ForEach(hub.outputs.map(\.id), id: \.self) { id in
                if let output = hub.outputs.first(where: { $0.id == id }) {
                    deviceCard(output)
                }
            }
        }
    }

    private func deviceCard(_ output: LightOutput) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon(for: output))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.tint)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(output.title).font(.headline)
                    caption(output.detail)
                    if let mode = hub.modes[output.id] {
                        caption("\(mode.title)\(settings.mode == .auto ? " (Auto)" : "") · \(modeDetail(mode, count: output.slots.count, effects: settings.effects(for: output.id)))")
                    }
                }
                Spacer()
                if output.kind != "Preview" {
                    let live = settings.enabled && settings.isOn(output.id)
                    HStack(spacing: 8) {
                        HStack(spacing: 5) {
                            Circle().fill(live ? output.state.color : .gray).frame(width: 7, height: 7)
                            Text(live ? shortState(output.state) : "Off").font(.caption)
                        }
                        Toggle("On", isOn: Binding(get: { settings.isOn(output.id) },
                                                   set: { settings.setOn($0, output.id) }))
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .labelsHidden()
                            .help("Turns this device on or off. Off: Barbeat leaves its lights alone, and Hue lights go back to how they were. It stays set up.")
                    }
                }
            }
            let deviceOn = output.kind == "Preview" || settings.isOn(output.id)
            LightStrip(colors: deviceOn ? hub.preview[output.id] ?? [] : [], count: output.slots.count)
                .frame(height: output.slots.count > 24 ? 14 : 22)
            if !deviceOn {
                caption("Switched off. Barbeat leaves these lights alone until you switch it back on.")
            }
            if settings.enabled, deviceOn, case let .failed(message) = output.state { problem(message) }
            if case let .needsSetup(message) = output.state { problem(message) }
            if deviceOn { effectsControls(output) }

            if let hue = output as? HueOutput { hueControls(hue) }
            if let artNet = output as? ArtNetOutput { artNetControls(artNet) }
            if output.kind == "Preview", output.id == "preview" {
                HStack {
                    caption("No lights set up yet. This preview shows what the lights would do.")
                    Spacer()
                    Stepper("\(settings.previewCount) \(settings.previewCount == 1 ? "light" : "lights")",
                            value: $settings.previewCount, in: 1...12)
                        .font(.caption)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
    }

    private func hueControls(_ hue: HueOutput) -> some View {
        let areas = hub.hueAreas[hue.config.id] ?? []
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Picker("Area", selection: Binding(get: { hue.config.areaID ?? "" }, set: { id in
                    guard let i = settings.hueBridges.firstIndex(where: { $0.id == hue.config.id }) else { return }
                    settings.hueBridges[i].areaID = id.isEmpty ? nil : id
                    settings.hueBridges[i].areaName = areas.first { $0.id == id }?.name
                })) {
                    if hue.config.areaID == nil { Text("Choose an area…").tag("") }
                    ForEach(areas) { Text($0.name).tag($0.id) }
                }
                .frame(maxWidth: 260)
                Button("Refresh") { hue.refresh() }
                Spacer()
                Button("Identify") { hub.identify(hue) }
                Button("Remove") { removing = hue.id }
            }
            .controlSize(.small)
            if areas.isEmpty {
                caption("Create an Entertainment area in the Hue app (Settings › Entertainment areas) and place your lights in it. Barbeat uses those positions for left and right.")
            }
        }
    }

    @ViewBuilder
    private func artNetControls(_ output: ArtNetOutput) -> some View {
        let id = output.device.id
        HStack {
            Spacer()
            Button(editing == id ? "Done" : "Edit") { editing = editing == id ? nil : id }
            Button("Identify") { hub.identify(output) }
            Button("Remove") { removing = output.id }
        }
        .controlSize(.small)
        if editing == id, let device = binding(for: id) {
            ArtNetEditor(device: device)
        }
    }

    // MARK: - Mirror and sparkles (each device's own)

    private func effectsBinding(_ id: String) -> Binding<LightEffects> {
        Binding(get: { settings.effects(for: id) }, set: { settings.setEffects($0, for: id) })
    }

    private func effectsControls(_ output: LightOutput) -> some View {
        let fx = effectsBinding(output.id)
        let value = fx.wrappedValue
        let n = output.slots.count
        let places = max(1, value.mirror ? (n + 1) / 2 : n)
        let mode = hub.modes[output.id] ?? settings.mode.resolved(lightCount: n)
        let maxSparkles = Binding<Double>(get: { Double(fx.wrappedValue.sparkleLimit(lightCount: n)) },
                                          set: { fx.wrappedValue.maxSparkles = Int($0.rounded()) })
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Toggle("Mirror", isOn: fx.mirror)
                    .help("The two halves of the lights match, like a mirror. Bands and Mirror fold around the middle, and sparkles come in pairs.")
                if value.mirror {
                    Picker("Mirror", selection: fx.mirrorFromEnds) {
                        Text("Bass in the middle").tag(false)
                        Text("Bass at the ends").tag(true)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                Spacer(minLength: 0)
            }
            Toggle("White sparkles on the beat", isOn: fx.sparkles)
                .help("Every beat flashes a few random lights white, then they fade. Harder beats light more of them.")
            HStack(spacing: 8) {
                Text("Voice").font(.callout)
                Picker("Voice", selection: fx.voice) {
                    ForEach(LightVoiceMode.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .help("Follow the singer: the lights' brightness rides the voice. Sparkles on words: each sung word flashes a few lights white.")
                Spacer(minLength: 0)
            }
            if value.voice != .off, !voiceSettings.enabled {
                caption("Turn on Voice in the menu bar panel for this to work.")
            }
            if value.usesSparkles {
                VStack(alignment: .leading, spacing: 4) {
                    if places > 1 {
                        // Tick marks only while they fit; long strips slide freely (the value is rounded).
                        slider("Max sparkles", value: maxSparkles, in: 1...Double(places), step: places <= 16 ? 1 : nil,
                               text: "\(value.sparkleLimit(lightCount: n))",
                               help: value.mirror ? "The most sparkles showing at once. With Mirror each one is a pair."
                                                  : "The most lights sparkling at once.")
                    }
                    slider("Fade", value: fx.sparkleFade, in: LightEffects.fadeRange,
                           text: String(format: "%.1f s", value.sparkleFade),
                           help: "How long a sparkle takes to fade out: short is a quick glint, long a soft afterglow.")
                }
                .padding(.leading, 20)
            }
            if value.mirror, mode == .pulse || mode == .stereo {
                caption(mode == .pulse ? "Pulse lights every light the same, so Mirror only pairs up the sparkles."
                                       : "Stereo keeps left and right apart, so Mirror only pairs up the sparkles.")
            }
        }
        .toggleStyle(.checkbox)
        .controlSize(.small)
    }

    // MARK: - Adding devices

    private var addSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button { toggleAdding(.hue) } label: { Label("Add Hue Bridge", systemImage: "plus") }
                Button { toggleAdding(.artNet) } label: { Label("Add Art-Net Device", systemImage: "plus") }
            }
            switch adding {
            case .hue: addHue
            case .artNet: addArtNet
            case nil: EmptyView()
            }
        }
    }

    private func toggleAdding(_ kind: Adding) {
        adding = adding == kind ? nil : kind
        if adding == .hue {
            pairing.cancel()
            pairing.search()
        }
    }

    private var addHue: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch pairing.step {
            case .pressButton(let left):
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Press the round button on top of your Hue Bridge").font(.callout.weight(.semibold))
                    Spacer()
                    Text("\(left) s").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
                Button("Cancel") { pairing.cancel() }.controlSize(.small)
            case .finishing:
                HStack { ProgressView().controlSize(.small); Text("Paired. Reading entertainment areas…") }
            case .done(let message):
                Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Button("Done") { adding = nil; pairing.cancel() }.controlSize(.small)
            case .failed(let message):
                problem(message)
                bridgeList
            case .idle:
                bridgeList
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.12)))
    }

    private var bridgeList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Bridges on your network").font(.callout.weight(.semibold))
                if pairing.searching { ProgressView().controlSize(.small) }
            }
            if pairing.found.isEmpty && !pairing.searching {
                caption("None found. Make sure the Mac is on the same network, or type the bridge's IP address (in the Hue app: Settings › My Hue system › Bridge).")
            }
            ForEach(pairing.found) { bridge in
                HStack {
                    Text(bridge.name)
                    Text(bridge.host).foregroundStyle(.secondary).font(.caption)
                    Spacer()
                    Button("Pair") { pairing.pair(host: bridge.host) }.controlSize(.small)
                }
            }
            HStack {
                TextField("IP address, e.g. 192.168.1.20", text: $manualHost)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { pairing.pair(host: manualHost) }
                Button("Pair") { pairing.pair(host: manualHost) }
                    .disabled(manualHost.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Search Again") { pairing.search() }
                    .disabled(pairing.searching)
            }
            .controlSize(.small)
            caption("Barbeat plays on a Hue Entertainment area (rooms and zones can't be streamed to). If you don't have one, create it in the Hue app under Settings › Entertainment areas.")
        }
    }

    private var addArtNet: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("Find Nodes") {
                    findingNodes = true
                    nodeMessage = nil
                    ArtNet.findNodes { found, error in
                        findingNodes = false
                        nodes = found
                        nodeMessage = error ?? (found.isEmpty ? "No Art-Net nodes answered. You can still add one by its IP address." : nil)
                    }
                }
                .disabled(findingNodes)
                if findingNodes { ProgressView().controlSize(.small) }
                Spacer()
                Button("Add by IP Address") { addArtNetDevice(ArtNetDevice()) }
            }
            .controlSize(.small)
            if let nodeMessage { caption(nodeMessage) }
            ForEach(nodes) { node in
                HStack {
                    Text(node.name)
                    Text("\(node.ip) · universe \(node.universe)").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Add") {
                        addArtNetDevice(ArtNetDevice(name: node.name, host: node.ip, universe: node.universe))
                    }
                    .controlSize(.small)
                }
            }
            caption("WLED: in WLED, open Config › Sync Interfaces, turn on Receive UDP realtime, set the type to Art-Net and match the start universe. After Barbeat stops, WLED goes back to its own effect.")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.12)))
    }

    private func addArtNetDevice(_ device: ArtNetDevice) {
        settings.artNetDevices.append(device)
        editing = device.id
        adding = nil
    }

    private func remove(_ id: String) {
        if id.hasPrefix("hue:") {
            settings.hueBridges.removeAll { "hue:\($0.id)" == id }
        } else {
            settings.artNetDevices.removeAll { "artnet:\($0.id.uuidString)" == id }
        }
        removing = nil
    }

    private func binding(for id: UUID) -> Binding<ArtNetDevice>? {
        guard let device = settings.artNetDevices.first(where: { $0.id == id }) else { return nil }
        return Binding(get: { settings.artNetDevices.first { $0.id == id } ?? device }, set: { value in
            if let i = settings.artNetDevices.firstIndex(where: { $0.id == id }), settings.artNetDevices[i] != value {
                settings.artNetDevices[i] = value
            }
        })
    }

    // MARK: - Bits

    private func icon(for output: LightOutput) -> String {
        switch output.kind {
        case "Hue": return "lightbulb.fill"
        case "Art-Net": return "cable.connector"
        default: return "eye"
        }
    }

    private func modeDetail(_ mode: LightMode, count: Int, effects fx: LightEffects) -> String {
        switch mode {
        case .auto, .pulse: return "every light pulses together"
        case .stereo: return "left and right channels"
        case .bands:
            if fx.mirror {
                return fx.mirrorFromEnds ? "bass at both ends → treble in the middle" : "bass in the middle → treble at both ends"
            }
            return count == 3 ? "low · mid · high, left to right" : "bass on the left → treble on the right"
        case .mirror:
            if fx.mirror {
                return "copies the menu bar onto both halves, bass \(fx.mirrorFromEnds ? "at the ends" : "in the middle")"
            }
            return app.layout == .stereo ? "copies the menu bar, bass in the middle" : "copies the menu bar, bass on the left"
        }
    }

    private func shortState(_ state: LightOutputState) -> String {
        switch state {
        case .failed: return "Problem"
        case .needsSetup: return "Needs setup"
        default: return state.text
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func problem(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

    private func slider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double? = nil,
                        text: String, help: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.callout)
                .frame(width: 110, alignment: .leading)
            if let step {
                Slider(value: value, in: range, step: step)
            } else {
                Slider(value: value, in: range)
            }
            Text(text)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .trailing)
        }
        .help(help)
    }
}

/// Quiet glow's meter: how loud the music is, with the Below line on it.
private struct LevelMeter: View {
    var level: Double
    var line: Double
    var range: ClosedRange<Double>
    var quiet: Bool

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let x = { (db: Double) -> CGFloat in
                CGFloat((min(range.upperBound, max(range.lowerBound, db)) - range.lowerBound) / (range.upperBound - range.lowerBound)) * w
            }
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.18))
                Capsule().fill(quiet ? Color.secondary.opacity(0.5) : Color.accentColor)
                    .frame(width: max(4, x(level)))
                    .animation(.linear(duration: 0.08), value: level)
                Rectangle().fill(Color.primary).frame(width: 2).offset(x: x(line) - 1)
            }
        }
        .frame(height: 6)
        .help(quiet ? "Quiet glow is on now." : "The music's loudness right now. The line is where Quiet glow starts.")
    }
}

/// An Art-Net device's settings.
private struct ArtNetEditor: View {
    @Binding var device: ArtNetDevice
    @State private var detecting = false
    @State private var wledNote: String?

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
            GridRow {
                label("Name")
                TextField("Name", text: $device.name).textFieldStyle(.roundedBorder)
            }
            GridRow {
                label("IP address")
                HStack {
                    TextField("192.168.1.30", text: $device.host).textFieldStyle(.roundedBorder)
                    Button("Detect WLED") { detect() }
                        .disabled(detecting || device.host.trimmingCharacters(in: .whitespaces).isEmpty)
                    if detecting { ProgressView().controlSize(.small) }
                }
            }
            if let wledNote {
                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    Text(wledNote).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            GridRow {
                label("Universe")
                HStack {
                    TextField("0", value: $device.universe, format: .number).textFieldStyle(.roundedBorder).frame(width: 70)
                    Text("Start address").font(.callout)
                    TextField("1", value: $device.startAddress, format: .number).textFieldStyle(.roundedBorder).frame(width: 60)
                }
            }
            GridRow {
                label("Fixture")
                Picker("Fixture", selection: $device.profile) {
                    ForEach(FixtureProfile.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .frame(maxWidth: 200)
            }
            GridRow {
                label("Lights")
                HStack {
                    TextField("1", value: $device.count, format: .number).textFieldStyle(.roundedBorder).frame(width: 70)
                    Text("fixtures or LEDs, \(device.profile.channels) channels each").font(.caption).foregroundStyle(.secondary)
                }
            }
            GridRow {
                label("")
                HStack(spacing: 16) {
                    Toggle("First light on the right", isOn: $device.reversed)
                    Toggle("Gamma correction", isOn: $device.gamma)
                        .help("LEDs are linear; correction makes dim colors look right. Turn off if colors look washed out.")
                }
                .toggleStyle(.checkbox)
            }
            GridRow {
                label("When Barbeat stops")
                VStack(alignment: .leading, spacing: 4) {
                    Picker("When Barbeat stops", selection: $device.onStop) {
                        ForEach(ArtNetStopAction.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 200)
                    Text(device.onStop.help).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .controlSize(.small)
        .onChange(of: device) { _, value in
            let fixed = clamped(value)
            if fixed != value { device = fixed }
        }
    }

    private func clamped(_ value: ArtNetDevice) -> ArtNetDevice {
        var d = value
        d.universe = min(0x7FFF, max(0, d.universe))
        d.startAddress = min(512, max(1, d.startAddress))
        d.count = min(2048, max(1, d.count))
        return d
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.callout).frame(width: 120, alignment: .leading)
    }

    private func detect() {
        detecting = true
        wledNote = nil
        let host = device.host
        Task { @MainActor in
            let info = await ArtNet.detectWLED(host: host)
            detecting = false
            guard let info else {
                wledNote = "No WLED found at \(host). Other Art-Net devices work too: fill in the details by hand."
                return
            }
            device.name = info.name
            device.count = max(1, info.ledCount)
            device.profile = info.rgbw ? .rgbw : .rgb
            if let universe = info.universe { device.universe = universe }
            if let address = info.startAddress { device.startAddress = max(1, address) }
            var notes = ["Found WLED “\(info.name)” with \(info.ledCount) LEDs."]
            if info.receiverOn == false { notes.append("Turn on Receive UDP realtime in WLED (Config › Sync Interfaces).") }
            if info.usesArtNet == false { notes.append("WLED is set to E1.31: change its realtime type to Art-Net.") }
            wledNote = notes.joined(separator: " ")
        }
    }
}

/// What each light is doing right now: dots for a few lights, a continuous strip for many.
struct LightStrip: View {
    let colors: [LightColor]
    let count: Int

    var body: some View {
        Canvas { context, size in
            let n = max(1, colors.isEmpty ? count : colors.count)
            func fill(_ i: Int) -> Color {
                guard i < colors.count else { return Color.primary.opacity(0.08) }
                let c = colors[i].shown
                return Color(.sRGB, red: Double(c.x), green: Double(c.y), blue: Double(c.z))
            }
            if n > 24 {
                let w = size.width / CGFloat(n)
                for i in 0..<n {
                    context.fill(Path(CGRect(x: CGFloat(i) * w, y: 0, width: w + 0.5, height: size.height)), with: .color(fill(i)))
                }
                context.stroke(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 3),
                               with: .color(.primary.opacity(0.15)), lineWidth: 1)
            } else {
                let d = min(size.height, size.width / CGFloat(n) - 6)
                let spacing = (size.width - d * CGFloat(n)) / CGFloat(max(1, n - 1))
                for i in 0..<n {
                    let x = n == 1 ? (size.width - d) / 2 : CGFloat(i) * (d + spacing)
                    let rect = CGRect(x: x, y: (size.height - d) / 2, width: d, height: d)
                    if i < colors.count {
                        let glow = rect.insetBy(dx: -3, dy: -3)
                        context.fill(Path(ellipseIn: glow), with: .color(fill(i).opacity(0.35 * Double(colors[i].brightness))))
                    }
                    context.fill(Path(ellipseIn: rect), with: .color(fill(i)))
                    context.stroke(Path(ellipseIn: rect), with: .color(.primary.opacity(0.15)), lineWidth: 1)
                }
            }
        }
    }
}

/// The sleep timer: pick how long, or see when the lights go off and cancel.
struct SleepTimerControl: View {
    @ObservedObject var hub: LightHub
    /// The panel's moon button instead of the full control.
    var compact = false
    private static let choices: [Double] = [15, 30, 60, 90]

    var body: some View {
        if compact {
            Menu {
                if let until = hub.sleepUntil {
                    Text("Lights off at \(until.formatted(date: .omitted, time: .shortened))")
                    Button("Cancel Sleep Timer") { hub.cancelSleep() }
                } else {
                    Text("Fade the lights out and switch them off in")
                    ForEach(Self.choices, id: \.self) { minutes in
                        Button(Self.title(minutes)) { hub.startSleep(minutes: minutes) }
                    }
                }
            } label: {
                Image(systemName: hub.sleepUntil == nil ? "moon" : "moon.zzz.fill")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .foregroundStyle(hub.sleepUntil == nil ? Color.secondary : Color.accentColor)
            .help(hub.sleepUntil.map { "Sleep timer: lights off at \($0.formatted(date: .omitted, time: .shortened))" }
                  ?? "Sleep timer")
        } else if let until = hub.sleepUntil {
            HStack(spacing: 8) {
                Label("Lights off at \(until.formatted(date: .omitted, time: .shortened))", systemImage: "moon.zzz.fill")
                    .font(.callout)
                Button("Cancel") { hub.cancelSleep() }
                    .controlSize(.small)
            }
        } else {
            Menu("Off") {
                ForEach(Self.choices, id: \.self) { minutes in
                    Button(Self.title(minutes)) { hub.startSleep(minutes: minutes) }
                }
            }
            .fixedSize()
        }
    }

    private static func title(_ minutes: Double) -> String {
        switch Int(minutes) {
        case 60: return "1 hour"
        case 90: return "1 hour 30 minutes"
        default: return "\(Int(minutes)) minutes"
        }
    }
}

/// A slider with two knobs, for a range (low...high). The scale is logarithmic, so short spans like 10–20 s get
/// as much room as long ones. Drag a knob, or click the track to move the nearer one there.
struct RangeSlider: View {
    @Binding var low: Double
    @Binding var high: Double
    var range: ClosedRange<Double>
    var snap: (Double) -> Double = { $0 }

    private let knob: CGFloat = 18
    @State private var dragging: Int?      // 0 = low, 1 = high

    private func position(_ v: Double) -> Double {
        let a = log(range.lowerBound), z = log(range.upperBound)
        return (log(min(range.upperBound, max(range.lowerBound, v))) - a) / (z - a)
    }

    private func value(_ p: Double) -> Double {
        let a = log(range.lowerBound), z = log(range.upperBound)
        return min(range.upperBound, max(range.lowerBound, snap(exp(a + min(1, max(0, p)) * (z - a)))))
    }

    var body: some View {
        GeometryReader { geo in
            let span = max(1, geo.size.width - knob)
            let x0 = CGFloat(position(low)) * span, x1 = CGFloat(position(max(low, high))) * span
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.12))
                    .frame(height: 4)
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: max(4, x1 - x0), height: 4)
                    .offset(x: x0 + knob / 2)
                thumb(1, x: x1, span: span)
                thumb(0, x: x0, span: span)
            }
            .frame(height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                let p = Double((g.location.x - knob / 2) / span)
                if dragging == nil {
                    // Start with the nearer knob; when they sit together, the drag direction decides.
                    let dl = abs(g.startLocation.x - knob / 2 - x0), dh = abs(g.startLocation.x - knob / 2 - x1)
                    if abs(dl - dh) < 1 { dragging = g.location.x < g.startLocation.x ? 0 : (g.location.x > g.startLocation.x ? 1 : nil) }
                    else { dragging = dl < dh ? 0 : 1 }
                    if dragging == nil { return }
                }
                let v = value(p)
                if dragging == 0 { low = min(v, high) } else { high = max(v, low) }
            }.onEnded { _ in dragging = nil })
        }
        .frame(height: 22)
    }

    private func thumb(_ which: Int, x: CGFloat, span: CGFloat) -> some View {
        Circle()
            .fill(Color.white)
            .overlay(Circle().strokeBorder(Color.black.opacity(0.15), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.3), radius: 1, y: 0.5)
            .frame(width: knob, height: knob)
            .offset(x: x)
            .accessibilityElement()
            .accessibilityLabel(which == 0 ? "Shortest" : "Longest")
            .accessibilityValue("\(Int(which == 0 ? low : high)) seconds")
            .accessibilityAdjustableAction { direction in
                let current = which == 0 ? low : high
                let step = Double(direction == .increment ? 1 : -1) * 0.03
                let v = value(position(current) + step)
                if which == 0 { low = min(v, high) } else { high = max(v, low) }
            }
    }
}
