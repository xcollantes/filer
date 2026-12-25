import AppKit
import SwiftUI

/// One row of the power menu: a menu command, a setting, or a file or
/// folder.
struct PowerItem: Identifiable {
    enum Action {
        case menu(NSMenuItem), settings(String), file(URL)
        /// Flips an on/off setting (a UserDefaults key).
        case toggle(String)
        /// Picks an app (or, with `app` false, a folder) for a setting.
        case choose(String, app: Bool)
    }
    let id: String
    let title: String
    var detail: String
    var shortcut = ""
    var checked = false
    /// Matched UTF-16 offsets in `title`, shown in bold (⌘P).
    var marks: [Int] = []
    let action: Action
}

/// ⌘K: search the menus (with their shortcuts), settings, and files and
/// folders (Spotlight, in the home folder and the current folder), the
/// most recently modified or added files first.
/// ⌘P: fuzzy search of everything under the current folder.
@Observable final class PowerMenu {
    var text = "" { didSet { search() } }
    var index = 0
    private(set) var results: [PowerItem] = []
    let prompt: String
    @ObservationIgnored private let quickOpen: Bool
    @ObservationIgnored private let root: URL
    @ObservationIgnored private var tree: [QuickOpen.Item] = []
    @ObservationIgnored private var scan: Task<Void, Never>?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var commands: [PowerItem] = []
    @ObservationIgnored private var files: [PowerItem] = []
    @ObservationIgnored private let query = NSMetadataQuery()
    private static let dates = [NSMetadataItemFSContentChangeDateKey,
                                NSMetadataItemDateAddedKey]
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private weak var browser: BrowserWindowController?
    @ObservationIgnored fileprivate weak var panel: NSPanel?

    /// Settings set right here; Keyboard Shortcuts opens its tab.
    static let settings: [(String, PowerItem.Action)] = [
        ("Image Editor", .choose("imageEditor", app: true)),
        ("Video Editor", .choose("videoEditor", app: true)),
        ("Terminal", .choose(Terminal.key, app: true)),
        ("Folder New Windows Open", .choose("newWindowFolder", app: false)),
        ("New Windows Open on the Home Page", .toggle(HomeView.key)),
        ("Blur Images and Videos", .toggle(Blur.key)),
        ("Turn Blur On When Filer Opens", .toggle(Blur.onLaunchKey)),
        ("Strip Metadata When Dragging", .toggle(DragOut.key)),
        ("Keyboard Shortcuts", .settings("Shortcuts")),
    ]

    /// The settings rows: toggles carry their state, choices their value.
    static func settingItems(_ d: UserDefaults = .standard) -> [PowerItem] {
        settings.map { title, action in
            var item = PowerItem(id: "settings/" + title, title: title,
                                 detail: "Settings", action: action)
            switch action {
            case .toggle(let key): item.checked = d.bool(forKey: key)
            case .choose(let key, _):
                if let path = d.string(forKey: key), !path.isEmpty {
                    item.detail += " · "
                        + FileManager.default.displayName(atPath: path)
                }
            default: break
            }
            return item
        }
    }

