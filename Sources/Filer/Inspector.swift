import AVKit
import ImageIO
import Quartz
import SwiftUI

/// Side preview: big image / player / Quick Look, set members, metadata.
struct InspectorView: View {
    let model: BrowserModel

    var body: some View {
        GeometryReader { panel in content(panel.size.height) }
    }

    private func content(_ height: Double) -> some View {
        let sel = model.selectedEntries
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if sel.count == 1 {
                        single(sel[0], height)
                    } else if sel.count > 1 {
                        multiple(sel)
                    } else {
                        Text(model.folder.lastPathComponent)
                            .font(.headline)
                        Text("\(model.entries.count) items")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: model.infoRequest) {
                withAnimation { proxy.scrollTo("info", anchor: .top) }
            }
        }
    }

    @ViewBuilder private func single(_ e: Entry, _ height: Double)
        -> some View {
        Group {
            if e.item.isImage {
                ImagePreview(item: e.item, neighbors: neighbors(of: e))
            } else if e.item.isVideo {
                VideoPreview(url: e.item.url, model: model)
            } else {
                QuickLookPreview(url: e.item.url)
            }
        }
        .modifier(OwnShape(item: e.item, maxHeight: height * 0.75))
        HStack {
            Text(e.item.name).font(.headline).lineLimit(2)
            if let badge = e.badge {
                Text(badge).font(.caption.weight(.semibold))
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(.quaternary, in: .capsule)
            }
        }
        if e.members.count > 1 {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(e.members, id: \.url) { m in
                    HStack {
                        Text(m.name)
                        Spacer()
                        Text(bytes(m.size)).foregroundStyle(.secondary)
                    }
                    .font(.caption)
                }
            }
        }
        if MediaFields.editable(e.item) {
            MetadataEditor(entry: e, focusRequest: model.descriptionRequest)
                .id(e.item.url)
        }
        InfoTable(item: e.item, size: e.size).id("info")
    }

    private func multiple(_ sel: [Entry]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(sel.count) items").font(.headline)
            Text(bytes(sel.reduce(0) { $0 + $1.size }))
                .foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 4)],
                      spacing: 4)
            {
                ForEach(sel.prefix(24), id: \.id) { ThumbCell(item: $0.item) }
            }
        }
    }

    /// Previous and next images, decoded ahead so arrow keys feel instant.
    private func neighbors(of e: Entry) -> [FileItem] {
        guard let i = model.entries.firstIndex(of: e) else { return [] }
        return [i + 1, i - 1].filter(model.entries.indices.contains)
            .map { model.entries[$0].item }.filter(\.isImage)
    }

    private func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }
}

/// A picture's or clip's own proportions, from its grid thumbnail; 4:3
/// for other files, and until the thumbnail is there.
struct OwnShape: ViewModifier {
    let item: FileItem
    let maxHeight: Double
    @State private var loaded: (url: URL, ratio: Double)?

    private var ratio: Double {
        guard item.isImage || item.isVideo else { return 4 / 3 }
        return Thumbnails.shared.cached(item, bucket: 256)
            .map { Self.ratio($0.0) }
            ?? (loaded?.url == item.url ? loaded?.ratio : nil) ?? 4 / 3
    }

    private static func ratio(_ img: CGImage) -> Double {
        Double(img.width) / Double(max(img.height, 1))
    }

    func body(content: Content) -> some View {
        content
            .aspectRatio(ratio, contentMode: .fit)
            .frame(maxWidth: maxHeight * ratio)
            .frame(maxWidth: .infinity)
            .task(id: item.url) {
                guard item.isImage || item.isVideo, Thumbnails.shared
                    .cached(item, bucket: 256) == nil else { return }
                Thumbnails.shared.load(item, bucket: 256) {
                    if let img = $0 { loaded = (item.url, Self.ratio(img)) }
                }
            }
    }
}

/// Decodes images at panel size off the main thread.
enum Previews {
    private static let cache: NSCache<NSString, CGImage> = {
        let c = NSCache<NSString, CGImage>()
        c.totalCostLimit = 192 << 20
        return c
    }()

    private static func key(_ item: FileItem, _ px: Int) -> NSString {
        "\(item.url.path)|\(item.modified.timeIntervalSince1970)|\(px)"
            as NSString
    }

    static func cached(_ item: FileItem, _ px: Int) -> CGImage? {
        cache.object(forKey: key(item, px))
    }

    static func load(_ item: FileItem, _ px: Int) async -> CGImage? {
        if let hit = cached(item, px) { return hit }
        guard let img = await decode(item.url, px,
                                     raw: FileSets.raw.contains(item.ext))
        else { return nil }
        cache.setObject(img, forKey: key(item, px),
                        cost: img.bytesPerRow * img.height)
        return img
    }

