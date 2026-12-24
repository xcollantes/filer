import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Cut / copy / paste decisions. Menu validation only looks at types and
/// the change count; contents are read inside `paste:` alone, so macOS
/// never shows its paste-privacy prompt.
enum Clip {
    /// The pasteboard change count right after our ⌘X, and what was cut.
    static var cut: (count: Int, urls: [URL])?

    static let imageTypes: [(NSPasteboard.PasteboardType, String)] = [
        (.png, "png"), (.init(UTType.jpeg.identifier), "jpg"),
        (.init(UTType.heic.identifier), "heic"), (.tiff, "png"),
    ]

    @discardableResult
    static func write(_ urls: [URL], to pb: NSPasteboard = .general) -> Int {
        pb.clearContents()
        pb.writeObjects(urls.map { $0 as NSURL })
        return pb.changeCount
    }

    static func shouldMove(changeCount: Int, cutCount: Int?,
                           forceMove: Bool) -> Bool
    {
        forceMove || cutCount == changeCount
    }

    /// URLs currently cut (for dimming), if the cut is still current.
    static var cutURLs: Set<URL> {
        guard let cut, cut.count == NSPasteboard.general.changeCount
        else { return [] }
        return Set(cut.urls)
    }

    static func hasFiles(_ pb: NSPasteboard = .general) -> Bool {
        pb.types?.contains(.fileURL) ?? false
    }

    static func hasImage(_ pb: NSPasteboard = .general) -> Bool {
        let types = pb.types ?? []
        return imageTypes.contains { types.contains($0.0) }
    }

    static func fileURLs(_ pb: NSPasteboard = .general) -> [URL] {
        pb.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true,
        ]) as? [URL] ?? []
    }

    /// Saves pasted image bytes unchanged (TIFF becomes PNG) as
    /// "Pasted Image <date>.<ext>".
    static func saveImage(from pb: NSPasteboard, into dir: URL) throws
        -> URL?
    {
        let types = pb.types ?? []
        guard let (type, ext) = imageTypes.first(where: {
            types.contains($0.0)
        }), var data = pb.data(forType: type) else { return nil }
        if type == .tiff {
            guard let png = NSBitmapImageRep(data: data)?
                .representation(using: .png, properties: [:])
            else { return nil }
            data = png
        }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let taken = Set((try? FileManager.default
            .contentsOfDirectory(atPath: dir.path)) ?? [])
        let name = FileOps.uniqueNames(
            ["Pasted Image \(f.string(from: Date())).\(ext)"],
            taken: taken)[0]
        let url = dir.appendingPathComponent(name)
        try data.write(to: url, options: .withoutOverwriting)
        return url
    }

    static func copyPaths(_ urls: [URL]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(urls.map(\.path).joined(separator: "\n"),
                     forType: .string)
    }
}

/// What a drop does: ⌥ copies, ⌘ moves, otherwise the same volume
/// moves and another volume copies.
enum DropRules {
    enum Op { case copy, move }

    static func operation(_ sources: [URL], into dest: URL, option: Bool,
                          command: Bool, sameVolume: Bool) -> Op?
    {
        let d = dest.standardizedFileURL.path
        for s in sources.map({ $0.standardizedFileURL.path }) {
            if d == s || d.hasPrefix(s + "/") { return nil }
        }
        let op: Op = option ? .copy : command ? .move
            : sameVolume ? .move : .copy
        let allHere = sources.allSatisfy {
            $0.deletingLastPathComponent().standardizedFileURL.path == d
        }
        return op == .move && allHere ? nil : op
    }

    /// The operation for a drop from `info` onto `dest`, using the
    /// modifier keys held right now.
    static func operation(_ sources: [URL], into dest: URL) -> Op? {
        let sources = DragOut.originals(sources)
        let mods = NSEvent.modifierFlags
        let same = sources.first.map { Transfer.sameVolume($0, dest) }
        return operation(sources, into: dest, option: mods.contains(.option),
                         command: mods.contains(.command),
                         sameVolume: same ?? true)
    }

