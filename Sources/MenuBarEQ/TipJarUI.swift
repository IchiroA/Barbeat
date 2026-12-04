// Barbeat · Ichiro Ashihara (@IchiroA) · MIT License
#if APP_STORE
import SwiftUI
import AppKit
import StoreKit

/// The tip jar's own small window: "♥ Tip Jar" in the panel footer and at the bottom of the Settings sidebar.
@MainActor
enum TipJarWindow {
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let host = NSHostingController(rootView: TipJarView(jar: .shared).padding(20).frame(width: 420))
            let window = NSWindow(contentViewController: host)
            window.title = "Tip Jar"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

/// Three tip buttons with the App Store's prices, and a thank-you.
struct TipJarView: View {
    @ObservedObject var jar: TipJar
    /// Off on Settings › General, where the section already has a title.
    var header = true
    @Environment(\.purchase) private var purchase

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if header {
                HStack(spacing: 8) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.pink)
                    Text("Leave a tip").font(.title3.weight(.semibold))
                }
            }
            Text("If Barbeat brightens your day, you can leave a tip. Tips are a thank-you: they don't unlock anything, and every feature is already yours.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !jar.options.isEmpty {
                HStack(spacing: 10) {
                    ForEach(jar.options) { tile($0) }
                }
            }
            status
        }
        .task { await jar.loadIfNeeded() }
    }

    private func tile(_ option: TipJar.Option) -> some View {
        Button {
            Task { await jar.buy(option.id) { try await purchase($0) } }
        } label: {
            VStack(spacing: 4) {
                if jar.state == .buying(option.id) {
                    ProgressView().controlSize(.small).frame(height: 20)
                } else {
                    Image(systemName: option.symbol)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(height: 20)
                }
                Text(option.name).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
                Text(option.price).font(.callout.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .disabled(jar.isBusy)
        .help("Leave a \(option.price) tip")
    }

    @ViewBuilder
    private var status: some View {
        switch jar.state {
        case .loading:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Opening the tip jar…").font(.caption).foregroundStyle(.secondary)
            }
        case .unavailable(let message):
            HStack(spacing: 10) {
                Text(message).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try Again") { Task { await jar.load() } }.controlSize(.small)
            }
        case .buying:
            Text("Waiting for the App Store…").font(.caption).foregroundStyle(.secondary)
        case .waiting:
            Text("Your tip is waiting for approval. Thank you!").font(.caption).foregroundStyle(.secondary)
        case .thanked:
            Label("Thank you so much! \(given)", systemImage: "heart.fill")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.pink)
        case .failed(let message):
            Text(message).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .ready:
            if jar.tipsGiven > 0 {
                Text(given).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var given: String {
        jar.tipsGiven == 1 ? "You've left 1 tip." : "You've left \(jar.tipsGiven) tips."
    }
}
#endif
