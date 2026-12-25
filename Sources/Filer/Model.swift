import AVKit
import CoreServices
import Foundation
import Observation
import UniformTypeIdentifiers

/// One file or folder on disk, read off the main thread.
nonisolated struct FileItem: Hashable, Sendable {
    let url: URL
    let name: String
    let isFolder: Bool  // a directory that is not a package
    let isPackage: Bool
    let size: Int64
    let modified: Date
    let type: UTType?
    var added = Date.distantPast

    var ext: String { (name as NSString).pathExtension.lowercased() }
    var isImage: Bool { type?.conforms(to: .image) ?? false }
    var isVideo: Bool { type?.conforms(to: .movie) ?? false }
}

/// A grid tile: the displayed file plus the other members of its set.
nonisolated struct Entry: Hashable, Sendable, Identifiable {
    var item: FileItem
    var members: [FileItem]
    var badge: String?

    init(item: FileItem, members: [FileItem], badge: String?) {
        self.item = item
        self.members = members
        self.badge = badge
    }

    init(single item: FileItem) {
        self.init(item: item, members: [item], badge: nil)
    }

    var id: URL { item.url }
    var urls: [URL] { members.map(\.url) }
    var size: Int64 { members.reduce(0) { $0 + $1.size } }
}

/// Same folder + same base name → one set (RAW+JPEG, Live Photo,
/// sidecars).
nonisolated enum FileSets {
    /// Settings: group sets in every window (View › Group File Sets).
    /// Off unless turned on.
    static let key = "groupFileSets"
    static let raw: Set<String> = [
        "cr2", "cr3", "crw", "nef", "nrw", "arw", "srf", "sr2", "dng",
        "raf", "orf", "rw2", "pef", "srw", "x3f", "3fr", "iiq", "erf",
    ]
    /// Displayed first, in this order, when present in a set.
    static let preferred = ["jpg", "jpeg", "heic", "heif", "png", "tif",
                            "tiff"]
    static let videos: Set<String> = ["mov", "mp4"]
    static let sidecars: Set<String> = ["xmp", "aae", "lrf", "thm", "srt"]
    static var groupable: Set<String> {
        raw.union(preferred).union(videos).union(sidecars)
    }

    private static func key(_ url: URL) -> String? {
        let ext = url.pathExtension.lowercased()
        guard groupable.contains(ext) else { return nil }
        return url.deletingPathExtension().path.lowercased()
    }

    private static func rank(_ ext: String) -> Int {
        if let i = preferred.firstIndex(of: ext) { return i }
        if raw.contains(ext) { return 10 }
        if videos.contains(ext) { return 20 }
        return 30
    }

    static func group(_ items: [FileItem]) -> [Entry] {
        var buckets: [String: [FileItem]] = [:]
        var out: [Entry] = []
        for item in items {
            if !item.isFolder, let k = key(item.url) {
                buckets[k, default: []].append(item)
            } else {
                out.append(Entry(single: item))
            }
        }
        for bucket in buckets.values {
            out += makeSets(bucket)
        }
        return out
    }

    private static func makeSets(_ bucket: [FileItem]) -> [Entry] {
        let images = bucket.filter {
            raw.contains($0.ext) || preferred.contains($0.ext)
        }
        let movs = bucket.filter { videos.contains($0.ext) }
        let cars = bucket.filter { sidecars.contains($0.ext) }
        var members: [FileItem]
        if !images.isEmpty {
            let live = movs.filter { $0.ext == "mov" }
            members = images + (live.count == 1 ? live : []) + cars
        } else if movs.count == 1, !cars.isEmpty {
            members = movs + cars
        } else {
            return bucket.map { Entry(single: $0) }
        }
        let rest = bucket.filter { !members.contains($0) }
        if members.count == 1 {
            return bucket.map { Entry(single: $0) }
        }
        members.sort { rank($0.ext) < rank($1.ext) }
        let shown = members[0]
        return [Entry(item: shown, members: members,
                      badge: badge(shown, members))]
            + rest.map { Entry(single: $0) }
    }

    private static func badge(_ shown: FileItem, _ all: [FileItem])
        -> String?
    {
        var parts: [String] = []
        let others = all.filter {
            $0 != shown && (raw.contains($0.ext) || preferred.contains($0.ext))
        }
        if !others.isEmpty {
            let names = others.map {
                raw.contains($0.ext) ? "RAW" : $0.ext.uppercased()
            }
            parts.append((names + [shown.ext.uppercased()])
                .joined(separator: "+"))
        }
        let hasImage = all.contains { !videos.contains($0.ext)
            && !sidecars.contains($0.ext) }
        if hasImage, all.contains(where: { $0.ext == "mov" }) {
            parts.append("LIVE")
        }
        let cars = Set(all.filter { sidecars.contains($0.ext) }
            .map { "+" + $0.ext.uppercased() })
        parts += cars.sorted()
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Groups loose URLs (e.g. from the pasteboard) into sets.
    static func groupURLs(_ urls: [URL]) -> [[URL]] {
        var order: [String] = []
        var groups: [String: [URL]] = [:]
        for url in urls {
            let k = key(url) ?? url.path
            if groups[k] == nil { order.append(k) }
            groups[k, default: []].append(url)
        }
        return order.map { groups[$0]! }
    }
}

/// Reads folders off the main thread.
nonisolated enum Listing {
    static let keys: [URLResourceKey] = [
        .isDirectoryKey, .isPackageKey, .fileSizeKey,
        .contentModificationDateKey, .contentTypeKey,
        .addedToDirectoryDateKey,
    ]

    static func item(_ url: URL) -> FileItem {
        let v = try? url.resourceValues(forKeys: Set(keys))
        let dir = v?.isDirectory ?? false
        let pkg = v?.isPackage ?? false
        let modified = v?.contentModificationDate ?? .distantPast
        return FileItem(
            url: url, name: url.lastPathComponent,
            isFolder: dir && !pkg, isPackage: pkg,
            size: Int64(v?.fileSize ?? 0),
            modified: modified, type: v?.contentType,
            added: v?.addedToDirectoryDate ?? modified
        )
    }

    @concurrent static func list(_ folder: URL, hidden: Bool) async throws
        -> [FileItem]
    {
        let urls = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys,
            options: hidden ? [] : [.skipsHiddenFiles])
        // Rebuilt on `folder` as given: the listing resolves symlinks
        // (/var → /private/var), so URLs to select would never match.
        return urls.map {
            item(folder.appendingPathComponent(
                $0.lastPathComponent, isDirectory: $0.hasDirectoryPath))
        }
    }
}