    /// Performs a drop of `urls` into `dest`; false if refused.
    @discardableResult
    static func perform(_ urls: [URL], into dest: URL) -> Bool {
        let urls = DragOut.originals(urls)
        guard let op = operation(urls, into: dest) else { return false }
        Task {
            await Transfer.run(FileSets.groupURLs(urls), to: dest,
                               move: op == .move)
        }
        return true
    }
}

/// Drags out of Filer carry metadata-free copies of photos (View › Strip
/// Metadata When Dragging), made at drag start in $TMPDIR/FilerDrag and
/// kept until next launch, since browsers read them after the drop.
/// Drops back into Filer act on the originals.
enum DragOut {
    static let key = "stripOnDrag"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }
    static let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("FilerDrag")
    /// Stripped copy path → the set it stands for.
    private static var sets: [String: [URL]] = [:]

    private static func path(_ url: URL) -> String {
        url.resolvingSymlinksInPath().path
    }

    static func strips(_ e: Entry) -> Bool {
        isOn && FileSets.preferred.contains(e.item.ext)
    }

    /// What goes on the drag pasteboard for `e`: a stripped copy, the
    /// file itself when it can't be stripped (RAW, video, others), or
    /// nil plus a beep when stripping fails, so metadata never leaks.
    // ponytail: strips on the main thread at drag start; move to file
    // promises if dragging hundreds of big HEICs stalls.
    static func writer(for e: Entry) -> NSURL? {
        guard strips(e) else { return e.item.url as NSURL }
        do {
            let copy = try Strip.copy(of: e.item.url, into: dir
                .appendingPathComponent(UUID().uuidString))
            sets[path(copy)] = e.urls
            return copy as NSURL
        } catch {
            NSSound.beep()
            return nil
        }
    }

    /// The rest of `e`'s set rides along unless `e` was stripped
    /// (sidecars and Live Photo movies carry metadata).
    static func extras(for e: Entry) -> [URL] {
        strips(e) ? [] : Array(e.urls.dropFirst())
    }

    /// Dropped URLs with stripped copies swapped for their sets.
    static func originals(_ urls: [URL]) -> [URL] {
        var seen = Set<URL>()
        return urls.flatMap { sets[path($0)] ?? [$0] }
            .filter { seen.insert($0).inserted }
    }

    static func cleanUp() { try? FileManager.default.removeItem(at: dir) }
}

