import AppKit
import Foundation
import Testing
@testable import Filer

private func item(_ name: String, folder: Bool = false) -> FileItem {
    FileItem(
        url: URL(fileURLWithPath: "/x/\(name)"), name: name,
        isFolder: folder, isPackage: false, size: 1,
        modified: Date(timeIntervalSince1970: 0), type: nil
    )
}

private func names(_ entries: [Entry]) -> [[String]] {
    entries.map { $0.members.map(\.name) }
}

@Test func rawAndJpegBecomeOneSetShowingTheJpeg() {
    let e = FileSets.group([item("IMG_1.CR3"), item("IMG_1.JPG")])
    #expect(e.count == 1)
    #expect(e[0].item.name == "IMG_1.JPG")
    #expect(e[0].badge == "RAW+JPG")
    #expect(e[0].members.count == 2)
}

@Test func livePhotoGroupsImageWithMov() {
    let e = FileSets.group([item("IMG_2.MOV"), item("IMG_2.HEIC")])
    #expect(e.count == 1)
    #expect(e[0].item.name == "IMG_2.HEIC")
    #expect(e[0].badge == "LIVE")
}

@Test func sidecarsJoinTheirSet() {
    let e = FileSets.group([
        item("DSC_3.ARW"), item("DSC_3.xmp"), item("other.jpg"),
    ])
    #expect(names(e).sorted { $0[0] < $1[0] } == [
        ["DSC_3.ARW", "DSC_3.xmp"], ["other.jpg"],
    ])
    let set = e.first { $0.members.count == 2 }!
    #expect(set.item.name == "DSC_3.ARW")
    #expect(set.badge == "+XMP")
}

@Test func videoWithSidecarsGroupsButTwoVideosDoNot() {
    let a = FileSets.group([item("DJI_1.MP4"), item("DJI_1.LRF")])
    #expect(a.count == 1)
    #expect(a[0].item.name == "DJI_1.MP4")
    let b = FileSets.group([item("clip.mov"), item("clip.mp4")])
    #expect(b.count == 2)
}

@Test func foldersAndLoneFilesAreNotGrouped() {
    let e = FileSets.group([
        item("IMG_1", folder: true), item("IMG_1.JPG"), item("notes.txt"),
    ])
    #expect(e.count == 3)
    #expect(e.allSatisfy { $0.members.count == 1 && $0.badge == nil })
}

@Test func groupURLsMatchesSetsForPasting() {
    let urls = ["/a/IMG_1.CR3", "/a/IMG_1.JPG", "/a/b.png", "/c/IMG_1.JPG"]
        .map { URL(fileURLWithPath: $0) }
    let groups = FileSets.groupURLs(urls)
    #expect(groups.map(\.count).sorted() == [1, 1, 2])
}

@Test func naturalSortPutsFoldersFirst() {
    let e = [item("img10.jpg"), item("img2.jpg"), item("Zed", folder: true),
             item("a.jpg")].map { Entry(single: $0) }
    let sorted = BrowserModel.sorted(e, by: .name, ascending: true)
    #expect(sorted.map(\.item.name) == ["Zed", "a.jpg", "img2.jpg",
                                         "img10.jpg"])
    let desc = BrowserModel.sorted(e, by: .name, ascending: false)
    #expect(desc.map(\.item.name) == ["Zed", "img10.jpg", "img2.jpg",
                                       "a.jpg"])
}

/// Settings nobody else reads, empty at first.
private func scratchStore() -> UserDefaults {
    let name = "filer-tests-view"
    let store = UserDefaults(suiteName: name)!
    store.removePersistentDomain(forName: name)
    return store
}

@MainActor private func until(_ ok: () -> Bool) async throws {
    for _ in 0..<200 where !ok() {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(ok())
}

@Test @MainActor func viewOptionsCarryOverToANewTab() throws {
    let dir = try tempDir(), store = scratchStore()
    defer {
        try? FileManager.default.removeItem(at: dir)
        _ = scratchStore()
    }
    let a = BrowserModel(folder: dir, store: store)
    a.tileSize = 320
    a.viewMode = .list
    a.fit = true
    a.showNames = false
    a.sort(by: .name)
    a.kind = .videos
    let b = BrowserModel(folder: dir, store: store)
    #expect(b.tileSize == 320 && b.viewMode == .list)
    #expect(b.fit && !b.showNames)
    #expect(b.sortKey == .name && b.ascending)
    // A forgotten filter would look like missing files.
    #expect(b.kind == .all)
}

@Test @MainActor func openingAFolderClearsTheFilterAndCountsAsLoaded()
    async throws
{
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let sub = dir.appendingPathComponent("sub")
    try FileManager.default.createDirectory(
        at: sub, withIntermediateDirectories: false)
    try Data().write(to: dir.appendingPathComponent("a.jpg"))
    let model = BrowserModel(folder: dir, store: scratchStore())
    #expect(!model.loaded)
    try await until { model.loaded }
    model.filterText = "nothing"
    #expect(model.entries.isEmpty && model.total == 2)
    model.go(to: sub)
    #expect(model.filterText.isEmpty && !model.loaded)
    try await until { model.loaded }
    #expect(model.total == 0 && model.error == nil)
    model.go(to: dir.appendingPathComponent("missing"))
    try await until { model.loaded }
    #expect(model.error != nil)
}

@Test @MainActor func sortDefaultsToNewestAddedAndPicksANaturalDirection()
    async throws
{
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let model = BrowserModel(folder: dir, store: scratchStore())
    #expect(model.sortKey == .added && !model.ascending)
    model.sort(by: .name)
    #expect(model.sortKey == .name && model.ascending)
    model.sort(by: .name)
    #expect(!model.ascending)
    model.sort(by: .size)
    #expect(model.sortKey == .size && !model.ascending)

    var old = item("old.jpg"), new = item("new.jpg")
    old.added = Date(timeIntervalSince1970: 1)
    new.added = Date(timeIntervalSince1970: 2)
    let e = [old, new, item("Dir", folder: true)].map { Entry(single: $0) }
    #expect(BrowserModel.sorted(e, by: .added, ascending: false)
        .map(\.item.name) == ["Dir", "new.jpg", "old.jpg"])
}

