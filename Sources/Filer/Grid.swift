import AVFoundation
import AppKit
import QuickLookThumbnailing

/// Columns = ⌊(W+g)/(t+g)⌋; tiles stretch so each row fills `width`.
nonisolated func gridGeometry(width: Double, tile: Double, gap: Double)
    -> (columns: Int, side: Double)
{
    let cols = max(1, Int((width + gap) / (tile + gap)))
    return (cols, (width - gap * Double(cols - 1)) / Double(cols))
}

/// Runs `read`, then `apply`, and again whenever an observed property
/// that `read` touched changes. Reads inside `apply` are not tracked.
/// Stops once `read` touches nothing (its owner is gone).
func track(_ read: @escaping @MainActor @Sendable () -> Void,
           then apply: @escaping @MainActor @Sendable () -> Void = {})
{
    withObservationTracking(read) {
        Task { @MainActor in track(read, then: apply) }
    }
    apply()
}

/// Square fill-width tiles with 4 pt gaps.
final class FillLayout: NSCollectionViewFlowLayout {
    var tile = 200.0
    var labelHeight = 20.0
    static let gap = 4.0

    override func prepare() {
        let width = Double(collectionView?.enclosingScrollView?
            .contentSize.width ?? 800) - 2 * Self.gap
        // A hair under the exact side so float rounding never wraps a row.
        let side = gridGeometry(width: width, tile: tile, gap: Self.gap)
            .side - 0.001
        itemSize = NSSize(width: side, height: side + labelHeight)
        minimumInteritemSpacing = Self.gap
        minimumLineSpacing = Self.gap
        sectionInset = NSEdgeInsets(top: Self.gap, left: Self.gap,
                                    bottom: Self.gap, right: Self.gap)
        super.prepare()
    }

    override func shouldInvalidateLayout(forBoundsChange b: NSRect) -> Bool {
        b.width != collectionView?.bounds.width
    }

    /// Drops land in a folder, not between tiles: no gap indicator.
    override func layoutAttributesForInterItemGap(before ip: IndexPath)
        -> NSCollectionViewLayoutAttributes?
    {
        nil
    }
}

/// Quick Look thumbnails in 256…2048 px buckets.
final class Thumbnails {
    static let shared = Thumbnails()
    static let buckets = [256, 512, 1024, 2048]

    // ponytail: in-memory only, capped by bytes; add a disk cache if a
    // cold 5,000-photo folder proves Quick Look's own cache too slow.
    private let cache = NSCache<NSString, CGImage>()
    private var covers: [URL: [URL]] = [:]
    private var durations: [URL: String] = [:]

    init() { cache.totalCostLimit = 256 << 20 }

    static func bucket(_ px: Double) -> Int {
        buckets.first { Double($0) >= px } ?? 2048
    }

    private func key(_ url: URL, _ date: Date, _ b: Int) -> NSString {
        "\(url.path)|\(date.timeIntervalSince1970)|\(b)" as NSString
    }

    /// The exact bucket if cached, else the closest other one.
    func cached(_ item: FileItem, bucket: Int) -> (CGImage, Int)? {
        let order = [bucket] + Self.buckets.filter { $0 > bucket }
            + Self.buckets.filter { $0 < bucket }.reversed()
        for b in order {
            if let img = cache.object(forKey: key(item.url, item.modified, b))
            {
                return (img, b)
            }
        }
        return nil
    }

