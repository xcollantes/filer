import AVFoundation
import ImageIO

/// Read-only info rows for the side panel.
nonisolated enum Metadata {
    @concurrent static func read(_ item: FileItem) async -> [Info] {
        if item.isImage {
            return image(item.url, editable: MediaFields.editable(item))
        }
        if item.isVideo { return await video(item.url) }
        return []
    }

    /// Taken and Location are left to the editor when there is one.
    private static func image(_ url: URL, editable: Bool) -> [Info] {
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
        if !editable {
            add("Taken", exif[kCGImagePropertyExifDateTimeOriginal])
        }
        add("Profile", p[kCGImagePropertyProfileName])
        if !editable {
            add("Location",
                p[kCGImagePropertyGPSDictionary] == nil ? nil : "Yes")
        }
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

/// The editable fields of a photo or video.
nonisolated struct MediaFields: Equatable, Sendable {
    var description = ""
    var title = ""
    /// Comma separated.
    var keywords = ""
    var creator = ""
    var copyright = ""
    var date: Date?
    /// Set to false to remove the location on save.
    var hasLocation = false

    enum Field: String, CaseIterable, Sendable {
        case description = "Description", title = "Title"
        case keywords = "Keywords", creator = "Creator"
        case copyright = "Copyright", date = "Date taken"
        case location = "Location"
    }

    /// A changed field that read back differently after writing.
    struct NotSaved: LocalizedError {
        let fields: [Field]
        var errorDescription: String? {
            "This file type can’t store "
                + fields.map(\.rawValue).joined(separator: ", ") + "."
        }
    }

    var keywordList: [String] {
        keywords.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Normalized, so a round trip through a file compares equal.
    func value(_ f: Field) -> String {
        switch f {
        case .description: description
        case .title: title
        case .keywords: keywordList.joined(separator: ", ")
        case .creator: creator
        case .copyright: copyright
        case .date: date.map { "\(Int($0.timeIntervalSince1970))" } ?? ""
        case .location: hasLocation ? "yes" : ""
        }
    }

    func changes(from old: MediaFields) -> [Field] {
        Field.allCases.filter { value($0) != old.value($0) }
    }

    /// JPEG, HEIC and PNG edited in place, RAW via an .xmp sidecar, and
    /// MOV/MP4.
    // ponytail: no TIFF; ImageIO keeps a TIFF's own tags over edited XMP,
    // so it needs a re-encode with property dictionaries.
    static func editable(_ item: FileItem) -> Bool {
        ["jpg", "jpeg", "heic", "heif", "png"].contains(item.ext)
            || isRaw(item.url) || FileSets.videos.contains(item.ext)
    }

    static func isRaw(_ url: URL) -> Bool {
        FileSets.raw.contains(url.pathExtension.lowercased())
    }

    /// The set's .xmp, or where a new one goes.
    static func sidecar(_ e: Entry) -> URL {
        e.urls.first { $0.pathExtension.lowercased() == "xmp" }
            ?? e.item.url.deletingPathExtension().appendingPathExtension("xmp")
    }

    static func date(_ s: String) -> Date? {
        if let d = ISO8601DateFormatter().date(from: s) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy:MM:dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss",
                       "yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm",
                       "yyyy-MM-dd"]
        {
            f.dateFormat = format
            if let d = f.date(from: s) { return d }
        }
        return nil
    }

    @concurrent static func read(_ e: Entry) async -> MediaFields {
        if e.item.isVideo { return await readVideo(e.item.url) }
        let raw = isRaw(e.item.url)
        let car = sidecar(e)
        return readImage(e.item.url, sidecar: raw
            && FileManager.default.fileExists(atPath: car.path)
            ? car : nil)
    }

    /// Writes the changed fields, all or nothing, and returns the undo
    /// steps: photos in place (lossless), RAW to its .xmp sidecar (a
    /// RAW+JPEG set gets both), video by a passthrough export.
    static func write(_ f: MediaFields, was old: MediaFields,
                      to e: Entry) async throws -> [Change]
    {
        let changed = f.changes(from: old)
        guard !changed.isEmpty else { return [] }
        let url = e.item.url
        var done: [Change] = []
        do {
            if e.item.isVideo {
                done.append(try await writeVideo(f, changed, url))
            } else {
                if !isRaw(url) {
                    done.append(try await writeImage(f, changed, url))
                }
                if isRaw(url) || e.urls.contains(where: isRaw) {
                    let sidecarFields = changed.filter { $0 != .location }
                    if !sidecarFields.isEmpty {
                        done.append(try writeSidecar(f, sidecarFields,
                                                     sidecar(e)))
                    }
                }
            }
        } catch {
            _ = try? FileOps.revert(done)
            throw error
        }
        return done
    }

    /// `write`, then undo registration and a refresh.
    @MainActor static func save(_ f: MediaFields, was old: MediaFields,
                                to e: Entry) async throws
    {
        let changes = try await write(f, was: old, to: e)
        Undo.record(changes, name: "Edit Metadata")
        Undo.changed(changes.compactMap(\.location))
    }

    /// Puts `new` in place of `url` (keeping its dates, tags and
    /// permissions) and keeps a clone of the original for undo.
    static func replace(_ url: URL, with new: URL) throws -> Change {
        let backup = new.deletingLastPathComponent()
            .appendingPathComponent("Original " + url.lastPathComponent)
        try FileManager.default.copyItem(at: url, to: backup)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: new)
        return .swapped(url, backup: backup)
    }

    /// A fresh folder on `url`'s volume that the system cleans up.
    static func scratch(for url: URL) throws -> URL {
        try FileManager.default.url(
            for: .itemReplacementDirectory, in: .userDomainMask,
            appropriateFor: url, create: true)
    }

    static func check(_ got: MediaFields, _ want: MediaFields,
                      _ changed: [Field]) throws
    {
        let missed = changed.filter { got.value($0) != want.value($0) }
        if !missed.isEmpty { throw NotSaved(fields: missed) }
    }
}

// MARK: Photos and sidecars

nonisolated extension MediaFields {
    private typealias Prop = (dict: CFString, key: CFString)

    /// Where each field lives; ImageIO mirrors it to XMP, EXIF and IPTC.
    private static func prop(_ f: Field) -> Prop? {
        switch f {
        case .description: (kCGImagePropertyTIFFDictionary,
                            kCGImagePropertyTIFFImageDescription)
        case .title: (kCGImagePropertyIPTCDictionary,
                      kCGImagePropertyIPTCObjectName)
        case .keywords: (kCGImagePropertyIPTCDictionary,
                         kCGImagePropertyIPTCKeywords)
        case .creator: (kCGImagePropertyIPTCDictionary,
                        kCGImagePropertyIPTCByline)
        case .copyright: (kCGImagePropertyTIFFDictionary,
                          kCGImagePropertyTIFFCopyright)
        case .date: (kCGImagePropertyExifDictionary,
                     kCGImagePropertyExifDateTimeOriginal)
        case .location: nil
        }
    }

    private static func strings(_ m: CGImageMetadata?, _ f: Field)
        -> [String]
    {
        func flat(_ v: CFTypeRef?) -> [String] {
            if let s = v as? String { return [s] }
            let tags = v as? [CGImageMetadataTag] ?? []
            return tags.flatMap { flat(CGImageMetadataTagCopyValue($0)) }
        }
        guard let m, let p = prop(f), let tag =
            CGImageMetadataCopyTagMatchingImageProperty(m, p.dict, p.key)
        else { return [] }
        return flat(CGImageMetadataTagCopyValue(tag))
    }

    private static func fields(_ m: CGImageMetadata?, gps: Bool)
        -> MediaFields
    {
        var f = MediaFields()
        f.description = strings(m, .description).first ?? ""
        f.title = strings(m, .title).first ?? ""
        f.keywords = strings(m, .keywords).joined(separator: ", ")
        f.creator = strings(m, .creator).joined(separator: ", ")
        f.copyright = strings(m, .copyright).first ?? ""
        f.date = strings(m, .date).first.flatMap(date)
        f.hasLocation = gps
        return f
    }

    /// The photo's own metadata, overlaid by its sidecar's tags.
    static func readImage(_ url: URL, sidecar: URL? = nil) -> MediaFields {
        let src = CGImageSourceCreateWithURL(url as CFURL, nil)
        let meta = src.flatMap { CGImageSourceCopyMetadataAtIndex($0, 0, nil) }
        let props = src.flatMap {
            CGImageSourceCopyPropertiesAtIndex($0, 0, nil)
        } as? [CFString: Any] ?? [:]
        let gps = props[kCGImagePropertyGPSDictionary] != nil
        guard let sidecar, let data = try? Data(contentsOf: sidecar),
              let xmp = CGImageMetadataCreateFromXMPData(data as CFData)
        else { return fields(meta, gps: gps) }
        let merged = meta.flatMap(CGImageMetadataCreateMutableCopy)
            ?? CGImageMetadataCreateMutable()
        CGImageMetadataEnumerateTagsUsingBlock(xmp, nil, nil) { path, tag in
            CGImageMetadataSetTagWithPath(merged, nil, path, tag)
        }
        return fields(merged, gps: gps)
    }

    /// Sets the changed fields; cleared ones become empty.
    private static func apply(_ f: MediaFields, _ changed: [Field],
                              to m: CGMutableImageMetadata)
    {
        // ISO 8601, as XMP wants; ImageIO converts it for EXIF and IPTC.
        let taken = DateFormatter()
        taken.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        for field in changed {
            guard let p = prop(field) else { continue }
            let value: CFTypeRef = switch field {
            case .keywords: f.keywordList as CFArray
            case .creator: (f.creator.isEmpty ? [] : [f.creator]) as CFArray
            case .date: (f.date.map(taken.string) ?? "") as CFString
            default: f.value(field) as CFString
            }
            CGImageMetadataSetValueMatchingImageProperty(m, p.dict, p.key,
                                                         value)
        }
    }

    /// The PNG text chunk ImageIO reads a field from, ahead of XMP.
    private static func pngKey(_ f: Field) -> String? {
        switch f {
        case .description: "Description"
        case .title: "Title"
        case .creator: "Author"
        case .copyright: "Copyright"
        case .date: "Creation Time"
        case .keywords, .location: nil
        }
    }

    /// ImageIO drops what it doesn't know (AI prompts, Content
    /// Credentials, comments), so an edit is the original file with only
    /// its metadata blocks swapped for the ones ImageIO wrote.
    private static func keepPNG(_ old: Data, _ new: Data,
                                _ changed: [Field]) throws -> Data
    {
        let xmp = "XML:com.adobe.xmp"
        let stale = Set(changed.compactMap(pngKey) + [xmp])
        let noGPS = changed.contains(.location)
        func text(_ c: Block) -> String? {
            guard ["tEXt", "zTXt", "iTXt"].contains(c.type) else { return nil }
            return String(decoding: c.bytes.dropFirst(8)
                .prefix { $0 != 0 }, as: UTF8.self)
        }
        let fresh = try pngChunks(new).chunks.filter {
            $0.type == "eXIf" || text($0) == xmp
        }
        let (chunks, rest) = try pngChunks(old)
        var out = Data(old.prefix(8)), added = false
        for c in chunks {
            if c.type == "IDAT", !added {
                fresh.forEach { out += $0.bytes }
                added = true
            }
            if c.type == "eXIf" { continue }
            if let key = text(c), stale.contains(key)
                // ImageMagick's copy of the EXIF block.
                || noGPS && key.hasPrefix("Raw profile type") { continue }
            out += c.bytes
        }
        return out + rest
    }

    private static func keepJPEG(_ old: Data, _ new: Data) throws -> Data {
        func isMetadata(_ s: Block) -> Bool {
            let body = s.bytes.dropFirst(4)
            return s.type == "ed" || s.type == "e1"
                && (body.starts(with: Data("Exif\0".utf8))
                    || body.starts(with: Data("http://ns.adobe.com/".utf8)))
        }
        let fresh = try jpegSegments(new).segments.filter(isMetadata)
        var (segments, rest) = try jpegSegments(old)
        segments.removeAll(where: isMetadata)
        // JFIF's own header stays first.
        let at = segments.first?.type == "e0" ? 1 : 0
        segments.insert(contentsOf: fresh, at: at)
        return segments.reduce(into: Data(old.prefix(2))) {
            $0 += $1.bytes
        } + rest
    }

    /// A PNG chunk or JPEG segment, whole.
    private typealias Block = (type: String, bytes: Data)

    /// Up to IEND, plus whatever follows it.
    private static func pngChunks(_ d: Data) throws
        -> (chunks: [Block], rest: Data)
    {
        var out: [Block] = [], i = d.startIndex + 8
        while out.last?.type != "IEND" {
            guard d.endIndex - i >= 12 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let n = d[i..<i + 4].reduce(0) { $0 << 8 | Int($1) }
            guard d.endIndex - i >= n + 12 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            out.append((String(decoding: d[i + 4..<i + 8], as: UTF8.self),
                        d[i..<i + n + 12]))
            i += n + 12
        }
        return (out, d[i...])
    }

    /// The header segments by marker, and everything from the scan on.
    private static func jpegSegments(_ d: Data) throws
        -> (segments: [Block], rest: Data)
    {
        var out: [Block] = [], i = d.startIndex + 2
        while true {
            // Any number of fill bytes may come before a marker.
            while i + 1 < d.endIndex, d[i] == 0xff, d[i + 1] == 0xff { i += 1 }
            guard d.endIndex - i >= 4, d[i] == 0xff else {
                throw CocoaError(.fileReadCorruptFile)
            }
            if d[i + 1] == 0xda { return (out, d[i...]) }
            let n = Int(d[i + 2]) << 8 | Int(d[i + 3])
            guard n >= 2, d.endIndex - i >= n + 2 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            out.append((String(d[i + 1], radix: 16), d[i..<i + n + 2]))
            i += n + 2
        }
    }

    /// Only the metadata changes; the image data stays as is.
    @concurrent static func writeImage(_ f: MediaFields, _ changed: [Field],
                                       _ url: URL) async throws -> Change
    {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(src)
        else { throw CocoaError(.fileReadCorruptFile) }
        let tmp = try scratch(for: url)
            .appendingPathComponent(url.lastPathComponent)
        guard let dst = CGImageDestinationCreateWithURL(
            tmp as CFURL, type, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        let dropGPS = changed.contains(.location) && !f.hasLocation
        // The real type: AI tools save JPEGs named .png.
        let png = type as String == UTType.png.identifier
        if png {
            // ImageIO's lossless copy ignores PNG's EXIF chunk.
            let all = CGImageSourceCopyMetadataAtIndex(src, 0, nil)
                .flatMap(CGImageMetadataCreateMutableCopy)
                ?? CGImageMetadataCreateMutable()
            // A value ImageIO took from a text chunk refuses a new one.
            for case let p? in changed.map(prop) {
                guard let tag = CGImageMetadataCopyTagMatchingImageProperty(
                        all, p.dict, p.key),
                      let prefix = CGImageMetadataTagCopyPrefix(tag),
                      let name = CGImageMetadataTagCopyName(tag)
                else { continue }
                CGImageMetadataRemoveTagWithPath(
                    all, nil, "\(prefix):\(name)" as CFString)
            }
            apply(f, changed, to: all)
            guard let img = CGImageSourceCreateImageAtIndex(src, 0, nil)
            else { throw CocoaError(.fileReadCorruptFile) }
            CGImageDestinationAddImageAndMetadata(dst, img, all, [
                kCGImageMetadataShouldExcludeGPS: dropGPS,
            ] as CFDictionary)
            guard CGImageDestinationFinalize(dst) else {
                throw CocoaError(.fileWriteUnknown)
            }
        } else {
            let edits = CGImageMetadataCreateMutable()
            apply(f, changed, to: edits)
            var error: Unmanaged<CFError>?
            guard CGImageDestinationCopyImageSource(dst, src, [
                kCGImageDestinationMetadata: edits,
                kCGImageDestinationMergeMetadata: true,
                kCGImageMetadataShouldExcludeGPS: dropGPS,
            ] as CFDictionary, &error)
            else {
                throw error?.takeRetainedValue() as (any Error)?
                    ?? CocoaError(.fileWriteUnknown)
            }
        }
        if png || type as String == UTType.jpeg.identifier {
            let old = try Data(contentsOf: url), new = try Data(contentsOf: tmp)
            try (png ? keepPNG(old, new, changed) : keepJPEG(old, new))
                .write(to: tmp)
        }
        try check(readImage(tmp), f, changed)
        return try replace(url, with: tmp)
    }

    /// Updates (or creates) the .xmp next to a RAW; other tags stay.
    static func writeSidecar(_ f: MediaFields, _ changed: [Field],
                             _ url: URL) throws -> Change
    {
        let old = try? Data(contentsOf: url)
        let meta = old
            .flatMap { CGImageMetadataCreateFromXMPData($0 as CFData) }
            .flatMap(CGImageMetadataCreateMutableCopy)
            ?? CGImageMetadataCreateMutable()
        apply(f, changed, to: meta)
        guard let data = CGImageMetadataCreateXMPData(meta, nil) as Data?
        else { throw CocoaError(.fileWriteUnknown) }
        guard old != nil else {
            try data.write(to: url, options: .withoutOverwriting)
            return .created(url)
        }
        let tmp = try scratch(for: url)
            .appendingPathComponent(url.lastPathComponent)
        try data.write(to: tmp)
        return try replace(url, with: tmp)
    }
}

private extension String {
    nonisolated var nilIfEmpty: String? { isEmpty ? nil : self }
}