/// FSEvents on one folder; calls `onChange` (on a background queue)
/// after changes settle.
nonisolated final class FolderWatcher: @unchecked Sendable {
    private final class Box: Sendable {
        let fire: @Sendable () -> Void
        init(_ fire: @escaping @Sendable () -> Void) { self.fire = fire }
    }

    private var stream: FSEventStreamRef?
    private let box: Box
    private let queue = DispatchQueue(label: "filer.fsevents")

    // ponytail: watches the open folder only (subfolder events just
    // trigger a cheap re-list); a tree watch is needed for disclosure
    // triangles in M3.
    init(_ url: URL, latency: Double = 0.25,
         onChange: @escaping @Sendable () -> Void)
    {
        box = Box(onChange)
        var ctx = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(box).toOpaque(),
            retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<Box>.fromOpaque(info).takeUnretainedValue().fire()
        }
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagNoDefer)
        stream = FSEventStreamCreate(
            nil, callback, &ctx, [url.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency, flags)
        if let stream {
            FSEventStreamSetDispatchQueue(stream, queue)
            FSEventStreamStart(stream)
        }
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}

enum SortKey: Int {
    case name, date, size, kind, added

    /// Names and kinds start A→Z; dates and sizes start newest/biggest.
    var ascendingFirst: Bool { self == .name || self == .kind }
}

/// Per-tab state: folder, entries, history, view options, selection.
@Observable final class BrowserModel {
    enum ViewMode: Int { case grid, list }
    enum Kind: Int { case all, images, videos }