    @discardableResult
    func load(_ item: FileItem, bucket: Int,
              done: @escaping @MainActor (CGImage?) -> Void)
        -> QLThumbnailGenerator.Request
    {
        let size = CGSize(width: bucket, height: bucket)
        let req = QLThumbnailGenerator.Request(
            fileAt: item.url, size: size, scale: 1,
            representationTypes: .all)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: req) {
            rep, _ in
            let img = rep?.cgImage
            Task { @MainActor in
                if let img {
                    let k = self.key(item.url, item.modified, bucket)
                    self.cache.setObject(img, forKey: k,
                                         cost: img.bytesPerRow * img.height)
                }
                done(img)
            }
        }
        return req
    }

    func cancel(_ req: QLThumbnailGenerator.Request?) {
        if let req { QLThumbnailGenerator.shared.cancel(req) }
    }

    /// Up to four of a folder's images and videos (by name), drawn
    /// inside a folder shape on its tile.
    // ponytail: cached for the session; key by folder mtime if stale
    // covers after adding photos ever matter.
    func covers(of folder: URL) async -> [URL] {
        if let hit = covers[folder] { return hit }
        // Peeking inside these would raise a privacy prompt per folder.
        let home = FileManager.default.homeDirectoryForCurrentUser
        let guarded = ["Desktop", "Documents", "Downloads", "Library"]
            .map { home.appendingPathComponent($0).path }
        if guarded.contains(folder.path) { return [] }
        let found = await Self.findCovers(folder)
        covers[folder] = found
        return found
    }

    @concurrent private static func findCovers(_ folder: URL) async -> [URL] {
        let items = (try? await Listing.list(folder, hidden: false)) ?? []
        return Array(items.filter { $0.isImage || $0.isVideo }
            .sorted { $0.name.localizedStandardCompare($1.name)
                == .orderedAscending }
            .prefix(4).map(\.url))
    }

    /// The folder tile: its covers' thumbnails inside a folder icon.
    func mosaic(of folder: URL, covers: [URL], px: Int) async -> CGImage? {
        let k = "mosaic|\(folder.path)|\(px)" as NSString
        if let hit = cache.object(forKey: k) { return hit }
        var photos: [CGImage] = []
        for url in covers {
            let req = QLThumbnailGenerator.Request(
                fileAt: url, size: CGSize(width: px / 2, height: px / 2),
                scale: 1, representationTypes: .thumbnail)
            if let img = try? await QLThumbnailGenerator.shared
                .generateBestRepresentation(for: req).cgImage
            {
                photos.append(img)
            }
        }
        guard let img = Self.folderMosaic(photos, px: px) else { return nil }
        cache.setObject(img, forKey: k, cost: img.bytesPerRow * img.height)
        return img
    }

    /// A folder icon with up to four photos laid out on its front:
    /// one fills it, two sit side by side, three or four make a 2×2 grid.
    static func folderMosaic(_ photos: [CGImage], px: Int) -> CGImage? {
        let n = Double(px)
        guard !photos.isEmpty, let ctx = CGContext(
            data: nil, width: px, height: px, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let full = CGRect(x: 0, y: 0, width: n, height: n)
        var r = full
        if let folder = NSWorkspace.shared.icon(for: .folder)
            .cgImage(forProposedRect: &r, context: nil, hints: nil)
        {
            ctx.draw(folder, in: full)
        }
        // The front panel of the macOS folder icon, in its square canvas.
        let front = CGRect(x: n * 0.14, y: n * 0.2, width: n * 0.72,
                           height: n * 0.45)
        let shown = Array(photos.prefix(4))
        let cols = shown.count == 1 ? 1 : 2
        let rows = shown.count <= 2 ? 1 : 2
        let gap = n * 0.02
        let w = (front.width - gap * Double(cols - 1)) / Double(cols)
        let h = (front.height - gap * Double(rows - 1)) / Double(rows)
        for (i, photo) in shown.enumerated() {
            let col = i % cols, row = rows - 1 - i / cols
            let cell = CGRect(x: front.minX + Double(col) * (w + gap),
                              y: front.minY + Double(row) * (h + gap),
                              width: w, height: h)
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: cell, cornerWidth: n * 0.025,
                               cornerHeight: n * 0.025, transform: nil))
            ctx.clip()
            // Aspect fill.
            let s = max(cell.width / Double(photo.width),
                        cell.height / Double(photo.height))
            let size = CGSize(width: Double(photo.width) * s,
                              height: Double(photo.height) * s)
            ctx.interpolationQuality = .high
            ctx.draw(photo, in: CGRect(
                x: cell.midX - size.width / 2, y: cell.midY - size.height / 2,
                width: size.width, height: size.height))
            ctx.restoreGState()
        }
        return ctx.makeImage()
    }

    func duration(of url: URL) async -> String? {
        if let hit = durations[url] { return hit }
        guard let secs = await Self.seconds(url) else { return nil }
        let s = Int(secs.rounded())
        let text = s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
        durations[url] = text
        return text
    }

    @concurrent private static func seconds(_ url: URL) async -> Double? {
        let d = try? await AVURLAsset(url: url).load(.duration)
        return d.map(\.seconds).flatMap { $0.isFinite ? $0 : nil }
    }
}