    @concurrent private static func decode(_ url: URL, _ px: Int, raw: Bool)
        async -> CGImage?
    {
        guard !Task.isCancelled,
              let src = CGImageSourceCreateWithURL(url as CFURL, nil)
        else { return nil }
        // RAW: the embedded camera preview is fast and good enough.
        let from = raw ? kCGImageSourceCreateThumbnailFromImageIfAbsent
            : kCGImageSourceCreateThumbnailFromImageAlways
        let opts: [CFString: Any] = [
            from: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: px,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }
}

struct ImagePreview: View {
    let item: FileItem
    let neighbors: [FileItem]
    @State private var image: CGImage?
    @Environment(\.displayScale) private var scale
    @AppStorage(Blur.key) private var blur = false

    var body: some View {
        GeometryReader { geo in
            let px = Thumbnails.bucket(Double(geo.size.width * scale))
            ZStack {
                if let image {
                    Image(decorative: image, scale: 1).resizable()
                        .scaledToFit()
                        .blur(radius: blur ? 30 : 0, opaque: true)
                        .clipped()
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .task(id: "\(item.url.path)|\(px)") {
                image = Previews.cached(item, px)
                    ?? Thumbnails.shared.cached(item, bucket: 512)?.0
                if let full = await Previews.load(item, px),
                   !Task.isCancelled
                {
                    image = full
                }
                for n in neighbors where !Task.isCancelled {
                    _ = await Previews.load(n, px)
                }
            }
        }
    }
}

/// `AVPlayerView` with timecodes and frame-step buttons. Clips of up to
/// 30 seconds loop.
struct VideoPreview: NSViewRepresentable {
    let url: URL
    let model: BrowserModel
    @AppStorage(Blur.key) private var blur = false

    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        v.controlsStyle = .inline
        v.showsFrameSteppingButtons = true
        v.showsTimecodes = true
        return v
    }

    func updateNSView(_ v: AVPlayerView, context: Context) {
        if (v.player?.currentItem?.asset as? AVURLAsset)?.url != url {
            v.player?.pause()
            let player = AVPlayer(url: url)
            v.player = player
            context.coordinator.loop(player)
        }
        model.playerView = v
        Blur.apply(v, radius: 30)
    }

    static func dismantleNSView(_ v: AVPlayerView, coordinator: Looper) {
        v.player?.pause()
    }

    func makeCoordinator() -> Looper { Looper() }
}

/// Starts a short clip over when it plays to its end, at the same speed.
final class Looper {
    private var end: NSObjectProtocol?

    func loop(_ player: AVPlayer) {
        stop()
        guard let item = player.currentItem else { return }
        end = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item,
            queue: .main
        ) { [weak player] _ in
            MainActor.assumeIsolated {
                // Not when stepped or dragged to the end.
                guard let player, player.actionAtItemEnd == .none,
                      player.rate > 0 else { return }
                player.seek(to: .zero, toleranceBefore: .zero,
                            toleranceAfter: .zero)
            }
        }
        Task { [weak player] in
            if let d = try? await item.asset.load(.duration),
               d.seconds <= 30 { player?.actionAtItemEnd = .none }
        }
    }

    private func stop() {
        if let end { NotificationCenter.default.removeObserver(end) }
        end = nil
    }

    isolated deinit { stop() }
}

struct QuickLookPreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let v = QLPreviewView(frame: .zero, style: .compact)!
        v.shouldCloseWithWindow = false
        return v
    }

    func updateNSView(_ v: QLPreviewView, context: Context) {
        if (v.previewItem as? NSURL) as URL? != url {
            v.previewItem = url as NSURL
        }
    }

    static func dismantleNSView(_ v: QLPreviewView, coordinator: ()) {
        v.close()
    }
}

struct ThumbCell: View {
    let item: FileItem
    @State private var image: CGImage?
    @AppStorage(Blur.key) private var blur = false

    var body: some View {
        Color.secondary.opacity(0.15)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1).resizable()
                        .scaledToFill()
                        .blur(radius: blur && Blur.applies(to: item)
                              ? 8 : 0, opaque: true)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 4))
            .task(id: item.url) {
                if let hit = Thumbnails.shared.cached(item, bucket: 256) {
                    image = hit.0
                } else {
                    Thumbnails.shared.load(item, bucket: 256) { image = $0 }
                }
            }
    }
}