    init(browser: BrowserWindowController, quickOpen: Bool = false) {
        self.browser = browser
        self.quickOpen = quickOpen
        root = browser.model.folder
        prompt = quickOpen ? "Search files and folders in "
            + FileManager.default.displayName(atPath: root.path)
            : "Search commands, settings, files and folders"
        if quickOpen {
            scan = Task { [weak self, root] in
                let found = await QuickOpen.scan(root)
                guard let self else { return }
                tree = found
                search()
            }
            return
        }
        // Validate now, while the browser window is still key, so
        // disabled commands drop out and toggles show their state.
        commands = Self.commands(in: NSApp.mainMenu ?? NSMenu())
            + Self.settingItems()
        query.searchScopes = [NSMetadataQueryUserHomeScope,
                              browser.model.folder]
        query.valueListAttributes = Self.dates  // fetched up front
        for name in [Notification.Name.NSMetadataQueryDidFinishGathering,
                     .NSMetadataQueryDidUpdate]
        {
            observers.append(NotificationCenter.default.addObserver(
                forName: name, object: query, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.gathered() }
            })
        }
        search()
    }

    isolated deinit {
        scan?.cancel()
        task?.cancel()
        query.stop()
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// Every enabled command in `menu` with its current shortcut.
    static func commands(in menu: NSMenu, path: String = "") -> [PowerItem] {
        menu.update()
        return menu.items.flatMap { item -> [PowerItem] in
            if let sub = item.submenu, item.identifier == nil {
                return commands(in: sub, path: path.isEmpty ? item.title
                                    : path + " › " + item.title)
            }
            guard let id = item.identifier?.rawValue, !item.isHidden,
                  item.isEnabled,
                  item.action != #selector(
                      BrowserWindowController.showPowerMenu(_:))
            else { return [] }
            let key = item.keyEquivalent.isEmpty ? ""
                : Shortcut(key: item.keyEquivalent,
                           mods: item.keyEquivalentModifierMask).display
            return [PowerItem(id: id, title: item.title, detail: path,
                              shortcut: key, checked: item.state == .on,
                              action: .menu(item))]
        }
    }

    /// Items whose title (or menu name) holds every typed word.
    static func filter(_ items: [PowerItem], _ text: String) -> [PowerItem] {
        let words = text.lowercased().split(separator: " ")
        return items.filter { item in
            let hay = (item.detail + " " + item.title).lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }

    private func search() {
        index = 0
        if quickOpen {
            fuzzy()
            return
        }
        query.stop()
        files = []
        let q = text.trimmingCharacters(in: .whitespaces)
        if q.count >= 2 {
            query.predicate = NSPredicate(
                format: "%K CONTAINS[cd] %@", NSMetadataItemFSNameKey, q)
            query.start()
        }
        update()
    }

    /// Scores the scanned tree off the main thread; a keystroke cancels
    /// the previous search.
    private func fuzzy() {
        task?.cancel()
        let (q, tree, root) = (text, tree, root)
        task = Task { [weak self] in
            let hits = await QuickOpen.search(q, in: tree)
            guard !Task.isCancelled, let self else { return }
            files = hits.map {
                let folder = ($0.item.path as NSString)
                    .deletingLastPathComponent
                return PowerItem(
                    id: "file/" + $0.item.path, title: $0.item.name,
                    detail: folder, marks: $0.marks,
                    action: .file(root.appendingPathComponent($0.item.path)))
            }
            update()
        }
    }

    private func gathered() {
        query.disableUpdates()
        defer { query.enableUpdates() }
        // Sorted here: a query can't sort by the later of two dates.
        let newest = (0..<query.resultCount).map { i in
            (i, Self.dates.compactMap {
                query.value(ofAttribute: $0, forResultAt: i) as? Date
            }.max() ?? .distantPast)
        }.sorted { $0.1 > $1.1 }.prefix(40).map(\.0)
        let paths = newest.compactMap {
            (query.result(at: $0) as? NSMetadataItem)?
                .value(forAttribute: NSMetadataItemPathKey) as? String
        }
        files = paths.map {
            let url = URL(fileURLWithPath: $0)
            return PowerItem(
                id: "file/" + $0, title: url.lastPathComponent,
                detail: (url.deletingLastPathComponent().path as NSString)
                    .abbreviatingWithTildeInPath,
                action: .file(url))
        }
        update()
    }

    private func update() {
        results = Self.filter(commands, text) + files
        index = min(index, max(results.count - 1, 0))
    }

    func move(_ by: Int) {
        guard !results.isEmpty else { return }
        index = (index + by + results.count) % results.count
    }

    func run(_ i: Int? = nil) {
        guard let item = results[safe: i ?? index] else { return }
        panel?.close()
        guard let browser else { return }
        browser.window?.makeKeyAndOrderFront(nil)
        switch item.action {
        case .menu(let menuItem):
            guard let menu = menuItem.menu else { return }
            menu.performActionForItem(at: menu.index(of: menuItem))
        case .settings(let tab):
            UserDefaults.standard.set(tab, forKey: "settingsTab")
            AppDelegate.shared.showSettings(nil)
        case .toggle(let key):
            let d = UserDefaults.standard
            d.set(!d.bool(forKey: key), forKey: key)
        case .choose(let key, let app):
            if let url = SettingsView.pick(app: app) {
                UserDefaults.standard.set(url.path, forKey: key)
            }
        case .file(let url):
            if url.isFolder {
                browser.navigate(url)
            } else {
                browser.navigate(url.deletingLastPathComponent())
                browser.model.reload(select: [url])
            }
        }
    }

    /// Opens the power menu (or ⌘P's Quick Open) over `browser`'s window.
    static func show(over browser: BrowserWindowController,
                     quickOpen: Bool = false)
    {
        guard let window = browser.window else { return }
        let menu = PowerMenu(browser: browser, quickOpen: quickOpen)
        let panel = PowerPanel(
            contentRect: .zero,
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered, defer: false)
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton,
                  .zoomButton]
        {
            panel.standardWindowButton(b)?.isHidden = true
        }
        panel.isReleasedWhenClosed = false
        panel.contentViewController = NSHostingController(
            rootView: PowerMenuView(menu: menu))
        menu.panel = panel
        // Size the panel to its content first, or the maths below would
        // centre a zero-size panel.
        panel.setContentSize(panel.contentViewController!.view.fittingSize)
        let f = window.frame, size = panel.frame.size
        // Centred on the window, kept on its screen.
        var origin = NSPoint(x: f.midX - size.width / 2,
                             y: f.midY - size.height / 2)
        if let screen = window.screen?.visibleFrame {
            origin.x = min(max(origin.x, screen.minX),
                           screen.maxX - size.width)
            origin.y = min(max(origin.y, screen.minY),
                           screen.maxY - size.height)
        }
        panel.setFrameOrigin(origin)
        panel.makeKeyAndOrderFront(nil)
    }
}

