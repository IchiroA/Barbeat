// Part of Barbeat, by Ichiro Ashihara (@IchiroA). MIT License.
import AppKit
import ColorSync
import Combine

/// The display full-screen effects play on (`effects.display`): always the same one, or wherever the pointer is.
/// It's remembered by the display's own ID, so it's found again after unplugging it, whichever port it comes back on.
final class DisplayOutput: ObservableObject {
    static let shared = DisplayOutput()

    struct Display: Identifiable, Hashable {
        let id: String
        let name: String
    }

    /// The displays connected now (mirrored ones count as one; an AirPlay display counts once it extends the desktop).
    @Published private(set) var connected: [Display] = []
    /// The chosen one (nil: where the pointer is).
    @Published private(set) var chosen: Display?
    /// The chosen display went away in the middle of a show, which waits for it.
    @Published var waiting = false
    /// Called when the choice or the connected displays changed.
    var onChange: [() -> Void] = []

    private let defaults = UserDefaults.standard
    private var settle: DispatchWorkItem?

    private init() {
        if let id = defaults.string(forKey: "effects.display") {
            chosen = Display(id: id, name: defaults.string(forKey: "effects.displayName") ?? "Display")
        }
        refresh()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            // Plugging in a display sends a burst of these: wait until it settles.
            self?.settle?.cancel()
            let work = DispatchWorkItem { self?.refresh(); self?.onChange.forEach { $0() } }
            self?.settle = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
        }
    }

    func choose(_ id: String?) {
        guard id != chosen?.id else { return }
        chosen = id.flatMap { id in connected.first { $0.id == id } }
        defaults.set(chosen?.id, forKey: "effects.display")
        defaults.set(chosen?.name, forKey: "effects.displayName")
        onChange.forEach { $0() }
    }

    /// The chosen display's screen, while it's connected.
    var chosenScreen: NSScreen? {
        guard let chosen else { return nil }
        // By its ID; failing that by name (AirPlay displays can come back with a new one).
        return NSScreen.screens.first { Self.id(of: $0) == chosen.id }
            ?? { let same = NSScreen.screens.filter { $0.localizedName == chosen.name }; return same.count == 1 ? same[0] : nil }()
    }

    static var pointerScreen: NSScreen? {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.screens.first
    }

    /// Where a show starts: the chosen display, or where the pointer is.
    var startScreen: NSScreen? { chosenScreen ?? Self.pointerScreen }

    enum Move { case stay, wait, to(NSScreen) }

    /// What a show on display `id`, which had `frame`, should do now. `waiting`: it lost its display and is hidden.
    func move(from id: CGDirectDisplayID, frame: NSRect, waiting: Bool) -> Move {
        let here = NSScreen.screens.first { $0.displayID == id }
        if chosen != nil {
            if let screen = chosenScreen { return !waiting && screen.displayID == id && screen.frame == frame ? .stay : .to(screen) }
            // Gone in the middle of a show: don't cover another screen, wait for it.
            if waiting || here == nil { return .wait }
        }
        guard let here else { return Self.pointerScreen.map { .to($0) } ?? .wait }
        return !waiting && here.frame == frame ? .stay : .to(here)
    }

    /// What the pad says about it, if anything.
    var note: String? {
        guard let chosen, chosenScreen == nil else { return nil }
        return waiting ? "\(chosen.name) was disconnected. The show carries on when it's back."
            : "\(chosen.name) isn't connected, so effects play where the pointer is."
    }

    private func refresh() {
        var names: [String: Int] = [:]
        connected = NSScreen.screens.map { screen in
            let n = names[screen.localizedName, default: 0] + 1
            names[screen.localizedName] = n
            return Display(id: Self.id(of: screen), name: screen.localizedName + (n > 1 ? " (\(n))" : ""))
        }
        // It came back with a new ID: remember that one.
        if let chosen, !connected.contains(where: { $0.id == chosen.id }), let screen = chosenScreen {
            self.chosen = Display(id: Self.id(of: screen), name: chosen.name)
            defaults.set(self.chosen?.id, forKey: "effects.display")
        }
    }

    private static func id(of screen: NSScreen) -> String {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(screen.displayID)?.takeRetainedValue() else { return "display-\(screen.displayID)" }
        return CFUUIDCreateString(nil, uuid) as String
    }
}
