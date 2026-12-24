import AppKit
import SwiftUI

/// A key plus modifiers, in menu key-equivalent form: a lowercase
/// character or a function-key character (arrows, ⌫, F1…).
nonisolated struct Shortcut: Codable, Hashable, Sendable {
    var key: String
    var mods: UInt

    static let relevant: NSEvent.ModifierFlags =
        [.command, .option, .control, .shift]

    var flags: NSEvent.ModifierFlags { .init(rawValue: mods) }

    init(key: String, mods: NSEvent.ModifierFlags) {
        self.key = key.lowercased()
        self.mods = mods.intersection(Self.relevant).rawValue
    }

    /// What a key press types, ignoring Shift's effect on the character
    /// (⌥⇧1 is "1" with ⌥⇧, not "!"). Enter counts as Return.
    init?(event e: NSEvent) {
        guard var c = e.characters(byApplyingModifiers: []), c.count == 1
        else { return nil }
        if c == "\u{3}" { c = "\r" }
        if c == "\u{7f}" { c = "\u{8}" }
        self.init(key: c, mods: e.modifierFlags)
    }

    /// Enter (keypad, or fn-Return) retyped as Return. Shortcuts store
    /// Enter as "\r", but menus match the raw "\u{3}", so without this
    /// a menu command bound to ↩ ignores Enter.
    static func enterAsReturn(_ e: NSEvent) -> NSEvent {
        guard e.type == .keyDown || e.type == .keyUp,
              e.charactersIgnoringModifiers == "\u{3}" else { return e }
        return NSEvent.keyEvent(
            with: e.type, location: e.locationInWindow,
            modifierFlags: e.modifierFlags, timestamp: e.timestamp,
            windowNumber: e.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: e.isARepeat,
            keyCode: 36) ?? e
    }

    var display: String {
        let f = flags
        var s = ""
        if f.contains(.control) { s += "⌃" }
        if f.contains(.option) { s += "⌥" }
        if f.contains(.shift) { s += "⇧" }
        if f.contains(.command) { s += "⌘" }
        return s + Self.name(key)
    }

    private static func name(_ k: String) -> String {
        guard let u = k.unicodeScalars.first?.value else { return k }
        switch u {
        case 0x20: return "Space"
        case 0x0d: return "↩"
        case 0x09: return "⇥"
        case 0x08, 0x7f: return "⌫"
        case 0xF700: return "↑"
        case 0xF701: return "↓"
        case 0xF702: return "←"
        case 0xF703: return "→"
        case 0xF728: return "⌦"
        case 0xF729: return "↖"
        case 0xF72B: return "↘"
        case 0xF72C: return "⇞"
        case 0xF72D: return "⇟"
        case 0xF704...0xF70F: return "F\(u - 0xF704 + 1)"
        default: return k.uppercased()
        }
    }
}

/// One rebindable command: a main-menu item or a grid/list key.
struct Command: Identifiable, Hashable {
    let id: String
    let group: String
    let title: String
    let fallback: Shortcut?

    static func menu(_ s: MenuSpec) -> Command {
        Command(id: s.menu + "/" + s.title + (s.hidden ? " (alt)" : ""),
                group: s.menu,
                title: s.title + (s.hidden ? " (alternate)" : ""),
                fallback: s.key.isEmpty ? nil
                    : Shortcut(key: s.key, mods: s.mods))
    }

    /// Id of the first menu command that runs `action`.
    static func id(_ action: Selector?, tag: Int = 0) -> String? {
        AppDelegate.menuTable.first {
            $0.action != nil && $0.action == action && $0.tag == tag
        }.map { menu($0).id }
    }

    static let all: [Command] = AppDelegate.menuTable
        .filter { $0.title != "-" && $0.action != nil }
        .map { menu($0) } + GridKey.allCases.map { $0.command }

    static let groups = AppDelegate.menuOrder + AppDelegate.submenus
        + [GridKey.group]
}

/// Keys handled by the grid and list themselves (no menu item).
enum GridKey: String, CaseIterable {
    case quickLook = "Quick Look"
    case rename = "Rename"
    case playForward = "Video: Play / Faster"
    case playBackward = "Video: Reverse / Faster"
    case pause = "Video: Pause"
    case previousFrame = "Video: Previous Frame"
    case nextFrame = "Video: Next Frame"
    case focusPlayer = "Video: Focus Player"

    static let group = "Grid & List"

    var command: Command {
        let key = switch self {
        case .quickLook: " "
        case .rename: "\r"
        case .playForward: "l"
        case .playBackward: "j"
        case .pause: "k"
        case .previousFrame: ","
        case .nextFrame: "."
        case .focusPlayer: "\t"
        }
        return Command(id: "Grid/\(self)", group: Self.group,
                       title: rawValue,
                       fallback: Shortcut(key: key, mods: []))
    }
}

/// User overrides on top of the defaults, saved in UserDefaults.
@Observable final class Shortcuts {
    static let shared = Shortcuts()
    private let store: UserDefaults
    /// id → chosen shortcut; a nil value means "no shortcut".
    private(set) var overrides: [String: Shortcut?]