/// Tile: square thumbnail layer, badges, one-line name underneath.
final class TileItem: NSCollectionViewItem {
    let thumb = NSView()
    let name = NSTextField(labelWithString: "")
    let badge = TileItem.pill()
    let duration = TileItem.pill()
    private var request: QLThumbnailGenerator.Request?
    private var shown: URL?
    private var bucket = 0
    private var side = 200.0
    var labelHeight = 20.0

    private static func pill() -> NSTextField {
        let f = NSTextField(labelWithString: "")
        f.font = .systemFont(ofSize: 10, weight: .semibold)
        f.textColor = .white
        f.drawsBackground = true
        f.backgroundColor = .black.withAlphaComponent(0.55)
        f.wantsLayer = true
        f.layer?.cornerRadius = 4
        f.isHidden = true
        return f
    }

    /// A file set's badge: a stack symbol, then "RAW+JPG", "LIVE"….
    private static func setBadge(_ text: String) -> NSAttributedString {
        let out = NSMutableAttributedString(string: " ")
        let look = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
            .applying(.init(paletteColors: [.white]))
        if let stack = NSImage(systemSymbolName: "square.stack.fill",
                               accessibilityDescription: "File set")?
            .withSymbolConfiguration(look)
        {
            let icon = NSTextAttachment()
            icon.image = stack
            out.append(NSAttributedString(attachment: icon))
        }
        out.append(NSAttributedString(string: " \(text) "))
        out.addAttributes([
            .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: NSColor.white,
        ], range: NSRange(location: 0, length: out.length))
        return out
    }

    override func loadView() {
        let v = TileView()
        v.item = self
        thumb.wantsLayer = true
        thumb.layer?.cornerRadius = 8
        thumb.layer?.cornerCurve = .continuous
        thumb.layer?.masksToBounds = true
        thumb.layer?.contentsGravity = .resizeAspectFill
        thumb.layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
        name.alignment = .center
        name.lineBreakMode = .byTruncatingMiddle
        name.font = .systemFont(ofSize: 11)
        name.wantsLayer = true
        name.layer?.cornerRadius = 4
        name.cell?.truncatesLastVisibleLine = true
        for sub in [thumb, name, badge, duration] { v.addSubview(sub) }
        view = v
    }

    override var isSelected: Bool { didSet { paintSelection() } }

    private func paintSelection() {
        thumb.layer?.borderWidth = isSelected ? 3 : 0
        thumb.layer?.borderColor = NSColor.controlAccentColor.cgColor
        name.drawsBackground = isSelected && !name.isEditable
        name.backgroundColor = .controlAccentColor
        name.textColor = isSelected && !name.isEditable ? .white : .labelColor
    }

    func configure(_ entry: Entry, side: Double, fit: Bool, cut: Bool,
                   names: Bool)
    {
        self.side = side
        labelHeight = names ? 20 : 0
        name.isHidden = !names
        if !name.isEditable { name.stringValue = entry.item.name }
        badge.attributedStringValue = entry.badge.map(Self.setBadge)
            ?? NSAttributedString()
        badge.isHidden = entry.badge == nil
        thumb.layer?.contentsGravity = fit ? .resizeAspect : .resizeAspectFill
        Blur.apply(thumb, media: Blur.applies(to: entry.item))
        view.alphaValue = cut ? 0.5 : 1
        paintSelection()
        if shown != entry.id {
            shown = entry.id
            bucket = 0
            thumb.layer?.contents = nil
            duration.isHidden = true
            if entry.item.isVideo { loadDuration(entry.item.url) }
        }
        loadThumbnail(entry)
        view.needsLayout = true
    }

    private func loadDuration(_ url: URL) {
        Task {
            let text = await Thumbnails.shared.duration(of: url)
            guard shown == url, let text else { return }
            duration.stringValue = " \(text) "
            duration.isHidden = false
            view.needsLayout = true
        }
    }

    /// Shows the best cached bucket at once, then loads the right one.
    func loadThumbnail(_ entry: Entry) {
        let scale = view.window?.backingScaleFactor ?? 2
        let want = Thumbnails.bucket(side * scale)
        guard want > bucket else { return }
        let thumbs = Thumbnails.shared
        if entry.item.isFolder {
            Task {
                let urls = await thumbs.covers(of: entry.item.url)
                guard shown == entry.id else { return }
                guard !urls.isEmpty, let img = await thumbs.mosaic(
                    of: entry.item.url, covers: urls, px: want)
                else { return fetch(entry.item, want: want, id: entry.id) }
                guard shown == entry.id else { return }
                // Photos inside: blurred like the photos themselves.
                Blur.apply(thumb, media: true)
                thumb.layer?.contents = img
                bucket = want
            }
        } else {
            fetch(entry.item, want: want, id: entry.id)
        }
    }

