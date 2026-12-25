import AppKit
import AVKit
import Quartz
import SwiftUI

/// Hosts the grid or list plus the status bar. Every file command lives
/// here and is enabled only while the grid/list itself is first
/// responder, so text fields (rename, search) always win.
final class ContentController: NSViewController, NSMenuItemValidation {
    let model: BrowserModel
    private(set) lazy var grid = GridController(content: self)
    private(set) lazy var list = ListController(content: self)
    private let container = NSView()
    private let status = NSTextField(labelWithString: "")
    private let slider = NSSlider(value: 200, minValue: 80, maxValue: 600,
                                  target: nil, action: nil)
    private lazy var message: NSView = {
        let v = EmptyMessage(rootView: EmptyFolderView(model: model))
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()
    private var pendingRename: URL?
    private var freeSpace = ""

    var browser: BrowserView { model.viewMode == .grid ? grid : list }

    init(model: BrowserModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow,
                                                       for: .horizontal)
        slider.controlSize = .small
        slider.target = self
        slider.action = #selector(sliderMoved)
        slider.widthAnchor.constraint(equalToConstant: 120).isActive = true
        let bar = NSStackView(views: [status, slider])
        bar.edgeInsets = NSEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)
        let stack = NSStackView(views: [container, bar])
        stack.orientation = .vertical
        stack.spacing = 0
        container.setContentHuggingPriority(.defaultLow, for: .vertical)
        view = stack
        view.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        track({ [weak self] in
            _ = self?.model.viewMode
            _ = self?.model.home
        }, then: { [weak self] in self?.showBrowser() })
        track({ [weak self] in _ = self?.model.version },
              then: { [weak self] in self?.entriesChanged() })
        track { [weak self] in self?.updateStatus() }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        focusBrowser()
    }

    private func showBrowser() {
        let b = browser
        container.subviews.forEach { $0.removeFromSuperview() }
        if model.home {
            let page = NSHostingView(rootView: HomeView())
            page.frame = container.bounds
            page.autoresizingMask = [.width, .height]
            container.addSubview(page)
            // File commands need the grid or list as first responder.
            view.window?.makeFirstResponder(nil)
            return
        }
        b.scrollView.frame = container.bounds
        b.scrollView.autoresizingMask = [.width, .height]
        container.addSubview(b.scrollView)
        container.addSubview(message)
        NSLayoutConstraint.activate([
            message.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            message.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            message.widthAnchor.constraint(
                lessThanOrEqualTo: container.widthAnchor, constant: -40),
        ])
        b.reload()
        view.window?.makeFirstResponder(b.focusView)
    }

    private func entriesChanged() {
        browser.reload()
        if let p = pendingRename, model.selectedEntries.first?.id == p {
            pendingRename = nil
            browser.beginRename()
        }
        let url = model.folder
        let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        freeSpace = v?.volumeAvailableCapacity.map {
            ByteCountFormatter.string(fromByteCount: Int64($0),
                                      countStyle: .file) + " available"
        } ?? ""
        updateStatus()
    }

    private func updateStatus() {
        slider.doubleValue = model.tileSize
        slider.isHidden = model.viewMode != .grid || model.home
        if model.home {
            status.stringValue = ""
            return
        }
        if let error = model.error {
            status.stringValue = error
            return
        }
        let n = model.entries.count
        let all = model.total
        var text = (n == all ? "" : "\(n) of ") + "\(all) item"
            + (all == 1 ? "" : "s")
        let sel = model.selectedEntries
        if !sel.isEmpty {
            let bytes = sel.reduce(0) { $0 + $1.size }
            text += ", \(sel.count) selected ("
                + ByteCountFormatter.string(fromByteCount: bytes,
                                            countStyle: .file) + ")"
        }
        if !freeSpace.isEmpty { text += " — " + freeSpace }
        status.stringValue = text
    }

    @objc private func sliderMoved() { model.tileSize = slider.doubleValue }

    func focusBrowser() { view.window?.makeFirstResponder(browser.focusView) }

    func selectionChanged(_ indexes: IndexSet) {
        model.selection = indexes
        if QLPreviewPanel.sharedPreviewPanelExists(),
           QLPreviewPanel.shared().currentController as AnyObject === self
        {
            QLPreviewPanel.shared().reloadData()
        }
    }

    // MARK: Keys (unmodified keys only reach here from the grid/list)

    func handleKey(_ e: NSEvent) -> Bool {
        switch Shortcuts.shared.gridKey(for: e) {
        case .quickLook: togglePreviewPanel(nil); return true
        case .rename: renameSelection(nil); return true
        case let key?:
            guard let video = videoTarget else { return false }
            return VideoKeys.handle(key, model: model, video: video)
        case nil: return menuKey(e)
        }
    }

    /// Runs the enabled menu command bound to a key without ⌘ or ⌃
    /// (Quick Move 1–9 by default): AppKit only matches menu key
    /// equivalents that carry one, and the grid swallows the rest.
    private func menuKey(_ e: NSEvent) -> Bool {
        guard let s = Shortcut(event: e),
              s.flags.isDisjoint(with: [.command, .control]),
              let menu = NSApp.mainMenu else { return false }
        func find(_ m: NSMenu) -> (NSMenu, Int)? {
            m.update()
            for (i, item) in m.items.enumerated() {
                if let sub = item.submenu, let hit = find(sub) { return hit }
                if item.isEnabled, !item.keyEquivalent.isEmpty,
                   Shortcut(key: item.keyEquivalent,
                            mods: item.keyEquivalentModifierMask) == s
                { return (m, i) }
            }
            return nil
        }
        guard let (m, i) = find(menu) else { return false }
        m.performActionForItem(at: i)
        return true
    }

    private var videoTarget: Entry? {
        let sel = model.selectedEntries
        return sel.count == 1 && sel[0].item.isVideo ? sel[0] : nil
    }

    // MARK: Validation

    private var urls: [URL] { model.selectedEntries.flatMap(\.urls) }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let slot = Places.shared.slot(item.tag)
        if item.action == #selector(quickMove(_:))
            || item.action == #selector(quickCopy(_:))
        {
            let verb = item.action == #selector(quickMove(_:)) ? "Move" : "Copy"
            item.title = "\(verb) to " + (slot?.lastPathComponent
                ?? "Quick Move \(item.tag)")
        }
        guard view.window?.firstResponder === browser.focusView else {
            return false
        }
        let sel = model.selectedEntries
        switch item.action {
        case #selector(newFolder(_:)), #selector(addToSidebar(_:)),
             #selector(addToQuickMove(_:)), #selector(openInTerminal(_:)):
            return true
        case #selector(paste(_:)):
            return Clip.hasFiles() || Clip.hasImage()
        case #selector(pasteMove(_:)):
            return Clip.hasFiles()
        case #selector(quickMove(_:)), #selector(quickCopy(_:)):
            return slot != nil && !sel.isEmpty
        case #selector(renameSelection(_:)):
            return sel.count == 1
        case #selector(showPackageContents(_:)):
            return sel.count == 1 && sel[0].item.isPackage
        case #selector(convertImage(_:)):
            let type = Convert.formats[item.tag].type
            return sel.contains { Convert.can($0.item, to: type) }
        case #selector(addWatermark(_:)):
            return sel.contains { $0.item.isImage }
        case #selector(stripMetadata(_:)):
            return sel.contains { Strip.can($0.item) }
        default:
            return !sel.isEmpty
        }
    }

    // MARK: Open

    /// Opens files; the first folder opens here, or in a new tab when
    /// `newTab` (⌘-double-click).
    func open(_ entries: [Entry], newTab: Bool = false) {
        for e in entries {
            if e.item.isFolder {
                if newTab, let c = view.window?.windowController
                    as? BrowserWindowController
                {
                    c.openTab(e.item.url)
                } else {
                    model.go(to: e.item.url)
                }
                return
            }
            NSWorkspace.shared.open(e.item.url)
        }
    }

    @objc func openSelection(_ sender: Any?) { open(model.selectedEntries) }

    @objc func openWith(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? URL else { return }
        NSWorkspace.shared.open(model.selectedEntries.map(\.item.url),
                                withApplicationAt: app,
                                configuration: NSWorkspace.OpenConfiguration())
    }

    @objc func openInEditor(_ sender: Any?) {
        let sel = model.selectedEntries.filter { !$0.item.isFolder }
        let videos = sel.filter { $0.item.isVideo }.map(\.item.url)
        let images = sel.filter { !$0.item.isVideo }.map(\.item.url)
        for (key, files) in [("videoEditor", videos), ("imageEditor", images)]
            where !files.isEmpty
        {
            guard let path = UserDefaults.standard.string(forKey: key),
                  !path.isEmpty else {
                NSApp.sendAction(#selector(AppDelegate.showSettings(_:)),
                                 to: nil, from: nil)
                return
            }
            NSWorkspace.shared.open(
                files, withApplicationAt: URL(fileURLWithPath: path),
                configuration: NSWorkspace.OpenConfiguration())
        }
    }

    @objc func openInTerminal(_ sender: Any?) {
        Terminal.open(Terminal.folders(for: model.selectedEntries.map(\.item),
                                       in: model.folder))
    }

    @objc func revealInFinder(_ sender: Any?) {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    @objc func showPackageContents(_ sender: Any?) {
        if let e = model.selectedEntries.first { model.go(to: e.item.url) }
    }

    // MARK: File operations

    @objc func newFolder(_ sender: Any?) {
        do {
            let url = try FileOps.newFolder(in: model.folder)
            Undo.record([.created(url)], name: "New Folder")
            pendingRename = url
            model.reload(select: [url])
        } catch { presentError(error) }
    }

    @objc func renameSelection(_ sender: Any?) { browser.beginRename() }

    /// Renames an entry; a set's members all take the new base name.
    func rename(_ id: URL, to newName: String) {
        guard let e = model.entries.first(where: { $0.id == id }),
              !newName.isEmpty, newName != e.item.name,
              !newName.contains("/") else { return }
        let dir = id.deletingLastPathComponent()
        let base = (newName as NSString).deletingPathExtension
        let names = e.members.count == 1 ? [newName] : e.members.map {
            $0.url.pathExtension.isEmpty ? base
                : base + "." + $0.url.pathExtension
        }
        var changes: [Change] = []
        do {
            for (m, name) in zip(e.members, names) {
                changes.append(try FileOps.move(
                    m.url, to: dir.appendingPathComponent(name)))
            }
        } catch {
            _ = try? FileOps.revert(changes)
            presentError(error)
            return
        }
        Undo.record(changes, name: "Rename")
        model.reload(select: changes.compactMap(\.location))
    }

    @objc func duplicate(_ sender: Any?) {
        let groups = model.selectedEntries.map(\.urls)
        let dir = model.folder
        Task { await Transfer.run(groups, to: dir, move: false) }
    }

    @objc func moveToTrash(_ sender: Any?) {
        let first = model.selection.first ?? 0
        var changes: [Change] = []
        for url in urls {
            do { changes.append(try FileOps.trash(url)) }
            catch { presentError(error); break }
        }
        Undo.record(changes, name: "Move to Trash")
        model.reload(index: first)
    }

    @objc func deleteImmediately(_ sender: Any?) {
        let targets = urls
        let alert = NSAlert()
        alert.messageText = "Delete \(targets.count) item"
            + (targets.count == 1 ? "" : "s") + " immediately?"
        alert.informativeText = "This can’t be undone."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.buttons[0].hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let first = model.selection.first ?? 0
        for url in targets {
            do { try FileManager.default.removeItem(at: url) }
            catch { presentError(error); break }
        }
        model.reload(index: first)
    }

    /// Converts each selected image (a set's shown file) to the item's
    /// format, as copies beside the originals; ⌘Z trashes the copies.
    @objc func convertImage(_ sender: NSMenuItem) {
        let (type, ext) = Convert.formats[sender.tag]
        let files = model.selectedEntries.map(\.item)
            .filter { Convert.can($0, to: type) }
        runImageJob(files, verb: "Converting", name: sender.title) {
            try await Convert.image($0.url, to: type, ext: ext)
        }
    }

    /// Asks for a mark, then writes a watermarked copy of each selected
    /// image (a set's shown file) beside it; ⌘Z trashes the copies.
    @objc func addWatermark(_ sender: Any?) {
        let files = model.selectedEntries.map(\.item).filter(\.isImage)
        let sheet = NSHostingController(rootView: WatermarkSheet { _ in })
        sheet.rootView = WatermarkSheet { [weak self, weak sheet] mark in
            if let sheet { self?.dismiss(sheet) }
            guard let mark else { return }
            self?.runImageJob(files, verb: "Watermarking",
                              name: "Add Watermark")
            { item in
                let (type, ext) = Watermark.format(for: item)
                return try await Convert.image(item.url, to: type, ext: ext,
                                               mark: mark)
            }
        }
        presentAsSheet(sheet)
    }

    /// Writes a metadata-free copy of each selected photo (a set's shown
    /// file) beside it; ⌘Z trashes the copies.
    @objc func stripMetadata(_ sender: Any?) {
        runImageJob(model.selectedEntries.map(\.item).filter(Strip.can),
                    verb: "Stripping", name: "Strip All Metadata") {
            try await Strip.beside($0.url)
        }
    }

    /// Saves the last frame of each selected video as a PNG beside it.
    func saveLastFrames() {
        runImageJob(model.selectedEntries.map(\.item).filter(\.isVideo),
                    verb: "Saving", name: "Save Last Frame") {
            try await LastFrame.save($0.url)
        }
    }

    /// Saves the frame the side player is showing.
    func saveCurrentFrame() {
        guard let (item, time) = shownFrame else { return }
        runImageJob([item], verb: "Saving", name: "Save Current Frame") {
            try await LastFrame.save($0.url, at: time)
        }
    }

    /// The selected video and where the side player is in it.
    var shownFrame: (FileItem, CMTime)? {
        guard let item = videoTarget?.item,
              let player = model.playerView?.player,
              (player.currentItem?.asset as? AVURLAsset)?.url == item.url
        else { return nil }
        return (item, player.currentTime())
    }

    /// Runs `work` on each file as one job in the HUD; each returns the
    /// file it made, and ⌘Z trashes them all.
    private func runImageJob(
        _ files: [FileItem], verb: String, name: String,
        work: @escaping @Sendable (FileItem) async throws -> URL)
    {
        Task {
            let job = Job(title: "\(verb) \(files.count) image"
                + (files.count == 1 ? "" : "s"), total: Int64(files.count))
            Jobs.shared.running.append(job)
            defer { Jobs.shared.running.removeAll { $0 === job } }
            var changes: [Change] = []
            var failed: (any Error)?
            for (i, item) in files.enumerated()
                where !job.progress.isCancelled
            {
                do {
                    changes.append(.created(try await work(item)))
                } catch {
                    failed = failed ?? error
                }
                job.progress.setCurrent(Int64(i + 1))
            }
            Undo.record(changes, name: name)
            Undo.changed(changes.compactMap(\.location))
            if let failed { presentError(failed) }
        }
    }

    // MARK: Cut / copy / paste

    @objc func copy(_ sender: Any?) {
        Clip.write(urls)
        Clip.cut = nil
        browser.refreshCut()
    }

    @objc func cut(_ sender: Any?) {
        let u = urls
        Clip.cut = (Clip.write(u), u)
        browser.refreshCut()
    }

    @objc func paste(_ sender: Any?) { paste(forceMove: false) }
    @objc func pasteMove(_ sender: Any?) { paste(forceMove: true) }

    private func paste(forceMove: Bool) {
        let pb = NSPasteboard.general
        let files = Clip.fileURLs(pb)
        let dir = model.folder
        if files.isEmpty {
            do {
                if let saved = try Clip.saveImage(from: pb, into: dir) {
                    Undo.record([.created(saved)], name: "Paste")
                    model.reload(select: [saved])
                }
            } catch { presentError(error) }
            return
        }
        let move = Clip.shouldMove(changeCount: pb.changeCount,
                                   cutCount: Clip.cut?.count,
                                   forceMove: forceMove)
        Task {
            await Transfer.run(FileSets.groupURLs(files), to: dir, move: move)
            if move { Clip.cut = nil }
        }
    }

    @objc func copyPath(_ sender: Any?) { Clip.copyPaths(urls) }

    // MARK: Quick Move & sidebar

    @objc func quickMove(_ sender: NSMenuItem) { quick(sender.tag, true) }
    @objc func quickCopy(_ sender: NSMenuItem) { quick(sender.tag, false) }

    /// Moves (or copies) the selection to a slot and selects the next item.
    private func quick(_ slot: Int, _ move: Bool) {
        guard let dest = Places.shared.slot(slot) else { return }
        let groups = model.selectedEntries.map(\.urls)
        let first = model.selection.first ?? 0
        Task {
            await Transfer.run(groups, to: dest, move: move)
            if move { model.reload(index: first) }
        }
    }

    private var targetFolders: [URL] {
        let folders = model.selectedEntries.filter(\.item.isFolder)
            .map(\.item.url)
        return folders.isEmpty ? [model.folder] : folders
    }

    @objc func addToSidebar(_ sender: Any?) {
        targetFolders.forEach(Places.shared.addFavorite)
    }

    @objc func addToQuickMove(_ sender: Any?) {
        targetFolders.forEach(Places.shared.addQuickMove)
    }

    // MARK: Context menu

    func contextMenu() -> NSMenu {
        let menu = NSMenu()
        let items: [(String, Selector?)] = [
            ("Open", #selector(openSelection)), ("Open With", nil),
            ("Open in Editor", #selector(openInEditor)),
            ("Open in Terminal", #selector(openInTerminal)),
            ("Quick Look", #selector(togglePreviewPanel)), ("-", nil),
            ("Rename", #selector(renameSelection)),
            ("Duplicate", #selector(duplicate)),
            ("Strip All Metadata", #selector(stripMetadata)),
            ("Move to Trash", #selector(moveToTrash)), ("-", nil),
            ("Cut", #selector(cut)), ("Copy", #selector(copy(_:))),
            ("Paste", #selector(paste(_:))),
            ("Copy Path", #selector(copyPath)), ("-", nil),
            ("Reveal in Finder", #selector(revealInFinder)),
            ("Add to Quick Move", #selector(addToQuickMove)),
            ("New Folder", #selector(newFolder)),
        ]
        for (title, action) in items {
            if title == "-" { menu.addItem(.separator()); continue }
            let item = menu.addItem(withTitle: title, action: action,
                                    keyEquivalent: "")
            item.identifier = Command.id(action).map { .init($0) }
            if action == nil { item.submenu = AppDelegate.openWithMenu() }
        }
        Shortcuts.shared.apply(to: menu)
        return menu
    }

    // MARK: Quick Look (Space / ⌘Y)

    @objc func togglePreviewPanel(_ sender: Any?) {
        let panel = QLPreviewPanel.shared()!
        if QLPreviewPanel.sharedPreviewPanelExists(), panel.isVisible {
            panel.orderOut(nil)
        } else {
            focusBrowser()
            panel.makeKeyAndOrderFront(nil)
        }
    }

    nonisolated override func acceptsPreviewPanelControl(
        _ panel: QLPreviewPanel!) -> Bool
    {
        true
    }

    nonisolated override func beginPreviewPanelControl(
        _ panel: QLPreviewPanel!)
    {
        MainActor.assumeIsolated {
            panel.dataSource = self
            panel.delegate = self
        }
    }

    nonisolated override func endPreviewPanelControl(_ panel: QLPreviewPanel!)
    {
        MainActor.assumeIsolated {
            panel.dataSource = nil
            panel.delegate = nil
        }
    }
}

extension ContentController: QLPreviewPanelDataSource, QLPreviewPanelDelegate
{
    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { model.selectedEntries.count }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!,
                                  previewItemAt index: Int) -> QLPreviewItem!
    {
        let url: NSURL? = MainActor.assumeIsolated {
            let sel = model.selectedEntries
            return index < sel.count ? sel[index].item.url as NSURL : nil
        }
        return url
    }

    /// Arrow keys in the panel move the grid selection.
    nonisolated func previewPanel(_ panel: QLPreviewPanel!,
                                  handle event: NSEvent!) -> Bool
    {
        nonisolated(unsafe) let event = event
        return MainActor.assumeIsolated {
            guard let event, event.type == .keyDown else { return false }
            browser.focusView.keyDown(with: event)
            return true
        }
    }
}

/// The Home Page (Go › Home Page, and new windows when Settings says
/// so): the app icon embossed on plain gray.
struct HomeView: View {
    static let key = "homePage"

    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .scaledToFit()
            .frame(width: 280, height: 280)
            .grayscale(1)
            .contrast(0.6)
            .opacity(0.45)
            // Lit from the top left: a highlight above, a shade below.
            .shadow(color: .white.opacity(0.5), radius: 0.5, x: -1.5, y: -1.5)
            .shadow(color: .black.opacity(0.35), radius: 1, x: 1.5, y: 1.5)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(white: 0.55))
            .accessibilityLabel("Filer Home Page")
    }
}

/// The terminal app from Settings (Terminal by default), opened at
/// folders.
enum Terminal {
    static let key = "terminalApp"
    static let fallback = "/System/Applications/Utilities/Terminal.app"

    /// Each selected folder, or the folder holding each selected file;
    /// the current folder when nothing is selected.
    nonisolated static func folders(for items: [FileItem], in folder: URL)
        -> [URL]
    {
        guard !items.isEmpty else { return [folder] }
        var seen = Set<URL>()
        return items.map {
            $0.isFolder ? $0.url : $0.url.deletingLastPathComponent()
        }.filter { seen.insert($0).inserted }
    }

    // ponytail: hands the folders over like `open -a`, which Terminal,
    // iTerm2, Ghostty and Warp answer with a shell there; terminals that
    // ignore folders (Alacritty, WezTerm) would need their own arguments.
    static func open(_ folders: [URL]) {
        let path = UserDefaults.standard.string(forKey: key) ?? ""
        let app = URL(fileURLWithPath: path.isEmpty ? fallback : path)
        Task {
            do {
                try await NSWorkspace.shared.open(
                    folders, withApplicationAt: app,
                    configuration: NSWorkspace.OpenConfiguration())
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }
}

/// Why the grid or list is empty, with a way out.
struct EmptyFolderView: View {
    let model: BrowserModel

    var body: some View {
        if model.loaded, model.entries.isEmpty {
            VStack(spacing: 8) {
                if let error = model.error {
                    Text("Can't open this folder").font(.title3)
                    Text(error).foregroundStyle(.secondary)
                } else if model.total == 0 {
                    Text("This folder is empty").font(.title3)
                } else if !model.filterText.isEmpty {
                    Text("No files match “\(model.filterText)”")
                        .font(.title3)
                    Button("Clear Filter") { model.filterText = "" }
                } else {
                    Text(model.kind == .videos ? "No videos here"
                         : "No images here").font(.title3)
                    Button("Show All Files") { model.kind = .all }
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Clicks and drops go through to the grid unless there is a button.
private final class EmptyMessage: NSHostingView<EmptyFolderView> {
    override func hitTest(_ point: NSPoint) -> NSView? {
        rootView.model.total == 0 ? nil : super.hitTest(point)
    }
}