/// Metadata-free copies of photos, for uploads and Strip All Metadata.
nonisolated enum Strip {
    private static let structural = Set([
        kCGImagePropertyTIFFOrientation, kCGImagePropertyTIFFTileWidth,
        kCGImagePropertyTIFFTileLength, kCGImagePropertyTIFFCompression,
        kCGImagePropertyTIFFPhotometricInterpretation,
        kCGImagePropertyTIFFResolutionUnit, kCGImagePropertyTIFFXResolution,
        kCGImagePropertyTIFFYResolution, kCGImagePropertyExifPixelXDimension,
        kCGImagePropertyExifPixelYDimension, kCGImagePropertyExifColorSpace,
        kCGImagePropertyPNGInterlaceType, kCGImagePropertyPNGGamma,
        kCGImagePropertyPNGsRGBIntent, kCGImagePropertyPNGChromaticities,
    ].map { $0 as String })

    /// Copies the photo at `url` into `dir` (same name) keeping only its
    /// first image's pixels, orientation and colour profile. JPEG image
    /// data is copied as is when that comes out clean (no MPF images,
    /// gain or depth maps); otherwise, and for PNG/TIFF/HEIC, the pixels
    /// are re-encoded (lossless for PNG/TIFF, 0.95 for JPEG/HEIC). Throws
    /// rather than return a copy that still has metadata.
    static func copy(of url: URL, into dir: URL) throws -> URL {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(src)
        else { throw CocoaError(.fileReadCorruptFile) }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil)
            as? [CFString: Any] ?? [:]
        let orientation = props[kCGImagePropertyOrientation] as? Int ?? 1
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true)
        let out = dir.appendingPathComponent(url.lastPathComponent)
        func destination() throws -> CGImageDestination {
            guard let d = CGImageDestinationCreateWithURL(
                out as CFURL, type, 1, nil)
            else { throw CocoaError(.fileWriteUnknown) }
            return d
        }
        if url.pathExtension.lowercased().hasPrefix("jp") {
            let dst = try destination()
            let meta = CGImageMetadataCreateMutable()
            CGImageMetadataSetValueMatchingImageProperty(
                meta, kCGImagePropertyTIFFDictionary,
                kCGImagePropertyTIFFOrientation, orientation as CFNumber)
            _ = CGImageDestinationCopyImageSource(dst, src, [
                kCGImageDestinationMetadata: meta,
                kCGImageDestinationMergeMetadata: false,
                kCGImageMetadataShouldExcludeGPS: true,
            ] as CFDictionary, nil)
        }
        if !isClean(out) {
            // ImageIO's lossless copy keeps EXIF in PNG/TIFF/HEIC, and
            // extra images (MPF, gain maps) in JPEG: re-encode the pixels.
            // ponytail: HEIC/JPEG re-encode at 0.95 drops an HDR gain map.
            let dst = try destination()
            guard let img = CGImageSourceCreateImageAtIndex(src, 0, nil)
            else { throw CocoaError(.fileReadCorruptFile) }
            CGImageDestinationAddImage(dst, img, [
                kCGImagePropertyOrientation: orientation,
                kCGImageDestinationLossyCompressionQuality: 0.95,
            ] as CFDictionary)
            _ = CGImageDestinationFinalize(dst)
        }
        guard isClean(out) else {
            try? FileManager.default.removeItem(at: out)
            throw CocoaError(.fileWriteUnknown)
        }
        return out
    }

    static func can(_ item: FileItem) -> Bool {
        !item.isFolder && FileSets.preferred.contains(item.ext)
    }

    /// Writes "IMG_1-stripped.jpg" (numbered when taken) next to the
    /// photo at `url` and returns it.
    @concurrent static func beside(_ url: URL) async throws -> URL {
        let tmp = try copy(of: url, into: MediaFields.scratch(for: url))
        return try Convert.place(
            tmp, beside: url, named: url.deletingPathExtension()
                .lastPathComponent + "-stripped." + url.pathExtension)
    }

    /// True when nothing but image structure is left: no GPS, camera,
    /// dates, captions, maker notes or XMP beyond orientation.
    static func isClean(_ url: URL) -> Bool {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(src) == 1,
              !hasAuxiliaryData(src),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil)
                as? [String: Any]
        else { return false }
        let known = ["{TIFF}", "{Exif}", "{PNG}"]
        for (key, value) in props where key.hasPrefix("{") {
            guard key != "{JFIF}" else { continue }
            guard known.contains(key),
                  let d = value as? [String: Any],
                  Set(d.keys).isSubset(of: structural)
            else { return false }
        }
        let meta = CGImageSourceCopyMetadataAtIndex(src, 0, nil)
        let tags = meta.flatMap { CGImageMetadataCopyTags($0) }
            as? [CGImageMetadataTag] ?? []
        return tags.allSatisfy { tag in
            let prefix = CGImageMetadataTagCopyPrefix(tag) as String? ?? ""
            let name = CGImageMetadataTagCopyName(tag) as String? ?? ""
            return prefix == "iio" || ["tiff", "exif"].contains(prefix)
                && structural.contains(name)
        }
    }

    /// Depth, matte, segmentation or HDR gain-map images riding along.
    private static func hasAuxiliaryData(_ src: CGImageSource) -> Bool {
        let kinds = [
            kCGImageAuxiliaryDataTypeDepth, kCGImageAuxiliaryDataTypeDisparity,
            kCGImageAuxiliaryDataTypePortraitEffectsMatte,
            kCGImageAuxiliaryDataTypeSemanticSegmentationHairMatte,
            kCGImageAuxiliaryDataTypeSemanticSegmentationSkinMatte,
            kCGImageAuxiliaryDataTypeSemanticSegmentationTeethMatte,
            kCGImageAuxiliaryDataTypeSemanticSegmentationGlassesMatte,
            kCGImageAuxiliaryDataTypeSemanticSegmentationSkyMatte,
            kCGImageAuxiliaryDataTypeHDRGainMap,
            kCGImageAuxiliaryDataTypeISOGainMap,
        ]
        return kinds.contains {
            CGImageSourceCopyAuxiliaryDataInfoAtIndex(src, 0, $0) != nil
        }
    }
}