    init(store: UserDefaults = .standard) {
        self.store = store
        overrides = store.data(forKey: "shortcuts").flatMap {
            try? JSONDecoder().decode([String: Shortcut?].self, from: $0)
        } ?? [:]
    }

    func shortcut(for c: Command) -> Shortcut? {
        if let o = overrides[c.id] { return o }
        return c.fallback
    }

    /// Command `id`'s current shortcut as menus show it ("⌘F").
    func label(_ id: String) -> String? {
        let c = Command.all.first { $0.id == id }
        assert(c != nil, "no command \(id)")
        return c.flatMap { shortcut(for: $0)?.display }
    }

    /// "Back (⌘[)", or just "Back" when the command has no shortcut.
    func tip(_ title: String, _ id: String) -> String {
        label(id).map { "\(title) (\($0))" } ?? title
    }

    /// Binds `s` to `c`, taking it off any other command so one key never
    /// does two things. Returns the titles of the commands it came from.
    @discardableResult
    func set(_ s: Shortcut?, for c: Command) -> [String] {
        var taken: [String] = []
        if let s {
            for other in Command.all
            where other.id != c.id && shortcut(for: other) == s {
                overrides[other.id] = .some(nil)
                taken.append(other.title)
            }
        }
        overrides[c.id] = s == c.fallback ? nil : .some(s)
        save()
        return taken
    }

    func resetAll() {
        overrides = [:]
        save()
    }

    /// Replaces every override (a settings import). Ids of commands that
    /// no longer exist are skipped and returned; a key bound twice goes
    /// to the later command, as when recording.
    func replace(with new: [String: Shortcut?]) -> [String] {
        overrides = [:]
        var skipped: [String] = []
        for (id, s) in new.sorted(by: { $0.key < $1.key }) {
            guard let c = Command.all.first(where: { $0.id == id }) else {
                skipped.append(id)
                continue
            }
            for other in Command.all where s != nil && other.id != id
                && shortcut(for: other) == s
            {
                overrides[other.id] = .some(nil)
            }
            overrides[id] = s == c.fallback ? nil : .some(s)
        }
        save()
        return skipped
    }

    func gridKey(for e: NSEvent) -> GridKey? {
        guard let s = Shortcut(event: e) else { return nil }
        return GridKey.allCases.first { shortcut(for: $0.command) == s }
    }

    private func save() {
        store.set(try? JSONEncoder().encode(overrides), forKey: "shortcuts")
        if self === Self.shared { apply(to: NSApp?.mainMenu) }
    }

    /// Writes the current shortcuts into menu items tagged with a
    /// command id (see `AppDelegate.buildMenu`).
    func apply(to menu: NSMenu?) {
        let byID = Dictionary(uniqueKeysWithValues:
            Command.all.map { ($0.id, $0) })
        for item in menu?.items ?? [] {
            apply(to: item.submenu)
            guard let id = item.identifier?.rawValue, let c = byID[id]
            else { continue }
            let s = shortcut(for: c)
            item.keyEquivalent = s?.key ?? ""
            item.keyEquivalentModifierMask = s?.flags ?? []
        }
    }
}

/// Settings tab: every command with a click-to-record shortcut.
struct ShortcutsView: View {
    let store = Shortcuts.shared
    @State private var recording: String?
    @State private var monitor: Any?
    @State private var note = "Click a shortcut, then press the new keys. "
        + "Esc cancels."

    var body: some View {
        VStack(spacing: 0) {
            List {
                ForEach(Command.groups, id: \.self) { group in
                    Section(group) {
                        ForEach(Command.all.filter { $0.group == group }) {
                            row($0)
                        }
                    }
                }
            }
            HStack {
                Text(note).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Restore Defaults") {
                    store.resetAll()
                    note = "All shortcuts restored."
                }
            }
            .padding(12)
        }
        .frame(width: 520, height: 560)
        .onDisappear(perform: stop)
    }

    private func row(_ c: Command) -> some View {
        HStack {
            Text(c.title)
            Spacer()
            Button(recording == c.id ? "Type shortcut…"
                   : store.shortcut(for: c)?.display ?? "—") { start(c) }
                .monospaced()
                .contextMenu {
                    Button("Clear") { store.set(nil, for: c) }
                    Button("Restore Default") {
                        record(c.fallback, for: c)
                    }
                }
        }
    }

    private func start(_ c: Command) {
        stop()
        recording = c.id
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            MainActor.assumeIsolated {
                if e.keyCode != 53, let s = Shortcut(event: e) {
                    record(s, for: c)
                }
                stop()
            }
            return nil
        }
    }

    private func record(_ s: Shortcut?, for c: Command) {
        let taken = store.set(s, for: c)
        note = taken.isEmpty ? "\(c.title): \(s?.display ?? "none")"
            : "\(s?.display ?? "") moved from \(taken.joined(separator: ", "))"
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
    }
}