    private(set) var folder: URL
    private(set) var entries: [Entry] = []
    /// Bumped whenever `entries` is replaced; views reload on it.
    private(set) var version = 0
    private(set) var error: String?
    private(set) var back: [URL] = []
    private(set) var forward: [URL] = []
    /// Mirror of the view's selection (indexes into `entries`).
    var selection = IndexSet()

    private(set) var sortKey = SortKey.added
    private(set) var ascending = false { didSet { saveView() } }
    /// False from opening a folder until its first listing is in.
    private(set) var loaded = false
    /// How many entries there are before the kind and name filters.
    private(set) var total = 0
    var kind = Kind.all { didSet { rebuild() } }
    var filterText = "" { didSet { rebuild() } }
    var grouping = UserDefaults.standard.bool(forKey: FileSets.key) {
        didSet { rebuild() }
    }
    var showHidden = false { didSet { reload() } }
    var viewMode = ViewMode.grid { didSet { saveView() } }
    var tileSize = 200.0 { didSet { saveView() } }
    var showNames = true { didSet { saveView() } }
    var fit = false { didSet { saveView() } }
    /// Showing the Home Page instead of the folder; opening any folder
    /// leaves it. Nothing stays selected behind it, so the side preview
    /// is empty too.
    var home = false { didSet { if home { selection = [] } } }
    /// Bumped by ⌘I so the side preview scrolls to its info.
    var infoRequest = 0
    /// Bumped by Edit Description to focus the side panel's field.
    var descriptionRequest = 0
    /// The side preview's player, driven by J/K/L from the grid.
    @ObservationIgnored weak var playerView: AVPlayerView?

    @ObservationIgnored private var items: [FileItem] = []
    @ObservationIgnored private var watcher: FolderWatcher?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var settings: NSObjectProtocol?
    /// Set on navigation; the first listing then selects something so
    /// arrow keys have a starting point.
    @ObservationIgnored private var freshFolder = false

    /// View options as last used, for new tabs and the next launch. The
    /// kind and name filters aren't kept: they'd look like missing files.
    static let viewKey = "viewOptions"
    @ObservationIgnored private let store: UserDefaults

