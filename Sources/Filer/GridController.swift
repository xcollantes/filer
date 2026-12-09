import AppKit
import QuickLookThumbnailing

/// What `ContentController` needs from the grid and the list.
protocol BrowserView: AnyObject {
    /// The view that must be first responder for file commands.
    var focusView: NSView { get }
    var scrollView: NSScrollView { get }
    func reload()
    func beginRename()
    func refreshCut()
}

/// Data source, delegate, drag & drop and inline rename for the grid.
final class GridController: NSObject, BrowserView, NSCollectionViewDataSource,
    NSCollectionViewDelegate, NSCollectionViewPrefetching,
    NSTextFieldDelegate
{
    static let tileID = NSUserInterfaceItemIdentifier("tile")
    let grid = GridView()
    let scrollView = NSScrollView()
    let layout = FillLayout()
    unowned let content: ContentController
    private var shown: [Entry] = []
    private var cut: Set<URL> = []
    private var renaming: URL?
    private var renameCancelled = false
    private var reloadPending = false
    private var prefetch: [IndexPath: QLThumbnailGenerator.Request] = [:]
    private var model: BrowserModel { content.model }
    var focusView: NSView { grid }

    init(content: ContentController) {
        self.content = content
        super.init()
        grid.collectionViewLayout = layout
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.backgroundColors = [.clear]
        grid.register(TileItem.self, forItemWithIdentifier: Self.tileID)
        grid.dataSource = self
        grid.delegate = self
        grid.prefetchDataSource = self
        grid.registerForDraggedTypes([.fileURL])
        grid.setDraggingSourceOperationMask(.every, forLocal: true)
        grid.setDraggingSourceOperationMask(.every, forLocal: false)
        grid.onKey = { [unowned content] in content.handleKey($0) }
        grid.onOpen = { [unowned self] i in
            if i < shown.count {
                content.open([shown[i]],
                             newTab: NSApp.currentEvent?.modifierFlags
                                 .contains(.command) == true)
            }
        }
        grid.onSelect = { [unowned self] in selectionDidChange() }
        grid.onPinch = { [unowned self] m in
            model.tileSize = min(600, max(80, model.tileSize * (1 + m)))
        }
        grid.contextMenu = { [unowned content] in content.contextMenu() }
        scrollView.documentView = grid
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.automaticallyAdjustsContentInsets = true
        track({ [weak self] in
            guard let self else { return }
            _ = (model.tileSize, model.showNames, model.fit)
        }, then: { [weak self] in self?.layoutChanged() })
    }

    private func layoutChanged() {
        layout.tile = model.tileSize
        layout.labelHeight = model.showNames ? 20 : 0
        layout.invalidateLayout()
        DispatchQueue.main.async { [weak self] in self?.refreshVisible() }
    }

    private func refreshVisible() {
        grid.layoutSubtreeIfNeeded()
        for ip in grid.indexPathsForVisibleItems() where ip.item < shown.count {
            (grid.item(at: ip) as? TileItem)?.configure(
                shown[ip.item], side: Double(layout.itemSize.width),
                fit: model.fit, cut: cut.contains(shown[ip.item].id),
                names: model.showNames)
        }
    }

    func reload() {
        if renaming != nil { reloadPending = true; return }
        let before = grid.selectionIndexPaths.map(\.item)
        shown = model.entries
        cut = Clip.cutURLs
        grid.reloadData()
        let sel = Set(model.selection.map { IndexPath(item: $0, section: 0) })
        grid.selectionIndexPaths = sel
        if let first = model.selection.first,
           Set(before) != Set(model.selection)
        {
            grid.scrollToItems(at: [IndexPath(item: first, section: 0)],
                               scrollPosition: .nearestHorizontalEdge)
        }
    }

    func refreshCut() {
        cut = Clip.cutURLs
        refreshVisible()
    }

    private func selectionDidChange() {
        content.selectionChanged(IndexSet(grid.selectionIndexPaths.map(\.item)))
    }

    // MARK: Data source

    func collectionView(_ cv: NSCollectionView,
                        numberOfItemsInSection section: Int) -> Int
    {
        shown.count
    }

    func collectionView(_ cv: NSCollectionView,
                        itemForRepresentedObjectAt ip: IndexPath)
        -> NSCollectionViewItem
    {
        let item = cv.makeItem(withIdentifier: Self.tileID, for: ip)
        (item as? TileItem)?.configure(
            shown[ip.item], side: Double(layout.itemSize.width),
            fit: model.fit, cut: cut.contains(shown[ip.item].id),
            names: model.showNames)
        return item
    }

    func collectionView(_ cv: NSCollectionView,
                        didSelectItemsAt ips: Set<IndexPath>)
    {
        selectionDidChange()
    }

    func collectionView(_ cv: NSCollectionView,
                        didDeselectItemsAt ips: Set<IndexPath>)
    {
        selectionDidChange()
    }

    // MARK: Prefetching

    func collectionView(_ cv: NSCollectionView,
                        prefetchItemsAt ips: [IndexPath])
    {
        let scale = grid.window?.backingScaleFactor ?? 2
        let b = Thumbnails.bucket(Double(layout.itemSize.width * scale))
        for ip in ips where ip.item < shown.count {
            let item = shown[ip.item].item
            if item.isFolder || prefetch[ip] != nil
                || Thumbnails.shared.cached(item, bucket: b)?.1 == b
            {
                continue
            }
            prefetch[ip] = Thumbnails.shared.load(item, bucket: b) { _ in }
        }
    }

    func collectionView(_ cv: NSCollectionView,
                        cancelPrefetchingForItemsAt ips: [IndexPath])
    {
        for ip in ips {
            Thumbnails.shared.cancel(prefetch.removeValue(forKey: ip))
        }
    }

    // MARK: Drag & drop

    func collectionView(_ cv: NSCollectionView,
                        canDragItemsAt ips: Set<IndexPath>,
                        with event: NSEvent) -> Bool
    {
        renaming == nil
    }

    func collectionView(_ cv: NSCollectionView,
                        pasteboardWriterForItemAt ip: IndexPath)
        -> (any NSPasteboardWriting)?
    {
        DragOut.writer(for: shown[ip.item])
    }

    func collectionView(_ cv: NSCollectionView,
                        draggingSession session: NSDraggingSession,
                        willBeginAt point: NSPoint,
                        forItemsAt ips: Set<IndexPath>)
    {
        // The rest of each set rides along with the displayed file.
        let extra = ips.flatMap { DragOut.extras(for: shown[$0.item]) }
        if !extra.isEmpty {
            session.draggingPasteboard.writeObjects(extra.map { $0 as NSURL })
        }
    }

    private func dropTarget(_ ip: IndexPath,
                            _ op: NSCollectionView.DropOperation) -> URL
    {
        if op == .on, ip.item < shown.count, shown[ip.item].item.isFolder {
            return shown[ip.item].item.url
        }
        return model.folder
    }

    func collectionView(
        _ cv: NSCollectionView, validateDrop info: any NSDraggingInfo,
        proposedIndexPath ip: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
        dropOperation op: UnsafeMutablePointer<NSCollectionView.DropOperation>
    ) -> NSDragOperation {
        let urls = Clip.fileURLs(info.draggingPasteboard)
        let path = ip.pointee as IndexPath
        var dest = dropTarget(path, op.pointee)
        if dest == model.folder { op.pointee = .before }
        var result = DropRules.operation(urls, into: dest)
        if result == nil, dest != model.folder {
            dest = model.folder
            op.pointee = .before
            result = DropRules.operation(urls, into: dest)
        }
        switch result {
        case .copy: return .copy
        case .move: return .move
        case nil: return []
        }
    }

    func collectionView(_ cv: NSCollectionView,
                        acceptDrop info: any NSDraggingInfo,
                        indexPath ip: IndexPath,
                        dropOperation op: NSCollectionView.DropOperation)
        -> Bool
    {
        let urls = Clip.fileURLs(info.draggingPasteboard)
        let dest = dropTarget(ip, op)
        return DropRules.perform(urls, into: dest)
            || DropRules.perform(urls, into: model.folder)
    }

    // MARK: Inline rename

    func beginRename() {
        guard model.selection.count == 1, let i = model.selection.first,
              i < shown.count else { return }
        let ip = IndexPath(item: i, section: 0)
        grid.scrollToItems(at: [ip], scrollPosition: .nearestHorizontalEdge)
        grid.layoutSubtreeIfNeeded()
        guard let item = grid.item(at: ip) as? TileItem else { return }
        renaming = shown[i].id
        renameCancelled = false
        item.beginRename(delegate: self)
    }

    func control(_ control: NSControl, textView: NSTextView,
                 doCommandBy sel: Selector) -> Bool
    {
        guard sel == #selector(NSResponder.cancelOperation(_:)) else {
            return false
        }
        renameCancelled = true
        grid.window?.makeFirstResponder(grid)
        return true
    }

    func controlTextDidEndEditing(_ note: Notification) {
        guard let field = note.object as? NSTextField, let id = renaming
        else { return }
        renaming = nil
        (field.superview as? TileView)?.item?.endRename()
        if renameCancelled {
            field.stringValue = id.lastPathComponent
        } else {
            content.rename(id, to: field.stringValue)
        }
        if grid.window?.firstResponder !== grid {
            grid.window?.makeFirstResponder(grid)
        }
        if reloadPending {
            reloadPending = false
            reload()
        }
    }
}
