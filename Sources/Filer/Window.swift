import AppKit
import SwiftUI

/// One tab: window, split view (sidebar | content | preview), toolbar,
/// Go and View commands.
final class BrowserWindowController: NSWindowController, NSWindowDelegate,
    NSToolbarDelegate, NSMenuItemValidation, NSSearchFieldDelegate,
    NSSharingServicePickerToolbarItemDelegate
{
    let model: BrowserModel
    let content: ContentController
    private let split = NSSplitViewController()
    private var sidebarItem: NSSplitViewItem!
    private var inspectorItem: NSSplitViewItem!
    private let localUndo = UndoManager()
    private var search: NSSearchToolbarItem?
    private var viewGroup: NSToolbarItemGroup?
    private var kindGroup: NSToolbarItemGroup?
    private weak var goField: NSTextField?
    private weak var titleLabel: NSTextField?

    static let places: [URL] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            URL(fileURLWithPath: "/Volumes"), home,
            home.appendingPathComponent("Desktop"),
            home.appendingPathComponent("Documents"),
            home.appendingPathComponent("Downloads"),
            home.appendingPathComponent(
                "Library/Mobile Documents/com~apple~CloudDocs"),
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/Applications/Utilities"),
        ]
    }()

    init(folder: URL) {
        model = BrowserModel(folder: folder)
        content = ContentController(model: model)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable,
                        .fullSizeContentView],
            backing: .buffered, defer: false)
        window.tabbingMode = .automatic  // ⌘N = window, ⌘T = tab
        window.tabbingIdentifier = "FilerBrowser"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        let sidebar = NSHostingController(rootView: SidebarView(
            model: model, open: { [weak self] url in
                // ⌘-click opens the folder in a new tab, as in Finder.
                let e = NSApp.currentEvent
                if e?.modifierFlags.contains(.command) == true {
                    self?.openTab(url)
                } else {
                    // Arrow keys keep the keyboard in the sidebar.
                    self?.navigate(url, focus: e?.type != .keyDown)
                }
            }))
        let inspector = NSHostingController(
            rootView: InspectorView(model: model))
        sidebar.sizingOptions = []
        inspector.sizingOptions = []
        sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 180
        sidebarItem.maximumThickness = 320
        let middle = NSSplitViewItem(viewController: content)
        middle.minimumThickness = 320
        inspectorItem = NSSplitViewItem(inspectorWithViewController: inspector)
        inspectorItem.minimumThickness = 260
        inspectorItem.maximumThickness = 900
        split.splitViewItems = [sidebarItem, middle, inspectorItem]
        split.splitView.identifier = .init(Self.panels)
        split.splitView.autosaveName = Self.panels
        window.contentViewController = split
        window.setContentSize(NSSize(width: 1280, height: 800))
        let toolbar = NSToolbar(identifier: "FilerToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        // Our own title with the app icon, drawn in the title bar (a
        // unified toolbar hides the document icon until hover, and
        // toolbar items get a glass pill).
        window.titleVisibility = .hidden
        addTitle(to: window)
        track { [weak self] in self?.folderChanged() }
    }

    required init?(coder: NSCoder) { fatalError() }

    private static let frameName = "FilerBrowser"
    /// AppKit saves the panel widths under this name.
    private static let panels = "FilerPanels"

    /// For the next launch and new windows to open at.
    func saveFrame() {
        guard let window, !window.styleMask.contains(.fullScreen)
        else { return }
        window.saveFrame(usingName: Self.frameName)
    }

    func restoreFrame() {
        if window?.setFrameUsingName(Self.frameName) != true {
            window?.center()
        }
    }

    private func addTitle(to window: NSWindow) {
        guard let frame = window.contentView?.superview,
              let close = window.standardWindowButton(.closeButton)
        else { return }
        // Clicking the icon opens the power menu.
        let icon = NSButton(image: NSApp.applicationIconImage, target: self,
                            action: #selector(showPowerMenu(_:)))
        icon.isBordered = false
        icon.imageScaling = .scaleProportionallyUpOrDown
        track { [weak icon] in
            icon?.toolTip = Shortcuts.shared.tip("Power Menu",
                                                 "Go/Power Menu…")
        }
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 15, weight: .bold)
        label.lineBreakMode = .byTruncatingTail
        titleLabel = label
        let title = NSStackView(views: [icon, label])
        title.spacing = 6
        title.translatesAutoresizingMaskIntoConstraints = false
        frame.addSubview(title)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 30),
            icon.heightAnchor.constraint(equalToConstant: 30),
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 260),
            // Follows the content pane as the sidebar opens and closes.
            title.leadingAnchor.constraint(
                equalTo: content.view.leadingAnchor, constant: 14),
            title.centerYAnchor.constraint(equalTo: close.centerYAnchor),
        ])
    }

    private func folderChanged() {
        guard let window else { return }
        let url = model.folder
        window.title = model.home ? "Filer"
            : FileManager.default.displayName(atPath: url.path)
        window.representedURL = model.home ? nil : url
        titleLabel?.stringValue = window.title
        viewGroup?.selectedIndex = model.viewMode.rawValue
        kindGroup?.selectedIndex = model.kind.rawValue
    }

    func navigate(_ url: URL, focus: Bool = true) {
        model.go(to: url)
        // Focus returns to the grid after a sidebar click.
        if focus { DispatchQueue.main.async { self.content.focusBrowser() } }
    }

    // MARK: Window delegate

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        // Typing undo inside a text field stays local.
        window.firstResponder is NSText ? localUndo : Undo.manager
    }

    func windowWillClose(_ notification: Notification) {
        AppDelegate.shared.closed(self)
    }

    override func newWindowForTab(_ sender: Any?) {
        openTab(model.folder,
                home: UserDefaults.standard.bool(forKey: HomeView.key))
    }

    func openTab(_ url: URL, home: Bool = false) {
        let c = AppDelegate.shared.makeController(folder: url)
        c.model.home = home
        window?.addTabbedWindow(c.window!, ordered: .above)
        c.window?.makeKeyAndOrderFront(nil)
    }

    override func cancelOperation(_ sender: Any?) { content.focusBrowser() }

    /// ⌘1–⌘8 pick that tab and ⌘9 the last one, as in browsers.
    private func tab(_ n: Int) -> NSWindow? {
        let tabs = window?.tabbedWindows ?? window.map { [$0] } ?? []
        return n == 9 ? tabs.last : n <= tabs.count ? tabs[n - 1] : nil
    }

    @objc func selectTab(_ sender: NSMenuItem) {
        tab(sender.tag)?.makeKeyAndOrderFront(nil)
    }

    // MARK: Go

    @objc func goBack(_ sender: Any?) { model.goBack() }
    @objc func goForward(_ sender: Any?) { model.goForward() }
    @objc func goUp(_ sender: Any?) { model.goUp() }

    @objc func goPlace(_ sender: NSMenuItem) {
        navigate(Self.places[sender.tag])
    }

    @objc func showPowerMenu(_ sender: Any?) { PowerMenu.show(over: self) }
    @objc func showQuickOpen(_ sender: Any?) {
        PowerMenu.show(over: self, quickOpen: true)
    }
    @objc func showHomePage(_ sender: Any?) { model.home = true }

    @objc func goToFolder(_ sender: Any?) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "Go to Folder"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 380,
                                              height: 24))
        field.stringValue = (model.folder.path as NSString)
            .abbreviatingWithTildeInPath
        field.placeholderString = "Path (Tab completes)"
        field.delegate = self
        goField = field
        alert.accessoryView = field
        alert.addButton(withTitle: "Go")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] r in
            guard r == .alertFirstButtonReturn else { return }
            let path = (field.stringValue as NSString).expandingTildeInPath
            var dir: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &dir)
            {
                let url = URL(fileURLWithPath: path)
                if dir.boolValue {
                    self?.navigate(url)
                } else {
                    self?.navigate(url.deletingLastPathComponent())
                    self?.model.reload(select: [url])
                }
            } else {
                NSSound.beep()
            }
        }
    }

    /// Tab in Go to Folder completes the path.
    func control(_ control: NSControl, textView: NSTextView,
                 doCommandBy sel: Selector) -> Bool
    {
        guard control === goField,
              sel == #selector(NSResponder.insertTab(_:)) else { return false }
        let typed = (textView.string as NSString).expandingTildeInPath
        let dir = typed.hasSuffix("/") ? typed
            : (typed as NSString).deletingLastPathComponent
        let prefix = typed.hasSuffix("/") ? ""
            : (typed as NSString).lastPathComponent.lowercased()
        let names = ((try? FileManager.default.contentsOfDirectory(
            atPath: dir)) ?? []).filter {
            $0.lowercased().hasPrefix(prefix) && !$0.hasPrefix(".")
        }.sorted()
        guard let first = names.first else { NSSound.beep(); return true }
        var common = first
        for n in names.dropFirst() {
            common = String(common.commonPrefix(with: n,
                                                options: .caseInsensitive))
        }
        let done = (dir as NSString).appendingPathComponent(common)
        textView.string = (done as NSString).abbreviatingWithTildeInPath
            + (names.count == 1 ? "/" : "")
        return true
    }

    func controlTextDidChange(_ note: Notification) {
        if let field = note.object as? NSSearchField,
           field === search?.searchField
        {
            model.filterText = field.stringValue
        }
    }

    // MARK: View

    @objc func showGrid(_ sender: Any?) { model.viewMode = .grid }
    @objc func showList(_ sender: Any?) { model.viewMode = .list }
    @objc func zoomIn(_ sender: Any?) {
        model.tileSize = min(600, model.tileSize * 1.25)
    }
    @objc func zoomOut(_ sender: Any?) {
        model.tileSize = max(80, model.tileSize / 1.25)
    }
    @objc func toggleFit(_ sender: Any?) { model.fit.toggle() }
    @objc func toggleNames(_ sender: Any?) { model.showNames.toggle() }
    @objc func toggleGrouping(_ sender: Any?) {
        UserDefaults.standard.set(!model.grouping, forKey: FileSets.key)
    }
    @objc func toggleHidden(_ sender: Any?) { model.showHidden.toggle() }

    @objc func sortBy(_ sender: NSMenuItem) {
        model.sort(by: SortKey(rawValue: sender.tag) ?? .added)
    }

    @objc func filterKind(_ sender: NSMenuItem) {
        model.kind = BrowserModel.Kind(rawValue: sender.tag) ?? .all
    }

    @objc func showInfo(_ sender: Any?) {
        if inspectorItem.isCollapsed {
            inspectorItem.animator().isCollapsed = false
        }
        model.infoRequest += 1
    }

    /// Here, not in the content, so it also works from the side player.
    @objc func saveLastFrame(_ sender: Any?) { content.saveLastFrames() }

    /// The frame the side player shows, for a single selected video.
    @objc func saveCurrentFrame(_ sender: Any?) { content.saveCurrentFrame() }

    // MARK: Focus

    @objc func focusSidebar(_ sender: Any?) {
        sidebarItem.isCollapsed = false
        let list = Self.first(in: sidebarItem.viewController.view) {
            $0 is NSTableView
        }
        window?.makeFirstResponder(list)
    }

    @objc func focusFiles(_ sender: Any?) { content.focusBrowser() }

    /// The video player, or else the first control in the side panel.
    @objc func focusPreview(_ sender: Any?) {
        inspectorItem.isCollapsed = false
        let panel = inspectorItem.viewController.view
        panel.layoutSubtreeIfNeeded()
        let player = model.playerView.flatMap {
            $0.isDescendant(of: panel) ? $0 : nil
        }
        let target = player ?? panel.subviews.lazy.compactMap {
            Self.first(in: $0) { $0.canBecomeKeyView }
        }.first
        if let target { window?.makeFirstResponder(target) }
        else { NSSound.beep() }
    }

    @objc func editDescription(_ sender: Any?) {
        inspectorItem.isCollapsed = false
        // After the panel lays out, or its field can't take focus.
        DispatchQueue.main.async { self.model.descriptionRequest += 1 }
    }

    private static func first(in v: NSView, where ok: (NSView) -> Bool)
        -> NSView?
    {
        if ok(v) { return v }
        for sub in v.subviews {
            if let hit = first(in: sub, where: ok) { return hit }
        }
        return nil
    }

    @objc func focusSearch(_ sender: Any?) {
        search?.beginSearchInteraction()
    }

    @objc func ejectVolume(_ sender: Any?) {
        let v = try? model.folder.resourceValues(forKeys: [.volumeURLKey])
        guard let vol = v?.volume, vol.path != "/" else { return }
        navigate(FileManager.default.homeDirectoryForCurrentUser)
        Places.shared.eject(vol)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let on: Bool? = switch item.action {
        case #selector(showGrid(_:)): model.viewMode == .grid
        case #selector(showList(_:)): model.viewMode == .list
        case #selector(toggleFit(_:)): model.fit
        case #selector(toggleNames(_:)): model.showNames
        case #selector(toggleGrouping(_:)): model.grouping
        case #selector(toggleHidden(_:)): model.showHidden
        case #selector(sortBy(_:)): model.sortKey.rawValue == item.tag
        case #selector(filterKind(_:)): model.kind.rawValue == item.tag
        default: nil
        }
        if let on { item.state = on ? .on : .off }
        switch item.action {
        case #selector(goBack(_:)): return !model.back.isEmpty
        case #selector(goForward(_:)): return !model.forward.isEmpty
        case #selector(selectTab(_:)): return tab(item.tag) != nil
        case #selector(saveLastFrame(_:)):
            return model.selectedEntries.contains { $0.item.isVideo }
        case #selector(saveCurrentFrame(_:)):
            return content.shownFrame != nil
        case #selector(editDescription(_:)):
            let sel = model.selectedEntries
            return sel.count == 1 && MediaFields.editable(sel[0].item)
        default: return true
        }
    }

    // MARK: Toolbar

    private enum ID {
        static let nav = NSToolbarItem.Identifier("nav")
        static let view = NSToolbarItem.Identifier("view")
        static let kind = NSToolbarItem.Identifier("kind")
        static let sort = NSToolbarItem.Identifier("sort")
        static let jobs = NSToolbarItem.Identifier("jobs")
        static let share = NSToolbarItem.Identifier("share")
        static let search = NSToolbarItem.Identifier("search")
        static let sidebar = NSToolbarItem.Identifier("sidebar")
        static let preview = NSToolbarItem.Identifier("preview")
    }

    func toolbarDefaultItemIdentifiers(_ t: NSToolbar)
        -> [NSToolbarItem.Identifier]
    {
        [ID.sidebar, .sidebarTrackingSeparator, .flexibleSpace,
         ID.nav, ID.view, ID.sort, ID.kind, ID.jobs, ID.share, ID.search,
         .inspectorTrackingSeparator, .flexibleSpace, ID.preview]
    }

    func toolbarAllowedItemIdentifiers(_ t: NSToolbar)
        -> [NSToolbarItem.Identifier]
    {
        toolbarDefaultItemIdentifiers(t) + [.space]
    }

    func toolbar(_ t: NSToolbar,
                 itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem?
    {
        func image(_ name: String) -> NSImage {
            NSImage(systemSymbolName: name, accessibilityDescription: name)!
        }
        switch id {
        case ID.nav:
            let g = NSToolbarItemGroup(
                itemIdentifier: id,
                images: [image("chevron.left"), image("chevron.right")],
                selectionMode: .momentary, labels: ["Back", "Forward"],
                target: self, action: #selector(navClicked))
            g.label = "Back/Forward"
            tips(g, ["Go/Back", "Go/Forward"])
            return g
        case ID.view:
            let g = NSToolbarItemGroup(
                itemIdentifier: id,
                images: [image("square.grid.2x2"), image("list.bullet")],
                selectionMode: .selectOne, labels: ["Grid", "List"],
                target: self, action: #selector(viewClicked))
            g.selectedIndex = model.viewMode.rawValue
            g.label = "View"
            tips(g, ["View/as Grid", "View/as List"])
            viewGroup = g
            return g
        case ID.kind:
            let g = NSToolbarItemGroup(
                itemIdentifier: id, titles: ["All", "Images", "Videos"],
                selectionMode: .selectOne, labels: ["All", "Images", "Videos"],
                target: self, action: #selector(kindClicked))
            g.selectedIndex = model.kind.rawValue
            g.label = "Kind"
            tips(g, ["View/All Files", "View/Images", "View/Videos"])
            kindGroup = g
            return g
        case ID.sort:
            // The View menu's Sort by items: nil-targeted, so they reach
            // sortBy: and show the current sort's checkmark. Picking the
            // current sort again flips its direction.
            let item = NSMenuToolbarItem(itemIdentifier: id)
            item.image = image("arrow.up.arrow.down")
            item.label = "Sort"
            item.toolTip = "Sort by"
            item.menu = NSMenu()
            // A pull-down hides its first item (it stands for the button).
            item.menu.addItem(withTitle: "", action: nil, keyEquivalent: "")
            for spec in AppDelegate.menuTable
            where spec.action == #selector(sortBy(_:)) {
                let row = item.menu.addItem(
                    withTitle: spec.title, action: spec.action,
                    keyEquivalent: "")
                row.tag = spec.tag
                row.identifier = .init(Command.menu(spec).id)
            }
            track { [weak item] in Shortcuts.shared.apply(to: item?.menu) }
            return item
        case ID.jobs:
            let item = NSToolbarItem(itemIdentifier: id)
            item.view = NSHostingView(rootView: JobsHUD()
                .frame(width: 220, height: 28))
            item.label = "Progress"
            track { [weak item] in
                item?.isHidden = Jobs.shared.running.isEmpty
            }
            return item
        case ID.share:
            let item = NSSharingServicePickerToolbarItem(itemIdentifier: id)
            item.delegate = self
            item.label = "Share"
            return item
        case ID.search:
            let item = NSSearchToolbarItem(itemIdentifier: id)
            item.searchField.delegate = self
            track { [weak item] in
                item?.searchField.placeholderString =
                    Shortcuts.shared.tip("Filter", "Edit/Find")
            }
            // Opening a folder or Clear Filter empties the field too.
            track { [weak self, weak item] in
                guard let text = self?.model.filterText,
                      let field = item?.searchField,
                      field.stringValue != text else { return }
                field.stringValue = text
            }
            search = item
            return item
        case ID.sidebar, ID.preview:
            // Not .toggleSidebar and .toggleInspector: AppKit resets the
            // tooltip of any button with those actions as a panel toggles.
            let left = id == ID.sidebar
            let item = NSToolbarItem(itemIdentifier: id)
            item.image = image(left ? "sidebar.leading" : "sidebar.trailing")
            item.isBordered = true
            item.label = left ? "Sidebar" : "Preview"
            item.target = self
            item.action = #selector(panelClicked)
            track { [weak item] in
                guard let item else { return }
                item.toolTip = Shortcuts.shared.tip(
                    "Show/Hide " + item.label, "View/Show " + item.label)
            }
            return item
        default:
            return nil
        }
    }

    /// Tooltips naming each button's shortcut, kept current as it is
    /// rebound in Settings.
    private func tips(_ g: NSToolbarItemGroup, _ ids: [String]) {
        track { [weak g] in
            for (item, id) in zip(g?.subitems ?? [], ids) {
                item.toolTip = Shortcuts.shared.tip(item.label, id)
            }
        }
    }

    @objc private func navClicked(_ g: NSToolbarItemGroup) {
        g.selectedIndex == 0 ? model.goBack() : model.goForward()
    }

    @objc private func panelClicked(_ item: NSToolbarItem) {
        let split = contentViewController as? NSSplitViewController
        item.itemIdentifier == ID.sidebar ? split?.toggleSidebar(item)
            : split?.toggleInspector(item)
    }

    @objc private func viewClicked(_ g: NSToolbarItemGroup) {
        model.viewMode = BrowserModel.ViewMode(rawValue: g.selectedIndex)
            ?? .grid
    }

    @objc private func kindClicked(_ g: NSToolbarItemGroup) {
        model.kind = BrowserModel.Kind(rawValue: g.selectedIndex) ?? .all
    }

    func items(for item: NSSharingServicePickerToolbarItem) -> [Any] {
        model.selectedEntries.map(\.item.url)
    }
}
