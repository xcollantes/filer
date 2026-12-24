import AppKit
import SwiftUI

/// Favorites, Quick Move slots and mounted volumes (app-wide).
@Observable final class Places {
    static let shared = Places()
    private(set) var favorites: [URL] = []
    private(set) var quickMove: [URL] = []
    private(set) var volumes: [URL] = []
    /// Google Drive, Dropbox, OneDrive… (File Provider folders).
    private(set) var cloud: [URL] = []

    init() {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let defaults: [URL] = [
            home, home.appendingPathComponent("Desktop"),
            home.appendingPathComponent("Documents"),
            home.appendingPathComponent("Downloads"),
            home.appendingPathComponent("Pictures"),
            home.appendingPathComponent("Movies"),
            home.appendingPathComponent(
                "Library/Mobile Documents/com~apple~CloudDocs"),
            URL(fileURLWithPath: "/Applications"),
        ].filter { fm.fileExists(atPath: $0.path) }
        favorites = Self.load("favorites") ?? defaults
        quickMove = Self.load("quickMove") ?? []
        refreshVolumes()
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification,
                     NSWorkspace.didUnmountNotification]
        {
            nc.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { Places.shared.refreshVolumes() }
            }
        }
    }

    func slot(_ n: Int) -> URL? {
        n >= 1 && n <= quickMove.count ? quickMove[n - 1] : nil
    }

    func refreshVolumes() {
        volumes = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeNameKey],
            options: [.skipHiddenVolumes]) ?? []
        // iCloudDrive-* there are stale copies; iCloud is under Favorites.
        let storage = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/CloudStorage")
        cloud = ((try? FileManager.default.contentsOfDirectory(
            at: storage, includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles])) ?? [])
            .filter { !$0.lastPathComponent.hasPrefix("iCloudDrive-") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func addFavorite(_ url: URL) {
        guard !favorites.contains(url) else { return }
        favorites.append(url)
        save()
    }

    func addQuickMove(_ url: URL) {
        guard !quickMove.contains(url), quickMove.count < 9 else { return }
        quickMove.append(url)
        save()
    }

    func remove(_ url: URL) {
        favorites.removeAll { $0 == url }
        quickMove.removeAll { $0 == url }
        save()
    }

    func setFavorites(_ urls: [URL]) {
        favorites = urls
        save()
    }

    func moveFavorites(_ from: IndexSet, _ to: Int) {
        favorites.move(fromOffsets: from, toOffset: to)
        save()
    }

    func setQuickMove(_ urls: [URL]) {
        quickMove = Array(urls.prefix(9))
        save()
    }

    func moveQuickMove(_ from: IndexSet, _ to: Int) {
        quickMove.move(fromOffsets: from, toOffset: to)
        save()
    }

    func eject(_ url: URL) {
        do { try NSWorkspace.shared.unmountAndEjectDevice(at: url) }
        catch { NSAlert(error: error).runModal() }
    }

    /// Bookmarks, so entries follow folders that get renamed or moved.
    private static func load(_ key: String) -> [URL]? {
        guard let list = UserDefaults.standard.array(forKey: key)
            as? [Data] else { return nil }
        return list.compactMap {
            var stale = false
            return try? URL(resolvingBookmarkData: $0,
                            bookmarkDataIsStale: &stale)
        }
    }

    private func save() {
        for (key, urls) in [("favorites", favorites),
                            ("quickMove", quickMove)]
        {
            UserDefaults.standard.set(
                urls.compactMap { try? $0.bookmarkData() }, forKey: key)
        }
    }
}

/// SwiftUI sidebar: Favorites, Quick Move 1–9, Locations.
struct SidebarView: View {
    let model: BrowserModel
    let open: (URL) -> Void
    let places = Places.shared

