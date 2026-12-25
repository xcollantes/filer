import AppKit
import MediaToolbox
import SwiftUI
import VideoToolbox

/// One main-menu item. Every command is a nil-targeted menu item, so
/// the responder chain (and menu validation) decides who handles it.
struct MenuSpec {
    let menu: String
    let title: String
    let action: Selector?
    var key = ""
    var mods: NSEvent.ModifierFlags = .command
    var tag = 0
    var hidden = false
}

private func m(_ menu: String, _ title: String, _ action: String? = nil,
               _ key: String = "", _ mods: NSEvent.ModifierFlags = .command,
               tag: Int = 0, hidden: Bool = false) -> MenuSpec
{
    MenuSpec(menu: menu, title: title, action: action.map { Selector($0) },
             key: key, mods: mods, tag: tag, hidden: hidden)
}

private let up = String(UnicodeScalar(NSUpArrowFunctionKey)!)
private let down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
private let backspace = "\u{8}"

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static var shared: AppDelegate!
    private var controllers: [BrowserWindowController] = []
    private var settings: NSWindow?

    static let menuTable: [MenuSpec] = [
        m("Filer", "About Filer", "orderFrontStandardAboutPanel:"),
        m("Filer", "-"),
        m("Filer", "Settings…", "showSettings:", ","),
        m("Filer", "Export Settings…", "exportSettings:"),
        m("Filer", "Import Settings…", "importSettings:"),
        m("Filer", "-"),
        m("Filer", "Services"),
        m("Filer", "-"),
        m("Filer", "Hide Filer", "hide:", "h"),
        m("Filer", "Hide Others", "hideOtherApplications:", "h",
          [.command, .option]),
        m("Filer", "Show All", "unhideAllApplications:"),
        m("Filer", "-"),
        m("Filer", "Quit Filer", "terminate:", "q"),

        m("File", "New Window", "newWindow:", "n"),
        m("File", "New Tab", "newWindowForTab:", "t"),
        m("File", "New Folder", "newFolder:", "n", [.command, .shift]),
        m("File", "-"),
        m("File", "Open", "openSelection:", "o"),
        m("File", "Open", "openSelection:", down, hidden: true),
        m("File", "Open With"),
        m("File", "Open in Editor", "openInEditor:", "e"),
        m("File", "Open in Terminal", "openInTerminal:", "t",
          [.command, .option]),
        m("File", "Quick Look", "togglePreviewPanel:", "y"),
        m("File", "Show Info", "showInfo:", "i"),
        m("File", "Close Window", "performClose:", "w"),
        m("File", "-"),
        m("File", "Rename", "renameSelection:"),
        m("File", "Duplicate", "duplicate:", "d"),
        m("File", "Add to Sidebar", "addToSidebar:", "t",
          [.command, .control]),
        m("File", "Add to Quick Move", "addToQuickMove:"),
        m("File", "-"),
        m("File", "Image"),
        m("File", "Save Last Frame", "saveLastFrame:", "l"),
        m("File", "Save Current Frame", "saveCurrentFrame:", "l",
          [.command, .shift]),
        m("File", "-"),
        m("File", "Move to Trash", "moveToTrash:", backspace),
        m("File", "Delete Immediately…", "deleteImmediately:", backspace,
          [.command, .option]),
        m("File", "-"),
        m("File", "Reveal in Finder", "revealInFinder:"),
        m("File", "Show Package Contents", "showPackageContents:"),
        m("File", "Eject", "ejectVolume:", "e", [.command, .shift]),

        // File › Image. Tags index Convert.formats.
        m("Image", "Convert to JPEG", "convertImage:", tag: 0),
        m("Image", "Convert to PNG", "convertImage:", tag: 1),
        m("Image", "Convert to HEIC", "convertImage:", tag: 2),
        m("Image", "Convert to TIFF", "convertImage:", tag: 3),
        m("Image", "-"),
        m("Image", "Add Watermark…", "addWatermark:"),
        m("Image", "Strip All Metadata", "stripMetadata:"),

        m("Edit", "Undo", "undo:", "z"),
        m("Edit", "Redo", "redo:", "z", [.command, .shift]),
        m("Edit", "-"),
        m("Edit", "Cut", "cut:", "x"),
        m("Edit", "Copy", "copy:", "c"),
        m("Edit", "Paste", "paste:", "v"),
        m("Edit", "Move Item Here", "pasteMove:", "v", [.command, .option]),
        m("Edit", "Copy Path", "copyPath:", "c", [.command, .option]),
        m("Edit", "Select All", "selectAll:", "a"),
        m("Edit", "-"),
        m("Edit", "Find", "focusSearch:", "f"),

        m("View", "as Grid", "showGrid:", "1", [.command, .control]),
        m("View", "as List", "showList:", "2", [.command, .control]),
        m("View", "-"),
        m("View", "Bigger Tiles", "zoomIn:", "+"),
        m("View", "Bigger Tiles", "zoomIn:", "=", hidden: true),
        m("View", "Smaller Tiles", "zoomOut:", "-"),
        m("View", "Fit Whole Image", "toggleFit:"),
        m("View", "Show Names", "toggleNames:"),
        m("View", "Group File Sets", "toggleGrouping:"),
        m("View", "Blur Images", "toggleBlur:", "b", [.command, .shift]),
        m("View", "Strip Metadata When Dragging", "toggleStrip:"),
        m("View", "-"),
        m("View", "Sort by Name", "sortBy:", tag: SortKey.name.rawValue),
        m("View", "Sort by Date Added", "sortBy:",
          tag: SortKey.added.rawValue),
        m("View", "Sort by Date Modified", "sortBy:",
          tag: SortKey.date.rawValue),
        m("View", "Sort by Size", "sortBy:", tag: SortKey.size.rawValue),
        m("View", "Sort by Kind", "sortBy:", tag: SortKey.kind.rawValue),
        m("View", "-"),
        m("View", "All Files", "filterKind:", tag: 0),
        m("View", "Images", "filterKind:", tag: 1),
        m("View", "Videos", "filterKind:", tag: 2),
        m("View", "-"),
        m("View", "Show Sidebar", "toggleSidebar:", "s", [.command, .control]),
        m("View", "Show Preview", "toggleInspector:", "p", [.command, .shift]),
        m("View", "Show Hidden Files", "toggleHidden:", ".",
          [.command, .shift]),
        m("View", "-"),
        m("View", "Focus Sidebar", "focusSidebar:", "1", [.command, .option]),
        m("View", "Focus Files", "focusFiles:", "2", [.command, .option]),
        m("View", "Focus Preview", "focusPreview:", "3", [.command, .option]),
        m("View", "Edit Description", "editDescription:", "e",
          [.command, .option]),

        m("Go", "Back", "goBack:", "["),
        m("Go", "Forward", "goForward:", "]"),
        m("Go", "Enclosing Folder", "goUp:", up),
        m("Go", "-"),
        m("Go", "Computer", "goPlace:", tag: 0),
        m("Go", "Home", "goPlace:", "h", [.command, .shift], tag: 1),
        m("Go", "Desktop", "goPlace:", "d", [.command, .shift], tag: 2),
        m("Go", "Documents", "goPlace:", "o", [.command, .shift], tag: 3),
        m("Go", "Downloads", "goPlace:", "l", [.command, .option], tag: 4),
        m("Go", "iCloud Drive", "goPlace:", "i", [.command, .shift], tag: 5),
        m("Go", "Applications", "goPlace:", "a", [.command, .shift], tag: 6),
        m("Go", "Utilities", "goPlace:", "u", [.command, .shift], tag: 7),
        m("Go", "Home Page", "showHomePage:"),
        m("Go", "-"),
        m("Go", "Go to Folder…", "goToFolder:", "g", [.command, .shift]),
        m("Go", "Power Menu…", "showPowerMenu:", "k"),
        m("Go", "Quick Open…", "showQuickOpen:", "p"),

        m("Window", "Minimize", "performMiniaturize:", "m"),
        m("Window", "Zoom", "performZoom:"),
        m("Window", "Enter Full Screen", "toggleFullScreen:", "f",
          [.command, .control]),
        m("Window", "-"),
        m("Window", "Bring All to Front", "arrangeInFront:"),
        m("Window", "-"),
    ] + (1...9).map {
        m("Window", $0 == 9 ? "Show Last Tab" : "Show Tab \($0)",
          "selectTab:", "\($0)", tag: $0)
    } + (1...9).map {
        m("Quick Move", "Move to Quick Move \($0)", "quickMove:", "\($0)",
          [], tag: $0)
    } + [m("Quick Move", "-")] + (1...9).map {
        m("Quick Move", "Copy to Quick Move \($0)", "quickCopy:", "\($0)",
          [.option, .shift], tag: $0)
    }

    static let menuOrder = ["Filer", "File", "Edit", "View", "Go",
                            "Quick Move", "Window"]
    /// Menus that sit inside another, under an item of the same title.
    static let submenus = ["Image"]

    static func buildMenu() -> NSMenu {
        let main = NSMenu()
        for name in menuOrder {
            let menu = fill(NSMenu(title: name))
            main.addItem(withTitle: name, action: nil, keyEquivalent: "")
                .submenu = menu
            if name == "Window" { NSApp?.windowsMenu = menu }
        }
        Shortcuts.shared.apply(to: main)
        return main
    }

    /// Adds the items `menuTable` lists under `menu`'s title.
    private static func fill(_ menu: NSMenu) -> NSMenu {
        for spec in menuTable where spec.menu == menu.title {
            if spec.title == "-" { menu.addItem(.separator()); continue }
            let item = menu.addItem(withTitle: spec.title,
                                    action: spec.action, keyEquivalent: "")
            if spec.action != nil {
                item.identifier = .init(Command.menu(spec).id)
            }
            item.tag = spec.tag
            item.isHidden = spec.hidden
            item.allowsKeyEquivalentWhenHidden = spec.hidden
            if spec.title == "Services" {
                item.submenu = NSMenu()
                NSApp?.servicesMenu = item.submenu
            } else if spec.title == "Open With" {
                item.submenu = openWithMenu()
            } else if submenus.contains(spec.title) {
                item.submenu = fill(NSMenu(title: spec.title))
            }
        }
        return menu
    }

    static func openWithMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = shared
        return menu
    }

    /// Fills Open With from the key window's selection.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let c = NSApp.keyWindow?.windowController as? BrowserWindowController
        guard let url = c?.model.selectedEntries.first?.item.url else {
            return
        }
        let apps = NSWorkspace.shared.urlsForApplications(toOpen: url)
        for app in apps {
            let item = menu.addItem(
                withTitle: FileManager.default.displayName(atPath: app.path),
                action: #selector(ContentController.openWith(_:)),
                keyEquivalent: "")
            item.representedObject = app
            let icon = NSWorkspace.shared.icon(forFile: app.path)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
        }
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        UserDefaults.standard.register(defaults: [DragOut.key: true])
        if UserDefaults.standard.bool(forKey: Blur.onLaunchKey) {
            UserDefaults.standard.set(true, forKey: Blur.key)
        }
        DragOut.cleanUp()
        NSApp.mainMenu = Self.buildMenu()
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) {
            Shortcut.enterAsReturn($0)
        }
        restoreTabs()
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil,
            queue: .main) { _ in MainActor.assumeIsolated { Blur.refresh() } }
        // MXF / pro codecs and installed Media Extensions (BRAW, R3D).
        Task.detached(priority: .utility) {
            MTRegisterProfessionalVideoWorkflowFormatReaders()
            VTRegisterProfessionalVideoWorkflowVideoDecoders()
        }
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if env["FILER_SELFTEST"] != nil { SelfTest.run() }
        if env["FILER_PROBE"] != nil { SelfTest.probe() }
        #endif
    }

    func applicationWillTerminate(_ note: Notification) {
        let front = NSApp.orderedWindows.lazy.compactMap {
            $0.windowController as? BrowserWindowController
        }.first
        front?.saveFrame()
        saveTabs()
    }

    func applicationShouldHandleReopen(_ app: NSApplication,
                                       hasVisibleWindows flag: Bool) -> Bool
    {
        if !flag { newWindow(nil) }
        return true
    }

    func makeController(folder: URL) -> BrowserWindowController {
        let c = BrowserWindowController(folder: folder)
        controllers.append(c)
        return c
    }

    func closed(_ c: BrowserWindowController) {
        c.saveFrame()
        controllers.removeAll { $0 === c }
        saveTabs()
    }

    var controllerList: [BrowserWindowController] { controllers }

    private var newWindowFolder: URL {
        let path = UserDefaults.standard.string(forKey: "newWindowFolder")
        return path.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser
    }

    @objc func newWindow(_ sender: Any?) {
        let c = makeController(folder: newWindowFolder)
        c.model.home = UserDefaults.standard.bool(forKey: HomeView.key)
        c.restoreFrame()
        if let key = NSApp.keyWindow {
            c.window?.setFrameTopLeftPoint(
                key.cascadeTopLeft(from: NSPoint(x: key.frame.minX,
                                                 y: key.frame.maxY)))
        }
        c.showWindow(nil)
    }

    @objc func newWindowForTab(_ sender: Any?) { newWindow(sender) }

    /// Open tabs, per window, as folder paths.
    private func saveTabs() {
        var seen = Set<ObjectIdentifier>()
        var groups: [[String]] = []
        for c in controllers {
            guard let w = c.window, !seen.contains(ObjectIdentifier(w))
            else { continue }
            let tabs = w.tabbedWindows ?? [w]
            tabs.forEach { seen.insert(ObjectIdentifier($0)) }
            groups.append(tabs.compactMap {
                guard let tc = $0.windowController as? BrowserWindowController,
                      controllers.contains(where: { $0 === tc }) else {
                    return nil
                }
                return tc.model.folder.path
            })
        }
        UserDefaults.standard.set(groups.filter { !$0.isEmpty },
                                  forKey: "openTabs")
    }

    private func restoreTabs() {
        let groups = UserDefaults.standard.array(forKey: "openTabs")
            as? [[String]] ?? []
        for group in groups {
            var first: BrowserWindowController?
            for path in group
                where FileManager.default.fileExists(atPath: path)
            {
                let c = makeController(folder: URL(fileURLWithPath: path))
                if let first, let w = c.window {
                    first.window?.addTabbedWindow(w, ordered: .above)
                } else {
                    first = c
                    c.restoreFrame()
                    c.showWindow(nil)
                }
            }
            first?.window?.makeKeyAndOrderFront(nil)
        }
        if controllers.isEmpty { newWindow(nil) }
    }

    @objc func toggleBlur(_ sender: Any?) {
        UserDefaults.standard.set(!Blur.isOn, forKey: Blur.key)
    }

    @objc func toggleStrip(_ sender: Any?) {
        UserDefaults.standard.set(!DragOut.isOn, forKey: DragOut.key)
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleBlur(_:)) {
            item.state = Blur.isOn ? .on : .off
        } else if item.action == #selector(toggleStrip(_:)) {
            item.state = DragOut.isOn ? .on : .off
        }
        return true
    }

    @objc func exportSettings(_ sender: Any?) { SettingsTransfer.export() }
    @objc func importSettings(_ sender: Any?) {
        SettingsTransfer.importFile()
    }

    @objc func showSettings(_ sender: Any?) {
        if settings == nil {
            let w = NSWindow(contentViewController: NSHostingController(
                rootView: SettingsView()))
            w.title = "Filer Settings"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            settings = w
        }
        settings?.center()
        settings?.makeKeyAndOrderFront(nil)
    }
}

