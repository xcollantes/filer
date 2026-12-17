import AppKit

/// List view rows: Entry boxed so NSOutlineView gets stable objects.
final class Row: NSObject {
    let entry: Entry
    init(_ entry: Entry) { self.entry = entry }
}

/// Keys and double-click for the list (type-to-select is built in).
final class ListView: NSOutlineView {
    var onKey: ((NSEvent) -> Bool)?
    var contextMenu: (() -> NSMenu)?

    override func keyDown(with event: NSEvent) {
        if onKey?(event) == true { return }
        super.keyDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        if row >= 0, !selectedRowIndexes.contains(row) {
            selectRowIndexes([row], byExtendingSelection: false)
        }
        return contextMenu?()
    }
}

/// NSOutlineView list: name + thumbnail, date, size, kind; sortable.
final class ListController: NSObject, BrowserView, NSOutlineViewDataSource,
    NSOutlineViewDelegate, NSTextFieldDelegate
{
    let table = ListView()
    let scrollView = NSScrollView()
    unowned let content: ContentController
    private var rows: [Row] = []
    private var cut: Set<URL> = []
    private var renaming: URL?
    private var renameCancelled = false
    private var syncing = false
    private var model: BrowserModel { content.model }
    var focusView: NSView { table }

    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()

    init(content: ContentController) {
        self.content = content
        super.init()
        let cols: [(String, String, CGFloat, SortKey)] = [
            ("name", "Name", 320, .name), ("added", "Date Added", 170, .added),
            ("date", "Date Modified", 170, .date),
            ("size", "Size", 80, .size), ("kind", "Kind", 140, .kind),
        ]
        for (id, title, width, key) in cols {
            let c = NSTableColumn(identifier: .init(id))
            c.title = title
            c.width = width
            c.sortDescriptorPrototype = NSSortDescriptor(
                key: "\(key.rawValue)", ascending: true)
            table.addTableColumn(c)
        }
        table.outlineTableColumn = table.tableColumns[0]
        table.indentationPerLevel = 0
        table.style = .fullWidth
        table.allowsMultipleSelection = true
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 22
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClicked)
        table.registerForDraggedTypes([.fileURL])
        table.setDraggingSourceOperationMask(.every, forLocal: true)
        table.setDraggingSourceOperationMask(.every, forLocal: false)
        table.onKey = { [unowned content] in content.handleKey($0) }
        table.contextMenu = { [unowned content] in content.contextMenu() }
        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
    }

    @objc private func doubleClicked() {
        let r = table.clickedRow
        if r >= 0, r < rows.count {
            content.open([rows[r].entry],
                         newTab: NSApp.currentEvent?.modifierFlags
                             .contains(.command) == true)
        }
    }

    func reload() {
        if renaming != nil { return }
        rows = model.entries.map(Row.init)
        cut = Clip.cutURLs
        syncing = true
        table.reloadData()
        table.selectRowIndexes(model.selection, byExtendingSelection: false)
        // The header shows the sort, however it was picked.
        let sort = [NSSortDescriptor(key: "\(model.sortKey.rawValue)",
                                     ascending: model.ascending)]
        if table.sortDescriptors != sort { table.sortDescriptors = sort }
        syncing = false
        if let first = model.selection.first { table.scrollRowToVisible(first) }
    }

    func refreshCut() {
        cut = Clip.cutURLs
        table.reloadData()
        table.selectRowIndexes(model.selection, byExtendingSelection: false)
    }

    // MARK: Data source

    func outlineView(_ ov: NSOutlineView, numberOfChildrenOfItem item: Any?)
        -> Int
    {
        item == nil ? rows.count : 0
    }

    func outlineView(_ ov: NSOutlineView, child index: Int,
                     ofItem item: Any?) -> Any
    {
        rows[index]
    }

    func outlineView(_ ov: NSOutlineView, isItemExpandable item: Any) -> Bool {
        false
    }

    func outlineView(_ ov: NSOutlineView,
                     sortDescriptorsDidChange old: [NSSortDescriptor])
    {
        guard !syncing, let d = ov.sortDescriptors.first,
              let raw = Int(d.key ?? ""), let key = SortKey(rawValue: raw)
        else { return }
        model.sort(by: key, ascending: d.ascending)
    }

    func outlineView(_ ov: NSOutlineView,
                     typeSelectStringFor col: NSTableColumn?, item: Any)
        -> String?
    {
        (item as? Row)?.entry.item.name
    }

    func outlineView(_ ov: NSOutlineView, viewFor col: NSTableColumn?,
                     item: Any) -> NSView?
    {
        guard let col, let e = (item as? Row)?.entry else { return nil }
        let id = col.identifier
        let cell = ov.makeView(withIdentifier: id, owner: self)
            as? NSTableCellView ?? makeCell(id)
        cell.alphaValue = cut.contains(e.id) ? 0.5 : 1
        switch id.rawValue {
        case "name":
            cell.textField?.stringValue = e.item.name
                + (e.badge.map { "  · \($0)" } ?? "")
            cell.imageView?.image = NSWorkspace.shared.icon(
                forFile: e.item.url.path)
            cell.imageView.map {
                Blur.apply($0, radius: 3, media: Blur.applies(to: e.item))
            }
            if let (img, _) = Thumbnails.shared.cached(e.item, bucket: 256) {
                cell.imageView?.image = NSImage(cgImage: img, size: .zero)
            } else if e.item.isImage || e.item.isVideo {
                Thumbnails.shared.load(e.item, bucket: 256) { [weak cell] img in
                    guard let img, cell?.textField?.stringValue
                        .hasPrefix(e.item.name) == true else { return }
                    cell?.imageView?.image = NSImage(cgImage: img, size: .zero)
                }
            }
        case "date", "added":
            cell.textField?.stringValue = Self.dateFormat.string(
                from: id.rawValue == "date" ? e.item.modified : e.item.added)
        case "size":
            cell.textField?.stringValue = e.item.isFolder ? "--"
                : ByteCountFormatter.string(fromByteCount: e.size,
                                            countStyle: .file)
        default:
            cell.textField?.stringValue = e.item.isFolder ? "Folder"
                : e.item.type?.localizedDescription ?? ""
        }
        return cell
    }

    private func makeCell(_ id: NSUserInterfaceItemIdentifier)
        -> NSTableCellView
    {
        let cell = NSTableCellView()
        cell.identifier = id
        let text = NSTextField(labelWithString: "")
        text.lineBreakMode = .byTruncatingMiddle
        text.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(text)
        cell.textField = text
        var lead = text.leadingAnchor.constraint(equalTo: cell.leadingAnchor,
                                                 constant: 2)
        if id.rawValue == "name" {
            let image = NSImageView()
            image.imageScaling = .scaleProportionallyUpOrDown
            image.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(image)
            cell.imageView = image
            NSLayoutConstraint.activate([
                image.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
                image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: 18),
                image.heightAnchor.constraint(equalToConstant: 18),
            ])
            lead = text.leadingAnchor.constraint(
                equalTo: image.trailingAnchor, constant: 6)
        }
        NSLayoutConstraint.activate([
            lead,
            text.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func outlineViewSelectionDidChange(_ note: Notification) {
        if !syncing { content.selectionChanged(table.selectedRowIndexes) }
    }

    // MARK: Drag & drop

    func outlineView(_ ov: NSOutlineView, pasteboardWriterForItem item: Any)
        -> (any NSPasteboardWriting)?
    {
        guard renaming == nil, let row = item as? Row else { return nil }
        return DragOut.writer(for: row.entry)
    }

    func outlineView(_ ov: NSOutlineView, draggingSession: NSDraggingSession,
                     willBeginAt p: NSPoint, forItems items: [Any])
    {
        let extra = items.compactMap { $0 as? Row }
            .flatMap { DragOut.extras(for: $0.entry) }
        if !extra.isEmpty {
            draggingSession.draggingPasteboard.writeObjects(
                extra.map { $0 as NSURL })
        }
    }

    private func target(_ item: Any?) -> URL {
        if let e = (item as? Row)?.entry, e.item.isFolder { return e.item.url }
        return model.folder
    }

    func outlineView(_ ov: NSOutlineView, validateDrop info: any NSDraggingInfo,
                     proposedItem item: Any?, proposedChildIndex index: Int)
        -> NSDragOperation
    {
        let urls = Clip.fileURLs(info.draggingPasteboard)
        let dest = target(item)
        if dest == model.folder {
            ov.setDropItem(nil, dropChildIndex: NSOutlineViewDropOnItemIndex)
        }
        switch DropRules.operation(urls, into: dest) {
        case .copy: return .copy
        case .move: return .move
        case nil: return []
        }
    }

    func outlineView(_ ov: NSOutlineView, acceptDrop info: any NSDraggingInfo,
                     item: Any?, childIndex index: Int) -> Bool
    {
        DropRules.perform(Clip.fileURLs(info.draggingPasteboard),
                          into: target(item))
    }

    // MARK: Inline rename

    func beginRename() {
        guard model.selection.count == 1, let r = model.selection.first,
              r < rows.count,
              let cell = table.view(atColumn: 0, row: r,
                                    makeIfNecessary: true) as? NSTableCellView,
              let field = cell.textField else { return }
        renaming = rows[r].entry.id
        renameCancelled = false
        field.stringValue = rows[r].entry.item.name
        field.isEditable = true
        field.delegate = self
        table.window?.makeFirstResponder(field)
        let base = (field.stringValue as NSString).deletingPathExtension
        field.currentEditor()?.selectedRange = NSRange(
            location: 0, length: (base as NSString).length)
    }

    func control(_ control: NSControl, textView: NSTextView,
                 doCommandBy sel: Selector) -> Bool
    {
        guard sel == #selector(NSResponder.cancelOperation(_:)) else {
            return false
        }
        renameCancelled = true
        table.window?.makeFirstResponder(table)
        return true
    }

    func controlTextDidEndEditing(_ note: Notification) {
        guard let field = note.object as? NSTextField, let id = renaming
        else { return }
        renaming = nil
        field.isEditable = false
        if !renameCancelled { content.rename(id, to: field.stringValue) }
        table.window?.makeFirstResponder(table)
        reload()
    }
}