    init(folder: URL, store: UserDefaults = .standard) {
        self.folder = folder
        self.store = store
        restoreView()
        observer = NotificationCenter.default.addObserver(
            forName: .filesChanged, object: nil, queue: .main
        ) { [weak self] note in
            let urls = note.object as? [URL] ?? []
            MainActor.assumeIsolated { self?.filesChanged(urls) }
        }
        // Group File Sets is one setting for every window.
        settings = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                let on = UserDefaults.standard.bool(forKey: FileSets.key)
                if let self, on != self.grouping { self.grouping = on }
            }
        }
        go(to: folder, record: false)
    }

    private func restoreView() {
        guard let v = store.dictionary(forKey: Self.viewKey) else { return }
        sortKey = (v["sort"] as? Int).flatMap(SortKey.init) ?? .added
        ascending = v["ascending"] as? Bool ?? false
        viewMode = (v["mode"] as? Int).flatMap(ViewMode.init) ?? .grid
        tileSize = min(600, max(80, v["tile"] as? Double ?? 200))
        showNames = v["names"] as? Bool ?? true
        fit = v["fit"] as? Bool ?? false
    }

    private func saveView() {
        store.set(["sort": sortKey.rawValue, "ascending": ascending,
                   "mode": viewMode.rawValue, "tile": tileSize,
                   "names": showNames, "fit": fit], forKey: Self.viewKey)
    }

    /// Sorts by `key`; the current key again flips the direction, and
    /// `ascending` forces one.
    func sort(by key: SortKey, ascending: Bool? = nil) {
        let asc = ascending ?? (key == sortKey ? !self.ascending
            : key.ascendingFirst)
        guard key != sortKey || asc != self.ascending else { return }
        sortKey = key
        self.ascending = asc
        rebuild()
    }

    var selectedEntries: [Entry] {
        selection.filter { $0 < entries.count }.map { entries[$0] }
    }

    func go(to url: URL, record: Bool = true) {
        if record, url != folder {
            back.append(folder)
            forward.removeAll()
        }
        folder = url
        home = false
        items = []
        entries = []
        selection = []
        freshFolder = true
        loaded = false
        total = 0
        error = nil
        if !filterText.isEmpty { filterText = "" }
        version += 1
        watcher = FolderWatcher(url) { [weak self] in
            Task { @MainActor in self?.reload() }
        }
        reload()
    }

    func goBack() {
        guard let url = back.popLast() else { return }
        forward.append(folder)
        go(to: url, record: false)
    }

    func goForward() {
        guard let url = forward.popLast() else { return }
        back.append(folder)
        go(to: url, record: false)
    }

    func goUp() {
        let parent = folder.deletingLastPathComponent()
        guard parent != folder else { return }
        let child = folder
        go(to: parent)
        reload(select: [child])
    }

    /// Re-lists the folder, keeping the selection (or selecting
    /// `select`, or the item now at `index`).
    func reload(select: [URL]? = nil, index: Int? = nil) {
        let url = folder
        let hidden = showHidden
        task?.cancel()
        task = Task {
            do {
                let fresh = try await Listing.list(url, hidden: hidden)
                guard !Task.isCancelled, url == folder else { return }
                error = nil
                loaded = true
                if fresh == items, select == nil, index == nil { return }
                items = fresh
                rebuild(select: select, index: index)
            } catch {
                guard !Task.isCancelled, url == folder else { return }
                loaded = true
                self.error = error.localizedDescription
                items = []
                rebuild()
            }
        }
    }

    private func filesChanged(_ select: [URL]) {
        let mine = select.filter {
            $0.deletingLastPathComponent().standardizedFileURL.path
                == folder.standardizedFileURL.path
        }
        reload(select: mine.isEmpty ? nil : mine)
    }

    private func rebuild(select: [URL]? = nil, index: Int? = nil) {
        let keep = select.map(Set.init)
            ?? Set(selectedEntries.flatMap(\.urls))
        var list = grouping ? FileSets.group(items)
            : items.map { Entry(single: $0) }
        total = list.count
        list = list.filter { e in
            switch kind {
            case .all: true
            case .images:
                e.item.isFolder || e.members.contains(where: \.isImage)
            case .videos:
                e.item.isFolder || e.members.contains(where: \.isVideo)
            }
        }
        if !filterText.isEmpty {
            list = list.filter {
                $0.item.name.localizedStandardContains(filterText)
            }
        }
        entries = Self.sorted(list, by: sortKey, ascending: ascending)
        var sel = IndexSet(entries.indices.filter {
            entries[$0].urls.contains(where: keep.contains)
        })
        if let index, sel.isEmpty, !entries.isEmpty {
            sel = [min(index, entries.count - 1)]
        }
        if freshFolder, !home, !items.isEmpty {
            freshFolder = false
            if sel.isEmpty, !entries.isEmpty {
                sel = [entries.firstIndex { $0.item.isImage } ?? 0]
            }
        }
        selection = sel
        version += 1
    }

    static func sorted(_ list: [Entry], by key: SortKey, ascending: Bool)
        -> [Entry]
    {
        list.sorted { a, b in
            if a.item.isFolder != b.item.isFolder { return a.item.isFolder }
            let order: ComparisonResult
            switch key {
            case .name: order = .orderedSame
            case .date: order = compare(a.item.modified, b.item.modified)
            case .added: order = compare(a.item.added, b.item.added)
            case .size: order = compare(a.size, b.size)
            case .kind:
                order = (a.item.type?.localizedDescription ?? "")
                    .localizedStandardCompare(
                        b.item.type?.localizedDescription ?? "")
            }
            let o = order != .orderedSame ? order
                : a.item.name.localizedStandardCompare(b.item.name)
            return ascending ? o == .orderedAscending
                : o == .orderedDescending
        }
    }

    private static func compare<T: Comparable>(_ a: T, _ b: T)
        -> ComparisonResult
    {
        a < b ? .orderedAscending : a > b ? .orderedDescending
            : .orderedSame
    }
}

extension Notification.Name {
    /// Posted after Filer changes files; `object` is the URLs to select.
    static let filesChanged = Notification.Name("FilerFilesChanged")
}