/// Grid keys for the side player (J/K/L, , / . and Tab by default; see
/// Shortcuts). Esc comes back via the window controller.
enum VideoKeys {
    static func handle(_ key: GridKey, model: BrowserModel, video: Entry)
        -> Bool
    {
        guard let view = model.playerView, let player = view.player,
              (player.currentItem?.asset as? AVURLAsset)?.url == video.item.url
        else { return false }
        switch key {
        case .playForward:
            player.rate = player.rate <= 0 ? 1 : min(player.rate * 2, 4)
        case .playBackward:
            player.rate = player.rate >= 0 ? -1 : max(player.rate * 2, -4)
        case .pause: player.pause()
        case .previousFrame:
            player.pause(); player.currentItem?.step(byCount: -1)
        case .nextFrame: player.pause(); player.currentItem?.step(byCount: 1)
        case .focusPlayer: view.window?.makeFirstResponder(view)
        case .quickLook, .rename: return false
        }
        return true
    }
}

nonisolated struct Info: Hashable, Sendable {
    let key: String
    let value: String
}

/// Kind, size, dates plus ImageIO / AVFoundation metadata.
struct InfoTable: View {
    let item: FileItem
    let size: Int64
    @State private var extra: [Info] = []

    var body: some View {
        let base = [
            Info(key: "Kind", value: item.isFolder ? "Folder"
                : item.type?.localizedDescription ?? "Document"),
            Info(key: "Size", value: ByteCountFormatter.string(
                fromByteCount: size, countStyle: .file)),
            Info(key: "Modified", value: item.modified.formatted(
                date: .abbreviated, time: .shortened)),
        ]
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
            ForEach(base + extra, id: \.self) { row in
                GridRow {
                    Text(row.key).foregroundStyle(.secondary)
                        .gridColumnAlignment(.trailing)
                    Text(row.value)
                }
            }
        }
        .font(.callout)
        .task(id: item) { extra = await Metadata.read(item) }
    }
}

/// Description first, then the common fields. Save (⌘↩) and Revert
/// (Esc) appear once something changes; both hand the keyboard back to
/// the grid, so ⌘Z then undoes the save.
struct MetadataEditor: View {
    let entry: Entry
    /// Changes when Edit Description asks for the description field.
    let focusRequest: Int
    @FocusState private var describing: Bool
    @State private var saved = MediaFields()
    @State private var fields = MediaFields()
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(Shortcuts.shared.tip("Description",
                                           "View/Edit Description"),
                      text: $fields.description,
                      axis: .vertical)
                .lineLimit(2...8)
                .focused($describing)
            Grid(alignment: .leading, horizontalSpacing: 10,
                 verticalSpacing: 4)
            {
                row("Title") { TextField("", text: $fields.title) }
                row("Keywords") {
                    TextField("comma separated", text: $fields.keywords)
                }
                row("Creator") { TextField("", text: $fields.creator) }
                row("Copyright") { TextField("", text: $fields.copyright) }
                row("Taken") { taken }
                if saved.hasLocation { row("Location") { location } }
            }
            if saving {
                Text("Saving…").font(.caption).foregroundStyle(.secondary)
            }
        }
        .textFieldStyle(.roundedBorder)
        .font(.callout)
        .onExitCommand(perform: focusGrid)
        .onChange(of: focusRequest) { describing = true }
        .task(id: entry.item) {
            let read = await MediaFields.read(entry)
            // The file changes under us when a save lands: keep any
            // typing that happened since.
            if fields == saved { fields = read }
            saved = read
        }
        // Autosave a second after the last edit (each keystroke restarts
        // the wait), and at once when another file gets selected.
        .task(id: fields) {
            guard fields != saved, !saving else { return }
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { Task { await save() } }
        }
        .onDisappear { if fields != saved, !saving { Task { await save() } } }
    }

    private func row(_ label: String, @ViewBuilder _ field: () -> some View)
        -> some View
    {
        GridRow {
            Text(label).foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
            field()
        }
    }

    @ViewBuilder private var taken: some View {
        if let date = fields.date {
            DatePicker("", selection: Binding { date } set: {
                fields.date = $0
            }, displayedComponents: [.date, .hourAndMinute])
                .labelsHidden()
        } else {
            Button("Add") { fields.date = entry.item.modified }
                .focusable(false)
        }
    }

    @ViewBuilder private var location: some View {
        if fields.hasLocation {
            HStack {
                Text("Yes")
                // A RAW is never modified, so its GPS stays.
                if !MediaFields.isRaw(entry.item.url) {
                    Button("Remove") { fields.hasLocation = false }
                        .focusable(false)
                }
            }
        } else {
            Text("Removed").foregroundStyle(.secondary)
        }
    }

    /// Saves until the file matches the fields; edits made during a
    /// slow save (a video export) go out in the next pass.
    private func save() async {
        saving = true
        defer { saving = false }
        while fields != saved {
            let f = fields
            do {
                try await MediaFields.save(f, was: saved, to: entry)
                saved = f
            } catch {
                NSAlert(error: error).runModal()
                return
            }
        }
    }

    private func focusGrid() {
        (NSApp.keyWindow?.windowController as? BrowserWindowController)?
            .content.focusBrowser()
    }
}
