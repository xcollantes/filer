#if DEBUG
import AppKit
import Quartz
import SwiftUI

/// Debug-only seam check: drives a real window with synthetic key and
/// mouse events (no Accessibility permission needed) and prints
/// PASS/FAIL lines. Run: FILER_SELFTEST=1 Filer.app/Contents/MacOS/Filer
enum SelfTest {
    private static var failures = 0
    private static var window: NSWindow!

    static func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        Task {
            do { try await steps() } catch { check(false, "threw \(error)") }
            print("SELFTEST DONE: \(failures) failure(s)")
            exit(failures == 0 ? 0 : 1)
        }
    }

    /// Prints what the front window shows (entries, visible tiles that
    /// have thumbnails, side preview state) without needing Screen
    /// Recording permission, then quits. Run: FILER_PROBE=1 …/Filer
    static func probe() {
        Task {
            try? await Task.sleep(for: .seconds(5))
            let w = NSApp.windows.first {
                $0.windowController is BrowserWindowController && $0.isVisible
            }
            if let c = w?.windowController as? BrowserWindowController {
                let g = c.content.grid.grid
                let tiles = g.visibleItems().compactMap { $0 as? TileItem }
                print("folder:", c.model.folder.path)
                print("entries:", c.model.entries.count, "visible tiles:",
                      tiles.count, "with thumbnails:",
                      tiles.filter { $0.thumb.layer?.contents != nil }.count)
                print("badges:", tiles.compactMap {
                    $0.badge.isHidden ? nil : $0.badge.stringValue })
                print("tile size:", c.content.grid.layout.itemSize,
                      "grid width:", g.frame.width)
                print("grid is first responder:", w?.firstResponder === g)
                print("window:", w?.frame ?? .zero, "title:", w?.title ?? "")
            }
            exit(0)
        }
    }

    private static func check(_ ok: Bool, _ what: String) {
        if !ok { failures += 1 }
        print(ok ? "PASS" : "FAIL", what)
    }

    private static func wait(_ s: Double = 0.4) async throws {
        try await Task.sleep(for: .seconds(s))
    }

    private static func key(_ code: UInt16, _ chars: String,
                            _ ignoring: String? = nil,
                            _ mods: NSEvent.ModifierFlags = [])
    {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let e = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: mods,
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil,
                characters: chars,
                charactersIgnoringModifiers: ignoring ?? chars,
                isARepeat: false, keyCode: code)!
            NSApp.postEvent(e, atStart: false)
        }
    }

    /// The first responder in the window's chain that handles `action`
    /// (what AppKit picks for a nil-targeted menu item).
    private static func chainTarget(_ action: Selector) -> AnyObject? {
        var r: NSResponder? = window.firstResponder
        while let x = r {
            if x.responds(to: action) { return x }
            r = x.nextResponder
        }
        let wc = window.windowController
        return wc?.responds(to: action) == true ? wc : nil
    }

    private static func retarget(_ menu: NSMenu) {
        for item in menu.items {
            if let action = item.action { item.target = chainTarget(action) }
            if let sub = item.submenu { retarget(sub) }
        }
    }

    private static let simMenu = AppDelegate.buildMenu()

    /// A shortcut. An inactive app (screen locked, run from a shell)
    /// skips menu key equivalents, so the event goes to a copy of the
    /// real menu targeted like AppKit would (first responder chain, then
    /// the window controller), and on to the first responder if no
    /// enabled item takes it.
    private static func shortcut(_ code: CGKeyCode, _ flags: CGEventFlags) {
        // Built from a CGEvent so characters come from the real layout.
        let cg = CGEvent(keyboardEventSource: nil, virtualKey: code,
                         keyDown: true)!
        cg.flags = flags
        let e = NSEvent(cgEvent: cg)!
        retarget(simMenu)
        simMenu.update()
        if !simMenu.performKeyEquivalent(with: e) {
            window.firstResponder?.keyDown(with: e)
        }
    }

    private static func select(_ c: BrowserWindowController, _ name: String) {
        guard let i = c.model.entries.firstIndex(where: {
            $0.item.name == name }) else { return }
        c.content.grid.grid.selectionIndexPaths = [IndexPath(item: i,
                                                              section: 0)]
        c.content.selectionChanged([i])
    }

    private static func listing(_ dir: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.path))
            ?? []).sorted()
    }

    private static func steps() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory
            .appendingPathComponent("filer-selftest-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        let slot = dir.appendingPathComponent("Keepers")
        try fm.createDirectory(at: slot, withIntermediateDirectories: true)
        for n in ["a.jpg", "b.jpg", "IMG_1.CR3", "IMG_1.JPG", "trash.jpg"] {
            try Data(n.utf8).write(to: dir.appendingPathComponent(n))
        }
        try photo(dir.appendingPathComponent("photo.jpg"))
        defer { try? fm.removeItem(at: dir) }
        let savedSlots = Places.shared.quickMove.filter {
            !$0.path.contains("filer-selftest-")
        }
        let savedTabs = UserDefaults.standard.object(forKey: "openTabs")
        // The checks expect the default view, and change it.
        let layout = [BrowserModel.viewKey, "NSWindow Frame FilerBrowser",
                      "NSSplitView Subview Frames FilerPanels"]
            .map { ($0, UserDefaults.standard.object(forKey: $0)) }
        layout.forEach { UserDefaults.standard.removeObject(forKey: $0.0) }
        defer {
            layout.forEach { UserDefaults.standard.set($0.1, forKey: $0.0) }
        }
        // The RAW+JPEG checks below need file sets, which start off.
        let savedGrouping = UserDefaults.standard.object(forKey: FileSets.key)
        UserDefaults.standard.set(true, forKey: FileSets.key)
        defer { UserDefaults.standard.set(savedGrouping, forKey: FileSets.key) }
        Places.shared.setQuickMove([slot])
        defer {
            Places.shared.setQuickMove(savedSlots)
            UserDefaults.standard.set(savedTabs, forKey: "openTabs")
        }

        let c = AppDelegate.shared.makeController(folder: dir)
        window = c.window
        c.showWindow(nil)
        NSApp.activate()
        try await wait(1)
        print("active:", NSApp.isActive, "key:", window.isKeyWindow,
              "window→next:", window.nextResponder as Any)
        let grid = c.content.grid.grid
        // Bare-key shortcuts (Quick Move 1–9) and the power menu go
        // through the real menu bar, validated against the key window,
        // which an inactive app lacks: target it like simMenu.
        retarget(NSApp.mainMenu!)
        check(window.firstResponder === grid, "grid is first responder")
        func stacks(_ v: NSView) -> [NSStackView] {
            ((v as? NSStackView).map { [$0] } ?? [])
                + v.subviews.flatMap(stacks)
        }
        let title = stacks(window.contentView!.superview!).first {
            $0.views.first is NSButton && $0.superview
                === window.contentView!.superview
        }
        check((title?.views.last as? NSTextField)?.stringValue == window.title
              && title.map { !$0.isHidden && $0.frame.minY
                  > window.contentLayoutRect.maxY - 60 } == true,
              "app icon and folder name sit in the title bar")
        (title?.views.first as? NSButton)?.performClick(nil)
        try await wait()
        let menu = NSApp.windows.first {
            $0.isVisible && $0.contentViewController
                is NSHostingController<PowerMenuView>
        }
        check(menu != nil, "clicking the title icon opens the power menu")
        menu?.cancelOperation(nil)
        try await wait()
        let names = c.model.entries.map(\.item.name)
        check(names.contains("IMG_1.JPG") && !names.contains("IMG_1.CR3"),
              "RAW+JPEG shown as one tile")

        select(c, "a.jpg")
        key(49, " ")
        try await wait(1.2)
        let panel = QLPreviewPanel.sharedPreviewPanelExists()
            ? QLPreviewPanel.shared() : nil
        check(panel?.isVisible == true, "Space opens Quick Look")
        if NSApp.isActive {
            check(panel?.currentController as AnyObject === c.content,
                  "Quick Look controlled by the content controller")
        } else {
            print("SKIP Quick Look controller (app inactive: screen locked?)")
        }
        panel?.orderOut(nil)
        window.makeKeyAndOrderFront(nil)
        try await wait()

        let before = listing(dir)
        key(36, "\r")
        try await wait()
        let editor = window.firstResponder as? NSTextView
        check(editor?.isFieldEditor == true, "Return starts inline rename")
        shortcut(0, .maskCommand)
        shortcut(8, .maskCommand)
        shortcut(9, .maskCommand)
        shortcut(7, .maskCommand)
        shortcut(51, .maskCommand)
        shortcut(18, [])
        shortcut(18, [.maskAlternate, .maskShift])
        try await wait(1)
        check(listing(dir) == before && listing(slot).isEmpty,
              "⌘A ⌘C ⌘V ⌘X ⌘⌫ 1 ⌥⇧1 in rename touch no files")
        check(window.firstResponder === editor, "rename field keeps focus")
        key(53, "\u{1B}")
        try await wait()
        check(window.firstResponder === grid, "Esc ends rename, grid focused")
        check(listing(dir) == before, "cancelled rename changes nothing")

        select(c, "a.jpg")
        key(18, "1")  // through NSApp.sendEvent, like a real key press
        try await wait(1)
        check(listing(slot) == ["a.jpg"],
              "1 moves to Quick Move 1 \(listing(slot))")
        check(c.model.selectedEntries.first?.item.name == "b.jpg",
              "next item selected after the move")
        shortcut(6, .maskCommand)
        try await wait(1)
        check(listing(dir) == before && listing(slot).isEmpty,
              "⌘Z puts it back")

        select(c, "IMG_1.JPG")
        shortcut(18, [.maskAlternate, .maskShift])
        try await wait(1)
        check(listing(slot) == ["IMG_1.CR3", "IMG_1.JPG"],
              "⌥⇧1 copies the whole RAW+JPEG set \(listing(slot))")
        listing(slot).forEach {
            try? fm.removeItem(at: slot.appendingPathComponent($0))
        }
        Undo.manager.removeAllActions()

        select(c, "trash.jpg")
        shortcut(51, .maskCommand)
        try await wait(0.8)
        check(!listing(dir).contains("trash.jpg"), "⌘⌫ moves to Trash")
        shortcut(6, .maskCommand)
        try await wait(0.8)
        check(listing(dir).contains("trash.jpg"), "⌘Z restores from Trash")

        let size = c.model.tileSize
        shortcut(24, .maskCommand)
        try await wait()
        check(c.model.tileSize > size, "⌘+ (⌘=) grows tiles")

        let tabs = window.tabbedWindows?.count ?? 1
        shortcut(17, .maskCommand)
        try await wait(0.8)
        check(window.tabbedWindows?.count == tabs + 1, "⌘T opens a tab")
        let plus = #selector(NSResponder.newWindowForTab(_:))
        NSApp.sendAction(plus, to: chainTarget(plus), from: nil)
        try await wait(0.8)
        check(window.tabbedWindows?.count == tabs + 2,
              "newWindowForTab: (tab bar +) opens a tab")
        shortcut(18, .maskCommand)
        try await wait()
        check(window.tabGroup?.selectedWindow === window.tabbedWindows?.first,
              "⌘1 shows the first tab")
        shortcut(25, .maskCommand)
        try await wait()
        check(window.tabGroup?.selectedWindow === window.tabbedWindows?.last,
              "⌘9 shows the last tab")
        for w in window.tabbedWindows ?? [] where w !== window { w.close() }
        window.makeKeyAndOrderFront(nil)
        try await wait()

        try await homePage(c, dir)
        try await settingsWindow()
        try await powerMenu(c)
        try await quickOpen(c)
        if let keepers = c.model.entries.first(where: {
            $0.item.name == "Keepers" })
        {
            let tabs = window.tabbedWindows?.count ?? 1
            c.content.open([keepers], newTab: true)
            try await wait(0.8)
            let tab = NSApp.windows.first { ($0.windowController
                as? BrowserWindowController)?.model.folder == keepers.item.url }
            check(window.tabbedWindows?.count == tabs + 1 && tab != nil
                  && c.model.folder != keepers.item.url,
                  "⌘-double-click opens the folder in a new tab")
            tab?.close()
            window.makeKeyAndOrderFront(nil)
            try await wait()
        }
        try await arrowsAfterOpen(c, dir)
        try await listKeys(c, slot: slot)
        try await metadataEdit(c, dir.appendingPathComponent("photo.jpg"))
        try await focusKeys(c, dir)
        try await sidebarDrop(c, dir.appendingPathComponent("photo.jpg"),
                              slot: slot)
        try await sidebarClick(c, slot: slot)
        try await emptyFolders(c, dir)
        try await layoutComesBack(c, dir)
        print("Window frame:", window.frame)
    }

    private static func all<T: NSView>(_ type: T.Type, in v: NSView) -> [T] {
        ((v as? T).map { [$0] } ?? []) + v.subviews.flatMap {
            all(type, in: $0)
        }
    }

    /// A filter with no match says so; opening a folder clears it, and an
    /// empty one still takes clicks where its message is.
    private static func emptyFolders(_ c: BrowserWindowController,
                                     _ dir: URL) async throws
    {
        let empty = dir.appendingPathComponent("Empty")
        try FileManager.default.createDirectory(
            at: empty, withIntermediateDirectories: false)
        c.navigate(dir)
        try await wait()
        func message() -> NSView? {
            all(NSHostingView<EmptyFolderView>.self, in: c.content.view).first
        }
        let quiet = message().map { $0.frame.height < 1 }
        c.model.filterText = "no such file"
        try await wait()
        let field = c.window?.toolbar?.items.lazy.compactMap {
            ($0 as? NSSearchToolbarItem)?.searchField }.first
        check(quiet == true && (message()?.frame.height ?? 0) > 30
              && field?.stringValue == "no such file",
              "a filter with no match shows a message")
        c.model.go(to: empty)
        try await wait()
        let v = message()
        let hit = v.flatMap { v in v.superview?.superview.flatMap {
            v.superview?.hitTest($0.convert(NSPoint(x: v.frame.midX,
                y: v.frame.midY), from: v.superview)) } }
        check((v?.frame.height ?? 0) > 10 && field?.stringValue == ""
              && hit === c.content.grid.grid,
              "an empty folder says so and still takes clicks and drops")
        c.navigate(dir)
        try await wait()
    }

    /// A new window opens with the last one's size, panels and view.
    private static func layoutComesBack(_ c: BrowserWindowController,
                                        _ dir: URL) async throws
    {
        guard let split = c.contentViewController as? NSSplitViewController
        else { return check(false, "window has a split view") }
        window.setFrame(NSRect(x: 60, y: 90, width: 1180, height: 690),
                        display: true)
        split.splitView.setPosition(240, ofDividerAt: 0)
        split.splitView.setPosition(1180 - 410, ofDividerAt: 1)
        c.model.tileSize = 260
        try await wait()
        let want = split.splitView.arrangedSubviews.map(\.frame.width)
        c.saveFrame()
        let d = AppDelegate.shared.makeController(folder: dir)
        d.restoreFrame()
        d.showWindow(nil)
        try await wait(0.8)
        let got = (d.contentViewController as? NSSplitViewController)?
            .splitView.arrangedSubviews.map(\.frame.width) ?? []
        check(d.window?.frame == window.frame && d.model.tileSize == 260,
              "a new window has the last one's frame and tile size "
              + "\(d.window?.frame ?? .zero) \(window.frame)")
        check(got.count == 3 && zip(got, want).allSatisfy {
            abs($0 - $1) < 2 }, "and its panel widths \(got) \(want)")
        d.close()
        window.makeKeyAndOrderFront(nil)
    }

    /// Go › Home Page shows the embossed logo and turns file commands
    /// off; opening a folder brings the files back.
    private static func homePage(_ c: BrowserWindowController, _ dir: URL)
        async throws
    {
        func shows(_ v: NSView) -> Bool {
            v is NSHostingView<HomeView> || v.subviews.contains(where: shows)
        }
        let home = #selector(BrowserWindowController.showHomePage(_:))
        NSApp.sendAction(home, to: chainTarget(home), from: nil)
        try await wait()
        let trash = NSMenuItem(
            title: "", action: #selector(ContentController.moveToTrash(_:)),
            keyEquivalent: "")
        check(shows(c.content.view) && window.title == "Filer"
              && !c.content.validateMenuItem(trash),
              "Go › Home Page shows the logo with file commands off")
        c.navigate(dir)
        try await wait()
        check(!shows(c.content.view)
              && window.firstResponder === c.content.browser.focusView,
              "opening a folder leaves the Home Page")
    }

    /// Settings opens on General with its rows showing.
    private static func settingsWindow() async throws {
        let saved = UserDefaults.standard.string(forKey: "settingsTab")
        defer { UserDefaults.standard.set(saved, forKey: "settingsTab") }
        for tab in ["General", "Shortcuts"] {
            UserDefaults.standard.set(tab, forKey: "settingsTab")
            AppDelegate.shared.showSettings(nil)
            try await wait(1)
            let w = NSApp.windows.first { $0.title == "Filer Settings" }
            check((w?.contentLayoutRect.height ?? 0) > 300,
                  "Settings opens on \(tab) at full height")
            w?.close()
            try await wait()
        }
    }

    /// ⌘K opens the power menu; typing finds a command with its
    /// shortcut, ↩ runs it in the browser window, Esc closes.
    private static func powerMenu(_ c: BrowserWindowController) async throws {
        func open() -> (NSWindow, PowerMenu)? {
            typealias Host = NSHostingController<PowerMenuView>
            let w = NSApp.windows.first {
                $0.isVisible && $0.contentViewController is Host
            }
            let host = w?.contentViewController as? Host
            return host.map { (w!, $0.rootView.menu) }
        }
        shortcut(40, .maskCommand)
        try await wait()
        guard let (panel, menu) = open() else {
            return check(false, "⌘K opens the power menu")
        }
        check(true, "⌘K opens the power menu")
        check(abs(panel.frame.midX - window.frame.midX) < 2
              && abs(panel.frame.midY - window.frame.midY) < 2,
              "power menu opens centred on the window")
        menu.text = "as list"
        let hit = menu.results.first
        check(hit?.title == "as List" && hit?.shortcut.isEmpty == false,
              "power menu finds as List with its shortcut "
                + (hit?.shortcut ?? ""))
        menu.run()
        try await wait()
        check(!panel.isVisible && c.model.viewMode == .list,
              "↩ runs the command and closes the menu")
        c.model.viewMode = .grid
        // A settings row flips the setting itself; Settings stays shut.
        let strip = DragOut.isOn
        shortcut(40, .maskCommand)
        try await wait()
        if let (_, menu) = open() {
            menu.text = "strip metadata"
            let i = menu.results.firstIndex { $0.id.hasPrefix("settings/") }
            check(i.map { menu.results[$0].checked == strip } == true,
                  "power menu shows a setting's state")
            menu.run(i)
            try await wait()
        }
        check(DragOut.isOn != strip && !NSApp.windows.contains {
            $0.isVisible && $0.title == "Filer Settings" },
              "power menu flips a setting in place")
        UserDefaults.standard.set(strip, forKey: DragOut.key)
        window.makeKeyAndOrderFront(nil)
        try await wait()
        shortcut(40, .maskCommand)
        try await wait()
        open()?.0.cancelOperation(nil)
        try await wait()
        check(open() == nil, "Esc closes the power menu")
        window.makeKeyAndOrderFront(nil)
        try await wait()
    }

    /// ⌘P fuzzy-finds a file under the folder; ↩ selects it.
    private static func quickOpen(_ c: BrowserWindowController) async throws
    {
        typealias Host = NSHostingController<PowerMenuView>
        shortcut(35, .maskCommand)
        try await wait(1)
        let w = NSApp.windows.first {
            $0.isVisible && $0.contentViewController is Host
        }
        guard let menu = (w?.contentViewController as? Host)?.rootView.menu
        else { return check(false, "⌘P opens Quick Open") }
        menu.text = "phto"
        try await wait(1)
        check(menu.results.first?.title == "photo.jpg",
              "⌘P finds photo.jpg from \"phto\"")
        menu.run()
        try await wait(1)
        check(w?.isVisible == false
              && c.model.selectedEntries.first?.item.name == "photo.jpg",
              "↩ in Quick Open selects the file")
        window.makeKeyAndOrderFront(nil)
        try await wait()
    }

    private static func photo(_ url: URL) throws {
        let ctx = CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let dst = CGImageDestinationCreateWithURL(
            url as CFURL, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(dst, ctx.makeImage()!, nil)
        CGImageDestinationFinalize(dst)
    }

    /// Types keywords into the side panel: Esc reverts and focuses the
    /// grid, ⌘↩ saves into the file, ⌘Z restores it.
    private static func metadataEdit(_ c: BrowserWindowController,
                                     _ url: URL) async throws
    {
        func field(_ v: NSView) -> NSTextField? {
            if let f = v as? NSTextField,
               f.placeholderString == "comma separated" { return f }
            return v.subviews.lazy.compactMap(field).first
        }
        func type(_ text: String) async throws -> NSTextView? {
            guard let f = field(window.contentView!) else { return nil }
            window.makeFirstResponder(f)
            let editor = window.firstResponder as? NSTextView
            editor?.insertText(text, replacementRange: NSRange(
                location: 0, length: 0))
            try await wait(1)
            return editor
        }
        let grid = c.content.grid.grid
        select(c, "photo.jpg")
        try await wait(1)
        check(field(window.contentView!) != nil, "metadata field found")
        _ = try await type("selftest")
        try await wait(1)
        check(MediaFields.readImage(url).keywords == "selftest",
              "typing autosaves keywords into the file")
        // SwiftUI only sees Esc in the key window.
        if NSApp.isActive, window.isKeyWindow {
            key(53, "\u{1B}")
            try await wait()
            check(window.firstResponder === grid,
                  "Esc in a metadata field focuses the grid")
        }
        window.makeFirstResponder(grid)
        shortcut(6, .maskCommand)
        try await wait(1)
        check(MediaFields.readImage(url).keywords == "",
              "⌘Z restores the original file")
    }

    /// ⌥⌘1/2/3 move the keyboard between the panes and ⌥⌘E into the
    /// description, even with the panel closed; arrows in the sidebar
    /// navigate and keep the keyboard there.
    private static func focusKeys(_ c: BrowserWindowController,
                                  _ dir: URL) async throws
    {
        func field() -> NSTextField? {
            (window.firstResponder as? NSTextView)?.delegate as? NSTextField
        }
        let grid = c.content.grid.grid
        let split = window.contentViewController as? NSSplitViewController
        select(c, "photo.jpg")
        try await wait(1)
        shortcut(20, [.maskCommand, .maskAlternate])
        try await wait()
        check(field() != nil, "⌥⌘3 focuses the side panel: "
              + "\(field()?.placeholderString ?? "\(window.firstResponder!)")")
        shortcut(19, [.maskCommand, .maskAlternate])
        try await wait()
        check(window.firstResponder === grid, "⌥⌘2 focuses the grid")
        split?.splitViewItems.last?.isCollapsed = true
        try await wait()
        shortcut(14, [.maskCommand, .maskAlternate])
        try await wait(1)
        check(split?.splitViewItems.last?.isCollapsed == false
              && field()?.placeholderString == Shortcuts.shared.tip(
                  "Description", "View/Edit Description"),
              "⌥⌘E opens the panel and focuses the description")
        shortcut(18, [.maskCommand, .maskAlternate])
        try await wait()
        let list = window.firstResponder as? NSTableView
        check(list != nil, "⌥⌘1 focuses the sidebar")
        key(125, String(UnicodeScalar(NSDownArrowFunctionKey)!))
        try await wait(1)
        check(c.model.folder != dir && window.firstResponder === list,
              "↓ in the sidebar navigates and keeps the keyboard there")
        c.navigate(dir)
        try await wait(1)
        select(c, "photo.jpg")
    }

    /// Opening a folder from the grid, then arrow keys move the
    /// selection in the grid and in the list.
    private static func arrowsAfterOpen(_ c: BrowserWindowController,
                                        _ dir: URL) async throws
    {
        let sub = dir.appendingPathComponent("Sub")
        try FileManager.default.createDirectory(
            at: sub.appendingPathComponent("Inner"),
            withIntermediateDirectories: true)
        for n in ["x.jpg", "y.jpg", "z.txt"] {
            try Data(n.utf8).write(to: sub.appendingPathComponent(n))
        }
        defer {
            try? FileManager.default.removeItem(at: sub)
            c.navigate(dir)
        }
        try await wait(1)
        for mode in ["grid", "list"] {
            if mode == "list" { c.showList(nil) } else { c.showGrid(nil) }
            c.navigate(dir)
            try await wait(1)
            guard let e = c.model.entries.first(where: {
                $0.item.name == "Sub" }) else {
                check(false, "\(mode): Sub listed")
                continue
            }
            c.content.open([e])
            try await wait(1)
            let start = c.model.selection
            key(124, String(UnicodeScalar(NSRightArrowFunctionKey)!))
            key(125, String(UnicodeScalar(NSDownArrowFunctionKey)!))
            try await wait()
            check(!start.isEmpty && c.model.selection != start,
                  "\(mode): arrows move the selection after opening a "
                  + "folder \(start.map { $0 }) → "
                  + "\(c.model.selection.map { $0 }) responder "
                  + "\(type(of: window.firstResponder!))")
        }
        c.showGrid(nil)
    }

    /// Return and 1 in list view.
    private static func listKeys(_ c: BrowserWindowController,
                                 slot: URL) async throws
    {
        c.showList(nil)
        try await wait()
        let table = c.content.list.table
        guard let i = c.model.entries.firstIndex(where: {
            $0.item.name == "b.jpg" }) else { return }
        table.selectRowIndexes([i], byExtendingSelection: false)
        window.makeFirstResponder(table)
        try await wait()
        key(36, "\r")
        try await wait()
        check((window.firstResponder as? NSTextView)?.isFieldEditor == true,
              "list: Return starts rename \(type(of: window.firstResponder!))")
        key(53, "\u{1B}")
        try await wait()
        check(window.firstResponder === table, "list: Esc ends rename")
        shortcut(18, [])
        try await wait(1)
        check(listing(slot) == ["b.jpg"], "list: 1 moves \(listing(slot))")
        shortcut(6, .maskCommand)
        try await wait(1)
        c.showGrid(nil)
        try await wait()
    }

    /// A drag from the grid as AppKit delivers it to a drop target.
    private final class Drop: NSObject, NSDraggingInfo {
        let draggingPasteboard: NSPasteboard
        let draggingLocation: NSPoint
        let draggingDestinationWindow: NSWindow?
        init(_ pb: NSPasteboard, at p: NSPoint, in w: NSWindow) {
            draggingPasteboard = pb
            draggingLocation = p
            draggingDestinationWindow = w
        }
        var draggingSourceOperationMask: NSDragOperation { .every }
        var draggedImageLocation: NSPoint { draggingLocation }
        var draggedImage: NSImage? { nil }
        var draggingSource: Any? { nil }
        var draggingSequenceNumber: Int { 1 }
        func slideDraggedImage(to screenPoint: NSPoint) {}
        var draggingFormation: NSDraggingFormation = .default
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 1
        func enumerateDraggingItems(
            options: NSDraggingItemEnumerationOptions, for view: NSView?,
            classes: [AnyClass],
            searchOptions: [NSPasteboard.ReadingOptionKey: Any],
            using block: (NSDraggingItem, Int,
                          UnsafeMutablePointer<ObjCBool>) -> Void) {}
        var springLoadingHighlight: NSSpringLoadingHighlight { .none }
        func resetSpringLoading() {}
    }

    /// Drags a photo from the grid onto Quick Move 1 in the sidebar.
    private static func sidebarDrop(_ c: BrowserWindowController,
                                    _ url: URL, slot: URL) async throws
    {
        func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
        func depth(_ v: NSView) -> Int {
            v.superview.map { depth($0) + 1 } ?? 0
        }
        let views = all(window.contentView!)
        guard let table = views.compactMap({ $0 as? NSTableView }).first,
              let e = c.model.entries.first(where: {
                  $0.item.name == url.lastPathComponent }),
              let dragged = DragOut.writer(for: e) as URL?
        else {
            check(false, "sidebar drop set up \(c.model.folder.path) "
                  + "\(c.model.entries.map(\.item.name))")
            return
        }
        let headers = (0..<table.numberOfRows).filter {
            table.rowView(atRow: $0, makeIfNecessary: true)?
                .isGroupRowStyle == true
        }
        guard headers.count >= 2 else { return }
        // Upper part of the row: this used to fall through to onInsert.
        let r = table.rect(ofRow: headers[1] + 1)
        let p = table.convert(NSPoint(x: r.midX, y: r.midY - 0.3 * r.height),
                              to: nil)
        // AppKit hands the drag to the deepest view under the point that
        // takes the dragged type.
        let target = views.filter {
            !$0.registeredDraggedTypes.isEmpty
                && !$0.isHiddenOrHasHiddenAncestor
                && $0.convert($0.bounds, to: nil).contains(p)
        }.max { depth($0) < depth($1) }
        let pb = NSPasteboard(name: .init("filer-selftest-drag"))
        pb.clearContents()
        pb.writeObjects([dragged as NSURL])
        let info = Drop(pb, at: p, in: window)
        _ = target?.draggingEntered(info)
        _ = target?.draggingUpdated(info)
        _ = target?.performDragOperation(info)
        try await wait(1)
        check(listing(slot) == [url.lastPathComponent],
              "photo dropped on Quick Move 1 moves the original "
                  + "\(listing(slot))")
    }

    /// Clicks the Quick Move row in the SwiftUI sidebar, then checks the
    /// folder changed and the grid has the keyboard again.
    private static func sidebarClick(_ c: BrowserWindowController,
                                     slot: URL) async throws
    {
        func tables(_ v: NSView) -> [NSTableView] {
            (v as? NSTableView).map { [$0] } ?? v.subviews.flatMap(tables)
        }
        guard let table = tables(window.contentView!).first else {
            check(false, "sidebar table found")
            return
        }
        // Rows: Favorites header, favorites, Quick Move header, slot 1…
        let headers = (0..<table.numberOfRows).filter {
            table.rowView(atRow: $0, makeIfNecessary: true)?
                .isGroupRowStyle == true
        }
        let row = headers.count >= 2 ? headers[1] + 1 : -1
        check(row >= 0, "sidebar Quick Move row found")
        guard row >= 0 else { return }
        // An inactive window ignores synthetic clicks, so focus the list
        // as a click would and pick the row the way a click does.
        table.window?.makeFirstResponder(table)
        table.selectRowIndexes([row], byExtendingSelection: false)
        try await wait(1)
        check(c.model.folder.lastPathComponent == "Keepers",
              "sidebar click navigates")
        check(window.firstResponder === c.content.grid.grid,
              "focus returns to the grid after a sidebar click")
    }
}
#endif