/// Closes on Esc or when it loses focus, like Spotlight.
private final class PowerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }
    override func resignKey() {
        super.resignKey()
        close()
    }
}

private extension URL {
    var isFolder: Bool {
        let v = try? resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return v?.isDirectory == true && v?.isPackage != true
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

struct PowerMenuView: View {
    @Bindable var menu: PowerMenu
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            TextField(menu.prompt, text: $menu.text)
                .textFieldStyle(.plain)
                .font(.title2)
                .padding(14)
                .focused($focused)
                .onAppear { focused = true }
                .onSubmit { menu.run() }
                .onKeyPress(.downArrow) { menu.move(1); return .handled }
                .onKeyPress(.upArrow) { menu.move(-1); return .handled }
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(menu.results.enumerated()),
                                id: \.element.id)
                        { i, item in
                            row(item, selected: i == menu.index)
                                .id(i)
                                .contentShape(Rectangle())
                                .onTapGesture { menu.run(i) }
                        }
                    }
                    .padding(6)
                }
                .onChange(of: menu.index) { proxy.scrollTo(menu.index) }
            }
        }
        .frame(width: 640, height: 420)
    }

    private func row(_ item: PowerItem, selected: Bool) -> some View {
        HStack(spacing: 10) {
            icon(item).frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(label(item)).lineLimit(1)
                if !item.detail.isEmpty {
                    Text(item.detail).font(.caption).lineLimit(1)
                        .truncationMode(.head)
                        .foregroundStyle(selected ? .white.opacity(0.8)
                            : .secondary)
                }
            }
            Spacer()
            if item.checked { Image(systemName: "checkmark") }
            Text(item.shortcut)
                .font(.system(.body, design: .rounded))
                .foregroundStyle(selected ? .white : .secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .foregroundStyle(selected ? .white : .primary)
        .background(selected ? Color.accentColor : .clear,
                    in: RoundedRectangle(cornerRadius: 6))
    }

    /// The title with ⌘P's matched characters in bold.
    private func label(_ item: PowerItem) -> AttributedString {
        guard !item.marks.isEmpty else { return AttributedString(item.title) }
        let marks = Set(item.marks)
        var out = AttributedString()
        var offset = 0
        for c in item.title {
            var piece = AttributedString(String(c))
            if marks.contains(offset) {
                piece.inlinePresentationIntent = .stronglyEmphasized
            }
            out.append(piece)
            offset += c.utf16.count
        }
        return out
    }

    @ViewBuilder private func icon(_ item: PowerItem) -> some View {
        switch item.action {
        case .file(let url):
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
        case .settings, .toggle, .choose: Image(systemName: "gearshape")
        case .menu: Image(systemName: "command")
        }
    }
}