@Test func listingReadsAFolderOffMain() async throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    try Data("x".utf8).write(to: dir.appendingPathComponent("a.txt"))
    try Data().write(to: dir.appendingPathComponent(".hidden"))
    try FileManager.default.createDirectory(
        at: dir.appendingPathComponent("sub"),
        withIntermediateDirectories: false)
    let shown = try await Listing.list(dir, hidden: false)
    #expect(shown.map(\.name).sorted() == ["a.txt", "sub"])
    #expect(shown.first { $0.name == "sub" }?.isFolder == true)
    #expect(shown.first { $0.name == "a.txt" }?.size == 1)
    let all = try await Listing.list(dir, hidden: true)
    #expect(all.count == 3)
}

@Test func folderWatcherSeesANewFileInUnderOneSecond() async throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let start = Date()
    let seen: Void? = await withCheckedContinuation { cont in
        let once = Once()
        let watcher = FolderWatcher(dir) { if once.first() { cont.resume() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
            try? Data().write(to: dir.appendingPathComponent("new.jpg"))
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
            if once.first() { cont.resume() }
            withExtendedLifetime(watcher) {}
        }
    }
    #expect(seen != nil)
    #expect(Date().timeIntervalSince(start) < 1.2) // 0.2 s write delay
}

@Test func fillWidthGridHasNoRaggedGap() {
    for width in stride(from: 300.0, through: 2000, by: 37) {
        for tile in [80.0, 200, 333, 600] {
            let g = gridGeometry(width: width, tile: tile, gap: 4)
            let used = Double(g.columns) * g.side
                + Double(g.columns - 1) * 4
            #expect(abs(used - width) < 0.01)
            #expect(g.columns >= 1)
            if width >= tile { #expect(g.side >= tile - 0.01) }
        }
    }
    #expect(gridGeometry(width: 1000, tile: 200, gap: 4).columns == 4)
    #expect(gridGeometry(width: 1016, tile: 200, gap: 4).columns == 5)
}

/// Resumes a continuation exactly once across threads.
nonisolated final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func first() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

nonisolated func tempDir() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("filer-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(
        at: url, withIntermediateDirectories: true)
    return url.resolvingSymlinksInPath()
}

@Test @MainActor func folderTilesShowUpToFourPhotosInsideAFolder() throws {
    func solid(_ r: Double, _ g: Double, _ b: Double) -> CGImage {
        let c = CGContext(data: nil, width: 40, height: 30,
                          bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast
                              .rawValue)!
        c.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        return c.makeImage()!
    }
    let photos = [solid(1, 0, 0), solid(0, 1, 0), solid(0, 0, 1),
                  solid(1, 1, 0), solid(0, 0, 0)]
    let img = try #require(Thumbnails.folderMosaic(photos, px: 256))
    #expect(img.width == 256 && img.height == 256)
    #expect(Thumbnails.folderMosaic([], px: 256) == nil)
    // 2×2: red top-left, green top-right, blue bottom-left, yellow
    // bottom-right; the fifth photo is left out.
    let rep = NSBitmapImageRep(cgImage: img)
    func at(_ x: Int, _ y: Int) -> [Int] {
        let c = rep.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
        // Rounded to on/off: colour matching shifts channels a little.
        return [c.redComponent, c.greenComponent, c.blueComponent]
            .map { $0 > 0.5 ? 255 : 0 }
    }
    #expect(at(85, 115) == [255, 0, 0])
    #expect(at(170, 115) == [0, 255, 0])
    #expect(at(85, 175) == [0, 0, 255])
    #expect(at(170, 175) == [255, 255, 0])
    try rep.representation(using: .png, properties: [:])!.write(
        to: FileManager.default.temporaryDirectory
            .appendingPathComponent("filer-mosaic.png"))
}

@Test func terminalOpensAtFoldersAndTheFoldersHoldingFiles() {
    let here = URL(fileURLWithPath: "/here")
    #expect(Terminal.folders(for: [], in: here) == [here])
    let picked = [item("a.jpg"), item("Keepers", folder: true), item("b.jpg")]
    #expect(Terminal.folders(for: picked, in: here).map(\.path)
            == ["/x", "/x/Keepers"])
}
