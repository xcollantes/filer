import Testing
import AppKit
@testable import Filer

@Test func menuTableHasNoDuplicateShortcuts() {
    var seen: [String: String] = [:]
    for spec in AppDelegate.menuTable where !spec.key.isEmpty {
        let combo = "\(spec.mods.rawValue)|\(spec.key.lowercased())"
        #expect(seen[combo] == nil,
                "\(spec.title) reuses the shortcut of \(seen[combo] ?? "")")
        seen[combo] = spec.title
    }
    #expect(seen.count > 40)
}

@Test func everyMenuItemSitsInAKnownMenu() {
    let menus = Set(AppDelegate.menuOrder + AppDelegate.submenus)
    #expect(AppDelegate.menuTable.allSatisfy { menus.contains($0.menu) })
}

@Test func defaultShortcutsNeverCollideAcrossMenusAndGridKeys() {
    let keys = Command.all.compactMap(\.fallback)
    #expect(Set(keys).count == keys.count)
    #expect(Command.all.allSatisfy { Command.groups.contains($0.group) })
}

@Test func rebindingTakesTheKeyOffTheOtherCommandAndPersists() throws {
    let suite = "filer-test-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = Shortcuts(store: defaults)
    let cut = try #require(Command.all.first { $0.title == "Cut" })
    let quickLook = GridKey.quickLook.command
    let cmdX = try #require(cut.fallback)

    #expect(store.set(cmdX, for: quickLook) == ["Cut"])
    #expect(store.shortcut(for: cut) == nil)
    #expect(store.shortcut(for: quickLook)?.display == "⌘X")

    let reloaded = Shortcuts(store: defaults)
    #expect(reloaded.shortcut(for: quickLook) == cmdX)
    #expect(reloaded.shortcut(for: cut) == nil)

    reloaded.resetAll()
    #expect(reloaded.shortcut(for: cut) == cmdX)
    #expect(Shortcuts(store: defaults).shortcut(for: quickLook)?.key == " ")
}

@Test func shortcutsDisplayLikeMenus() {
    #expect(Shortcut(key: "1", mods: [.option, .shift]).display == "⌥⇧1")
    #expect(Shortcut(key: "\u{8}", mods: .command).display == "⌘⌫")
    #expect(Shortcut(key: " ", mods: []).display == "Space")
}

@Test @MainActor func enterKeyFiresAMenuItemBoundToReturn() throws {
    let cg = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 76,
                                  keyDown: true))
    cg.flags = .maskShift
    let enter = try #require(NSEvent(cgEvent: cg))
    let menu = NSMenu()
    let item = menu.addItem(withTitle: "Open",
                            action: #selector(NSText.selectAll(_:)),
                            keyEquivalent: "\r")
    item.keyEquivalentModifierMask = .shift
    item.target = NSTextView()
    #expect(!menu.performKeyEquivalent(with: enter))
    #expect(menu.performKeyEquivalent(with: Shortcut.enterAsReturn(enter)))
}

@Test @MainActor func powerMenuListsCommandsWithTheirShortcuts() throws {
    // Toggles answer to the app delegate; without one they are disabled.
    let delegate = AppDelegate()
    NSApplication.shared.delegate = delegate
    defer { NSApplication.shared.delegate = nil }
    let items = PowerMenu.commands(in: AppDelegate.buildMenu())
    let blur = try #require(PowerMenu.filter(items, "view blur").first)
    #expect(blur.title == "Blur Images")
    #expect(blur.shortcut == Shortcuts.shared.shortcut(
        for: Command.all.first { $0.id == "View/Blur Images" }!)?.display
        ?? "")
    #expect(!items.contains { $0.title == "Power Menu…" })
    #expect(PowerMenu.filter(items, "zzqx").isEmpty)
}

@Test @MainActor func powerMenuSettingsShowTheirStateAndValue() throws {
    let suite = "filer-test-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: Blur.key)
    defaults.set("/System/Applications/Preview.app", forKey: "imageEditor")
    let items = PowerMenu.settingItems(defaults)
    let blur = try #require(items.first { $0.title == "Blur Images and Videos" })
    let strip = try #require(items.first {
        $0.title == "Strip Metadata When Dragging" })
    let editor = try #require(items.first { $0.title == "Image Editor" })
    #expect(blur.checked && !strip.checked)
    #expect(editor.detail.contains("Preview"))
    guard case .toggle(Blur.key) = blur.action else {
        Issue.record("Blur row should flip the setting")
        return
    }
}

@Test @MainActor func toolbarSortMenuShowsEverySort() throws {
    let c = BrowserWindowController(
        folder: FileManager.default.temporaryDirectory)
    let item = try #require(c.toolbar(
        NSToolbar(), itemForItemIdentifier: .init("sort"),
        willBeInsertedIntoToolbar: false) as? NSMenuToolbarItem)
    // AppKit hides a pull-down's first item, so it must not be a sort.
    #expect(item.menu.items.first?.title == "")
    #expect(item.menu.items.dropFirst().map(\.title) == [
        "Sort by Name", "Sort by Date Added", "Sort by Date Modified",
        "Sort by Size", "Sort by Kind",
    ])
}

@Test @MainActor func labelsShowTheCurrentShortcut() throws {
    let suite = "filer-test-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = Shortcuts(store: defaults)
    #expect(store.tip("Filter", "Edit/Find") == "Filter (⌘F)")
    let find = try #require(Command.all.first { $0.id == "Edit/Find" })
    store.set(nil, for: find)
    #expect(store.tip("Filter", "Edit/Find") == "Filter")

    let menu = ContentController(model: BrowserModel(
        folder: FileManager.default.temporaryDirectory)).contextMenu()
    let copy = try #require(menu.items.first { $0.title == "Copy" })
    #expect(copy.identifier?.rawValue == "Edit/Copy")
    #expect(menu.items.contains { $0.title == "Strip All Metadata" })
    // Every command in it maps to one in the menu bar.
    #expect(menu.items.allSatisfy {
        $0.isSeparatorItem || $0.hasSubmenu || $0.identifier != nil
    })
}

@Test(arguments: ["Sidebar", "Preview"])
@MainActor func panelButtonShowsItsShortcut(_ name: String) async throws {
    let c = BrowserWindowController(
        folder: FileManager.default.temporaryDirectory)
    let split = try #require(
        c.window?.contentViewController as? NSSplitViewController)
    let items = try #require(c.window?.toolbar?.items)
    let left = name == "Sidebar"
    let item = try #require(left ? items.first : items.last)
    let panel = try #require(left ? split.splitViewItems.first
                             : split.splitViewItems.last)
    let tip = Shortcuts.shared.tip("Show/Hide \(name)", "View/Show \(name)")
    #expect(item.toolTip == tip)
    // AppKit must not put its own text back as the panel toggles.
    let was = panel.isCollapsed
    #expect(NSApplication.shared.sendAction(
        try #require(item.action), to: item.target, from: item))
    try await Task.sleep(for: .milliseconds(500))
    #expect(panel.isCollapsed != was)
    #expect(item.toolTip == tip)
}