/// Editors for ⌘E and the folder new windows open in.
struct SettingsView: View {
    @AppStorage("imageEditor") private var imageEditor = ""
    @AppStorage("videoEditor") private var videoEditor = ""
    @AppStorage("newWindowFolder") private var newWindowFolder = ""
    @AppStorage(HomeView.key) private var homePage = false
    @AppStorage(Terminal.key) private var terminal = ""
    @AppStorage(Blur.key) private var blur = false
    @AppStorage(Blur.onLaunchKey) private var blurOnLaunch = false
    @AppStorage(DragOut.key) private var strip = true
    @AppStorage(FileSets.key) private var grouping = false
    private let keys = Shortcuts.shared
    /// Set by the power menu to open a given tab.
    @AppStorage("settingsTab") private var tab = "General"

    var body: some View {
        TabView(selection: $tab) {
            Tab("General", systemImage: "gearshape", value: "General") {
                Form {
                    choose(keys.tip("Image editor", "File/Open in Editor"),
                           $imageEditor, app: true)
                    choose(keys.tip("Video editor", "File/Open in Editor"),
                           $videoEditor, app: true)
                    choose(keys.tip("Terminal", "File/Open in Terminal"),
                           $terminal, app: true, none: "Terminal")
                    choose("New windows open", $newWindowFolder, app: false)
                    Toggle("New windows open on the Home Page",
                           isOn: $homePage)
                    Toggle("Blur all images and videos", isOn: $blur)
                    Toggle("Turn blur on when Filer opens",
                           isOn: $blurOnLaunch)
                    Toggle("Strip metadata from photos dragged out",
                           isOn: $strip)
                    Toggle("Group RAW+JPEG, Live Photos and sidecars",
                           isOn: $grouping)
                    LabeledContent("Settings file") {
                        Button("Export…") { SettingsTransfer.export() }
                        Button("Import…") { SettingsTransfer.importFile() }
                    }
                }
                .formStyle(.grouped)
                // A grouped Form scrolls, so it has no height of its own:
                // without one the window opens too short to show it.
                .frame(width: 520, height: 440)
            }
            Tab("Shortcuts", systemImage: "keyboard", value: "Shortcuts") {
                ShortcutsView()
            }
        }
    }

    private func choose(_ label: String, _ value: Binding<String>, app: Bool,
                        none: String? = nil) -> some View
    {
        LabeledContent(label) {
            HStack {
                Text(value.wrappedValue.isEmpty
                    ? none ?? (app ? "None" : "Home")
                    : FileManager.default.displayName(
                        atPath: value.wrappedValue))
                    .foregroundStyle(.secondary)
                Button("Choose…") {
                    if let url = Self.pick(app: app) {
                        value.wrappedValue = url.path
                    }
                }
            }
        }
    }

    /// Asks for an app, or a folder when `app` is false.
    static func pick(app: Bool) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = !app
        panel.canChooseFiles = app
        if app {
            panel.allowedContentTypes = [.application]
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
        }
        return panel.runModal() == .OK ? panel.url : nil
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
AppDelegate.shared = delegate
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