    var body: some View {
        List(selection: Binding(
            get: { model.folder }, set: { $0.map(open) }
        )) {
            Section("Favorites") {
                ForEach(places.favorites, id: \.self) { url in
                    row(url, icon: icon(url), label: name(url),
                        hint: goKey(url))
                }
                .onMove(perform: places.moveFavorites)
                .onInsert(of: [.fileURL]) { _, providers in
                    load(providers) { $0.forEach(places.addFavorite) }
                }
            }
            Section("Quick Move") {
                ForEach(Array(places.quickMove.enumerated()), id: \.element)
                { i, url in
                    row(url, icon: "\(i + 1).circle", label: name(url),
                        hint: moveKey(i + 1))
                }
                .onMove(perform: places.moveQuickMove)
                .onInsert(of: [.fileURL]) { _, providers in
                    load(providers) { $0.forEach(places.addQuickMove) }
                }
                if places.quickMove.isEmpty {
                    Text("Drop a folder here")
                        .foregroundStyle(.secondary)
                        .dropDestination(for: URL.self) { urls, _ in
                            urls.forEach(places.addQuickMove)
                            return true
                        }
                }
            }
            Section("Locations") {
                ForEach(places.cloud, id: \.self) { url in
                    let (name, account) = cloudName(url)
                    row(url, icon: "cloud", label: name, hint: account)
                }
                ForEach(places.volumes, id: \.self) { url in
                    row(url, icon: url.path == "/" ? "internaldrive"
                        : "externaldrive", label: volumeName(url),
                        eject: url.path != "/")
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func row(_ url: URL, icon: String, label: String,
                     hint: String? = nil, eject: Bool = false) -> some View
    {
        HStack {
            Label(label, systemImage: icon)
            Spacer()
            if let hint {
                Text(hint).font(.caption).foregroundStyle(.tertiary)
            }
            if eject {
                Button { places.eject(url) } label: {
                    Image(systemName: "eject")
                }
                .buttonStyle(.plain).focusable(false).help("Eject")
            }
        }
        // Fill the cell, or drops near a row's edge fall through to
        // onInsert, which only takes folders.
        .frame(maxHeight: .infinity)
        .tag(url)
        .dropDestination(for: URL.self) { urls, _ in
            DropRules.perform(urls, into: url)
        }
        .contextMenu {
            if !places.quickMove.contains(url), places.quickMove.count < 9 {
                Button("Add to Quick Move") { places.addQuickMove(url) }
            }
            if places.favorites.contains(url)
                || places.quickMove.contains(url)
            {
                Button("Remove from Sidebar") { places.remove(url) }
            }
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            Button("Open in Terminal") { Terminal.open([url]) }
        }
    }

    /// The slot's current Move shortcut, as rebound in Settings.
    private func moveKey(_ n: Int) -> String? {
        Shortcuts.shared.label("Quick Move/Move to Quick Move \(n)")
    }

    /// The Go menu's shortcut for this folder, if it lists it.
    private func goKey(_ url: URL) -> String? {
        BrowserWindowController.places.firstIndex { $0.path == url.path }
            .flatMap {
                Command.id(#selector(BrowserWindowController.goPlace(_:)),
                           tag: $0)
            }
            .flatMap(Shortcuts.shared.label)
    }

    private func name(_ url: URL) -> String {
        if url.path.hasSuffix("com~apple~CloudDocs") { return "iCloud Drive" }
        return FileManager.default.displayName(atPath: url.path)
    }

    /// "GoogleDrive-me@x.com" → ("Google Drive", "me@x.com").
    private func cloudName(_ url: URL) -> (String, String?) {
        let parts = url.lastPathComponent.split(
            separator: "-", maxSplits: 1).map(String.init)
        let name = parts[0].replacing(/([a-z])([A-Z])/) {
            "\($0.1) \($0.2)"
        }
        return (name, parts.count > 1 ? parts[1] : nil)
    }

    private func volumeName(_ url: URL) -> String {
        (try? url.resourceValues(forKeys: [.volumeNameKey]).volumeName)
            ?? url.lastPathComponent
    }

    private func icon(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser
        switch url.lastPathComponent {
        case home.lastPathComponent where url == home: return "house"
        case "Desktop": return "menubar.dock.rectangle"
        case "Documents": return "doc"
        case "Downloads": return "arrow.down.circle"
        case "Pictures": return "photo"
        case "Movies": return "film"
        case "Applications": return "square.grid.3x3"
        case "com~apple~CloudDocs": return "icloud"
        default: return "folder"
        }
    }

    private func load(_ providers: [NSItemProvider],
                      _ done: @escaping @MainActor ([URL]) -> Void)
    {
        for p in providers {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                let dir = try? url?.resourceValues(forKeys: [.isDirectoryKey])
                Task { @MainActor in
                    guard let url, dir?.isDirectory == true else {
                        return NSSound.beep()
                    }
                    done([url])
                }
            }
        }
    }
}
