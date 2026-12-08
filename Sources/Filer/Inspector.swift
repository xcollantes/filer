import AVKit
import ImageIO
import Quartz
import SwiftUI

/// Side preview: big image / player / Quick Look, set members, metadata.
struct InspectorView: View {
    let model: BrowserModel

    var body: some View {
        let sel = model.selectedEntries
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if sel.count == 1 {
                        single(sel[0])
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

    @ViewBuilder private func single(_ e: Entry) -> some View {
        Group {
            if e.item.isImage {
                ImagePreview(item: e.item, neighbors: neighbors(of: e))
            } else if e.item.isVideo {
                VideoPreview(url: e.item.url, model: model)
            } else {
                QuickLookPreview(url: e.item.url)
            }
        }
        .aspectRatio(4 / 3, contentMode: .fit)
        .frame(maxWidth: .infinity)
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

/// `AVPlayerView` with timecodes and frame-step buttons.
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
            v.player = AVPlayer(url: url)
        }
        model.playerView = v
        Blur.apply(v, radius: 30)
    }

    static func dismantleNSView(_ v: AVPlayerView, coordinator: ()) {
        v.player?.pause()
    }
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

nonisolated enum Metadata {
    @concurrent static func read(_ item: FileItem) async -> [Info] {
        if item.isImage { return image(item.url) }
        if item.isVideo { return await video(item.url) }
        return []
    }

    private static func image(_ url: URL) -> [Info] {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil)
                as? [CFString: Any] else { return [] }
        let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        var out: [Info] = []
        func add(_ k: String, _ v: Any?) {
            if let v { out.append(Info(key: k, value: "\(v)")) }
        }
        if let w = p[kCGImagePropertyPixelWidth],
           let h = p[kCGImagePropertyPixelHeight]
        {
            add("Dimensions", "\(w) × \(h)")
        }
        let make = tiff[kCGImagePropertyTIFFMake] as? String
        let model = tiff[kCGImagePropertyTIFFModel] as? String
        add("Camera", [make, model].compactMap { $0 }.joined(separator: " ")
            .nilIfEmpty)
        add("Lens", exif[kCGImagePropertyExifLensModel])
        if let f = exif[kCGImagePropertyExifFNumber] as? Double {
            add("Aperture", String(format: "ƒ/%.1f", f))
        }
        if let t = exif[kCGImagePropertyExifExposureTime] as? Double, t > 0 {
            add("Shutter", t < 1 ? "1/\(Int((1 / t).rounded())) s" : "\(t) s")
        }
        if let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [Int])?
            .first
        {
            add("ISO", iso)
        }
        add("Taken", exif[kCGImagePropertyExifDateTimeOriginal])
        add("Profile", p[kCGImagePropertyProfileName])
        add("Location", p[kCGImagePropertyGPSDictionary] == nil ? nil : "Yes")
        return out
    }

    private static func video(_ url: URL) async -> [Info] {
        let asset = AVURLAsset(url: url)
        var out: [Info] = []
        if let d = try? await asset.load(.duration), d.seconds.isFinite {
            out.append(Info(key: "Duration", value: Duration.seconds(d.seconds)
                .formatted(.time(pattern: .hourMinuteSecond))))
        }
        if let track = try? await asset.loadTracks(withMediaType: .video)
            .first,
           let (size, fps, rate, formats) = try? await track.load(
               .naturalSize, .nominalFrameRate, .estimatedDataRate,
               .formatDescriptions)
        {
            out.append(Info(key: "Resolution",
                            value: "\(Int(size.width)) × \(Int(size.height))"))
            out.append(Info(key: "Frame rate",
                            value: String(format: "%.3g fps", fps)))
            if let f = formats.first {
                let c = CMFormatDescriptionGetMediaSubType(f).bigEndian
                let code = withUnsafeBytes(of: c) {
                    String(decoding: $0, as: UTF8.self)
                }
                out.append(Info(key: "Codec", value: code
                    .trimmingCharacters(in: .whitespaces)))
            }
            out.append(Info(key: "Bitrate", value: String(
                format: "%.1f Mb/s", rate / 1_000_000)))
        }
        let audio = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        out.append(Info(key: "Audio", value: audio.isEmpty ? "None" : "Yes"))
        return out
    }
}

private extension String {
    nonisolated var nilIfEmpty: String? { isEmpty ? nil : self }
}