    private func fetch(_ item: FileItem, want: Int, id: URL) {
        // `item` is a folder's cover photo or video, so a folder of
        // images blurs too.
        Blur.apply(thumb, media: Blur.applies(to: item))
        if let (img, b) = Thumbnails.shared.cached(item, bucket: want) {
            thumb.layer?.contents = img
            bucket = b
            if b >= want { return }
        }
        Thumbnails.shared.cancel(request)
        request = Thumbnails.shared.load(item, bucket: want) { [weak self] in
            guard let self, self.shown == id, let img = $0 else { return }
            self.thumb.layer?.contents = img
            self.bucket = want
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        Thumbnails.shared.cancel(request)
        request = nil
        shown = nil
        name.isEditable = false
    }

    /// Inline rename with the base name selected.
    func beginRename(delegate: NSTextFieldDelegate) {
        name.isEditable = true
        name.isSelectable = true
        name.drawsBackground = true
        name.backgroundColor = .textBackgroundColor
        name.textColor = .textColor
        name.delegate = delegate
        view.window?.makeFirstResponder(name)
        let base = (name.stringValue as NSString).deletingPathExtension
        name.currentEditor()?.selectedRange = NSRange(
            location: 0, length: (base as NSString).length)
    }

    func endRename() {
        name.isEditable = false
        name.isSelectable = false
        paintSelection()
    }
}

/// Manual layout for a tile (flipped: thumbnail on top).
/// View › Blur Images: blurs image and video files (thumbnails, preview,
/// player); folders and other files stay sharp. AppKit views opt in by
/// carrying `Blur.id`; SwiftUI ones read the "blurImages" default.
enum Blur {
    static let key = "blurImages"
    /// Settings: start every launch with blur on.
    static let onLaunchKey = "blurOnLaunch"
    static let id = NSUserInterfaceItemIdentifier("blurrable")
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }
    private static var applied = false

    static func applies(to item: FileItem) -> Bool {
        item.isImage || item.isVideo
    }

    static func apply(_ v: NSView, radius: Double = 18, media: Bool = true) {
        v.identifier = media ? id : nil
        v.layerUsesCoreImageFilters = true
        v.contentFilters = isOn && media ? [CIFilter(name: "CIGaussianBlur",
            parameters: [kCIInputRadiusKey: radius])!] : []
    }

    /// Re-applies to every open window when the setting changes.
    static func refresh() {
        guard isOn != applied else { return }
        applied = isOn
        func walk(_ v: NSView) {
            if v.identifier == id { apply(v) }
            v.subviews.forEach(walk)
        }
        NSApp.windows.compactMap(\.contentView).forEach(walk)
    }
}

final class TileView: NSView {
    weak var item: TileItem?
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        guard let item else { return }
        let w = bounds.width
        let side = w
        item.thumb.frame = NSRect(x: 0, y: 0, width: w, height: side)
        item.name.frame = NSRect(x: 2, y: side + 2, width: w - 4,
                                 height: item.labelHeight - 4)
        for (pill, top) in [(item.badge, true), (item.duration, false)] {
            pill.sizeToFit()
            let s = pill.frame.size
            pill.frame.origin = top ? NSPoint(x: 6, y: 6)
                : NSPoint(x: w - s.width - 6, y: side - s.height - 6)
        }
    }
}

/// The grid: unmodified keys, double-click, pinch, context menu.
final class GridView: NSCollectionView {
    var onKey: ((NSEvent) -> Bool)?
    var onOpen: ((Int) -> Void)?
    var onSelect: (() -> Void)?
    var onPinch: ((Double) -> Void)?
    var contextMenu: (() -> NSMenu)?

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) == true { return }
        super.keyDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if event.clickCount == 2,
           let ip = indexPathForItem(at: convert(event.locationInWindow,
                                                 from: nil))
        {
            onOpen?(ip.item)
        }
    }

    override func magnify(with event: NSEvent) {
        onPinch?(Double(event.magnification))
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        if let ip = indexPathForItem(at: p), !selectionIndexPaths.contains(ip)
        {
            selectionIndexPaths = [ip]
            onSelect?()
        }
        return contextMenu?()
    }
}
