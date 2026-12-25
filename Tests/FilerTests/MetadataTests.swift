import AVFoundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Filer

private let tiffKey = kCGImagePropertyTIFFDictionary
private let exifKey = kCGImagePropertyExifDictionary
private let iptcKey = kCGImagePropertyIPTCDictionary

/// A 16×8 gradient with camera, capture date, GPS, a description and
/// orientation 6.
private func photo(_ url: URL, _ type: UTType) throws {
    let ctx = try #require(CGContext(
        data: nil, width: 16, height: 8, bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    for x in 0..<16 {
        ctx.setFillColor(red: Double(x) / 16, green: 0.3, blue: 0.7,
                         alpha: 1)
        ctx.fill(CGRect(x: x, y: 0, width: 1, height: 8))
    }
    let dst = try #require(CGImageDestinationCreateWithURL(
        url as CFURL, type.identifier as CFString, 1, nil))
    let props: [CFString: Any] = [
        kCGImagePropertyOrientation: 6,
        tiffKey: [kCGImagePropertyTIFFMake: "Canon",
                  kCGImagePropertyTIFFModel: "R5",
                  kCGImagePropertyTIFFImageDescription: "old words"],
        exifKey: [kCGImagePropertyExifDateTimeOriginal:
                    "2020:01:02 03:04:05",
                  kCGImagePropertyExifLensModel: "RF 50"],
        kCGImagePropertyGPSDictionary: [
            kCGImagePropertyGPSLatitude: 37.0,
            kCGImagePropertyGPSLatitudeRef: "N",
            kCGImagePropertyGPSLongitude: 122.0,
            kCGImagePropertyGPSLongitudeRef: "W"],
    ]
    CGImageDestinationAddImage(dst, try #require(ctx.makeImage()),
                               props as CFDictionary)
    #expect(CGImageDestinationFinalize(dst))
}

private func props(_ url: URL) -> [CFString: Any] {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else {
        return [:]
    }
    return CGImageSourceCopyPropertiesAtIndex(src, 0, nil)
        as? [CFString: Any] ?? [:]
}

private func dict(_ p: [CFString: Any], _ key: CFString) -> [CFString: Any] {
    p[key] as? [CFString: Any] ?? [:]
}

/// Decoded RGBA pixels, to prove an edit never re-encodes lossily.
private func pixels(_ url: URL) throws -> Data {
    let src = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    let img = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
    let ctx = try #require(CGContext(
        data: nil, width: img.width, height: img.height,
        bitsPerComponent: 8, bytesPerRow: img.width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width,
                             height: img.height))
    return Data(bytes: ctx.data!, count: img.width * img.height * 4)
}

private func entry(_ urls: [URL]) -> Entry {
    let items = urls.map(Listing.item)
    return Entry(item: items[0], members: items, badge: nil)
}

private func edited() -> MediaFields {
    var f = MediaFields()
    f.description = "A long description,\nwith two lines"
    f.title = "Pier"
    f.keywords = "sea, pier , night"
    f.creator = "Xavier"
    f.copyright = "© 2026 Xavier"
    f.date = Date(timeIntervalSince1970: 1_620_284_889)  // whole seconds
    return f
}

@Test(arguments: [("jpg", UTType.jpeg), ("png", .png), ("heic", .heic)])
func editingAPhotoWritesEveryFieldLosslessly(ext: String, type: UTType)
    async throws
{
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("a.\(ext)")
    try photo(url, type)
    let original = try Data(contentsOf: url)
    let before = try pixels(url)
    let old = await MediaFields.read(entry([url]))
    #expect(old.description == "old words")
    #expect(old.hasLocation)
    #expect(old.date != nil)

    var new = edited()
    new.hasLocation = false
    let changes = try await MediaFields.write(new, was: old,
                                              to: entry([url]))
    let got = await MediaFields.read(entry([url]))
    #expect(got.description == new.description)
    #expect(got.title == "Pier")
    #expect(got.keywords == "sea, pier, night")
    #expect(got.creator == "Xavier")
    #expect(got.copyright == "© 2026 Xavier")
    #expect(got.date == new.date)
    #expect(!got.hasLocation)
    #expect(try pixels(url) == before)

    // The same values through the EXIF / IPTC / TIFF properties.
    let p = props(url)
    #expect(p[kCGImagePropertyGPSDictionary] == nil)
    #expect(p[kCGImagePropertyOrientation] as? Int == 6)
    #expect(dict(p, tiffKey)[kCGImagePropertyTIFFMake] as? String
        == "Canon")
    #expect(dict(p, tiffKey)[kCGImagePropertyTIFFImageDescription]
        as? String == new.description)
    #expect(dict(p, tiffKey)[kCGImagePropertyTIFFCopyright] as? String
        == "© 2026 Xavier")
    #expect(dict(p, iptcKey)[kCGImagePropertyIPTCObjectName] as? String
        == "Pier")
    #expect(dict(p, iptcKey)[kCGImagePropertyIPTCKeywords] as? [String]
        == ["sea", "pier", "night"])
    #expect(dict(p, iptcKey)[kCGImagePropertyIPTCByline] as? [String]
        == ["Xavier"])
    let taken = DateFormatter()
    taken.dateFormat = "yyyy:MM:dd HH:mm:ss"
    #expect(dict(p, exifKey)[kCGImagePropertyExifDateTimeOriginal]
        as? String == taken.string(from: new.date!))

    // Undo puts the original bytes back; redo re-applies the edit.
    let inverse = try FileOps.revert(changes)
    #expect(try Data(contentsOf: url) == original)
    _ = try FileOps.revert(inverse)
    #expect(await MediaFields.read(entry([url])).title == "Pier")
}

@Test(arguments: ["jpg", "png"])
func clearingAFieldRemovesIt(ext: String) async throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("a.\(ext)")
    try photo(url, UTType(filenameExtension: ext)!)
    let old = await MediaFields.read(entry([url]))
    var new = old
    new.description = ""
    new.date = nil
    _ = try await MediaFields.write(new, was: old, to: entry([url]))
    let got = await MediaFields.read(entry([url]))
    #expect(got.description == "")
    #expect(got.date == nil)
    #expect(dict(props(url), tiffKey)[kCGImagePropertyTIFFImageDescription]
        as? String ?? "" == "")
}

@Test func aFieldTheFormatCannotKeepIsReportedAndNothingChanges()
    async throws
{
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("a.heic")
    try photo(url, .heic)
    let original = try Data(contentsOf: url)
    let old = await MediaFields.read(entry([url]))
    var new = old
    new.description = ""
    await #expect(throws: MediaFields.NotSaved.self) {
        try await MediaFields.write(new, was: old, to: entry([url]))
    }
    #expect(try Data(contentsOf: url) == original)
}

@Test func rawEditsGoToANewSidecarAndTheRawIsUntouched() async throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let raw = dir.appendingPathComponent("IMG_1.CR3")
    try Data("raw bytes".utf8).write(to: raw)
    let old = await MediaFields.read(entry([raw]))
    let changes = try await MediaFields.write(edited(), was: old,
                                              to: entry([raw]))
    let car = dir.appendingPathComponent("IMG_1.xmp")
    #expect(changes == [.created(car)])
    #expect(try Data(contentsOf: raw) == Data("raw bytes".utf8))
    let got = await MediaFields.read(entry([raw, car]))
    #expect(got.description == edited().description)
    #expect(got.keywords == "sea, pier, night")
    #expect(got.date == edited().date)
    // Undo moves the sidecar Filer made to the Trash.
    let inverse = try FileOps.revert(changes)
    #expect(!FileManager.default.fileExists(atPath: car.path))
    for case .trashed(_, let t) in inverse {
        try? FileManager.default.removeItem(at: t)
    }
}

@Test func updatingASidecarKeepsItsOtherFields() async throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let jpg = dir.appendingPathComponent("IMG_2.JPG")
    let raw = dir.appendingPathComponent("IMG_2.CR3")
    let car = dir.appendingPathComponent("IMG_2.xmp")
    try photo(jpg, .jpeg)
    try Data("raw".utf8).write(to: raw)
    let xmp = CGImageMetadataCreateMutable()
    #expect(CGImageMetadataSetValueWithPath(
        xmp, nil, "xmp:Rating" as CFString, "4" as CFString))
    try (CGImageMetadataCreateXMPData(xmp, nil)! as Data).write(to: car)

    let set = entry([jpg, raw, car])
    let old = await MediaFields.read(set)
    var new = old
    new.title = "Both"
    let changes = try await MediaFields.write(new, was: old, to: set)
    #expect(changes.count == 2)
    #expect(await MediaFields.read(entry([jpg])).title == "Both")
    let back = try #require(CGImageMetadataCreateFromXMPData(
        try Data(contentsOf: car) as CFData))
    #expect(CGImageMetadataCopyStringValueWithPath(
        back, nil, "xmp:Rating" as CFString) as String? == "4")
    #expect(await MediaFields.read(entry([raw, car])).title == "Both")
    _ = try FileOps.revert(changes)
    #expect(CGImageMetadataCopyStringValueWithPath(
        CGImageMetadataCreateFromXMPData(
            try Data(contentsOf: car) as CFData)!,
        nil, "dc:title" as CFString) == nil)
}

/// A 10-frame H.264 clip with a GPS location.
private func movie(_ url: URL, _ type: AVFileType) async throws {
    let w = try AVAssetWriter(outputURL: url, fileType: type)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64,
        AVVideoHeightKey: 64,
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: input, sourcePixelBufferAttributes: nil)
    w.add(input)
    let loc = AVMutableMetadataItem()
    loc.identifier = .quickTimeMetadataLocationISO6709
    loc.value = "+37.0000-122.0000/" as NSString
    loc.dataType = kCMMetadataBaseDataType_UTF8 as String
    w.metadata = [loc]
    #expect(w.startWriting())
    w.startSession(atSourceTime: .zero)
    for i in 0..<10 {
        while !input.isReadyForMoreMediaData {
            try await Task.sleep(for: .milliseconds(5))
        }
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil,
                            &pb)
        adaptor.append(pb!, withPresentationTime: CMTime(
            value: Int64(i), timescale: 10))
    }
    input.markAsFinished()
    await w.finishWriting()
    #expect(w.status == .completed)
}

@Test func editingAMovieRewritesItsMetadataWithoutReencoding()
    async throws
{
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("clip.mov")
    try await movie(url, .mov)
    let old = await MediaFields.read(entry([url]))
    #expect(old.hasLocation)
    var new = edited()
    new.hasLocation = false
    let changes = try await MediaFields.write(new, was: old,
                                              to: entry([url]))
    let got = await MediaFields.read(entry([url]))
    #expect(got.title == "Pier")
    #expect(got.description == new.description)
    #expect(got.keywords == "sea, pier, night")
    #expect(got.creator == "Xavier")
    #expect(got.copyright == "© 2026 Xavier")
    #expect(got.date == new.date)
    #expect(!got.hasLocation)
    let items = try await AVURLAsset(url: url).load(.metadata)
    let titles = AVMetadataItem.metadataItems(
        from: items, filteredByIdentifier: .quickTimeMetadataTitle)
    #expect(try await titles.first?.load(.stringValue) == "Pier")
    let track = try #require(try await AVURLAsset(url: url)
        .loadTracks(withMediaType: .video).first)
    #expect(try await track.load(.totalSampleDataLength) > 0)
    _ = try FileOps.revert(changes)
    #expect(await MediaFields.read(entry([url])).title == "")
}

@Test func mp4KeepsTheCommonFieldsButNotKeywords() async throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("clip.mp4")
    try await movie(url, .mp4)
    let old = await MediaFields.read(entry([url]))
    #expect(old.hasLocation)
    var new = old
    new.title = "Pier"
    new.description = "Words"
    new.hasLocation = false
    _ = try await MediaFields.write(new, was: old, to: entry([url]))
    let got = await MediaFields.read(entry([url]))
    #expect(got.title == "Pier" && got.description == "Words")
    #expect(!got.hasLocation)
    new = got
    new.keywords = "sea"
    await #expect(throws: MediaFields.NotSaved.self) {
        try await MediaFields.write(new, was: got, to: entry([url]))
    }
}

@Test func strippedCopyHasNoMetadataButKeepsPixelsAndOrientation()
    throws
{
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("geo.jpg")
    try photo(url, .jpeg)
    // An XMP description too.
    let src = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    let meta = CGImageMetadataCreateMutable()
    CGImageMetadataSetValueMatchingImageProperty(
        meta, iptcKey, kCGImagePropertyIPTCCaptionAbstract,
        "secret" as CFString)
    let tagged = dir.appendingPathComponent("tagged.jpg")
    let dst = try #require(CGImageDestinationCreateWithURL(
        tagged as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
    #expect(CGImageDestinationCopyImageSource(dst, src, [
        kCGImageDestinationMetadata: meta,
        kCGImageDestinationMergeMetadata: true,
    ] as CFDictionary, nil))
    let original = try Data(contentsOf: tagged)

    let copy = try Strip.copy(of: tagged, into:
        dir.appendingPathComponent("out"))
    #expect(copy.lastPathComponent == "tagged.jpg")
    #expect(try Data(contentsOf: tagged) == original)
    let p = props(copy)
    #expect(p[kCGImagePropertyGPSDictionary] == nil)
    #expect(p[iptcKey] == nil)
    #expect(dict(p, tiffKey)[kCGImagePropertyTIFFMake] == nil)
    #expect(dict(p, exifKey)[kCGImagePropertyExifLensModel] == nil)
    #expect(dict(p, exifKey)[kCGImagePropertyExifDateTimeOriginal] == nil)
    #expect(p[kCGImagePropertyOrientation] as? Int == 6)
    #expect(p[kCGImagePropertyProfileName] as? String
        == props(tagged)[kCGImagePropertyProfileName] as? String)
    let xmp = CGImageSourceCopyMetadataAtIndex(
        CGImageSourceCreateWithURL(copy as CFURL, nil)!, 0, nil)
    #expect(xmp.flatMap { CGImageMetadataCopyStringValueWithPath(
        $0, nil, "dc:description" as CFString) } == nil)
    #expect(try pixels(copy) == pixels(tagged))
    #expect(Strip.isClean(copy))
    #expect(!Strip.isClean(tagged))
}

@Test(arguments: [("png", UTType.png), ("heic", .heic), ("tif", .tiff)])
func otherPhotoFormatsStripClean(ext: String, type: UTType) throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("a.\(ext)")
    try photo(url, type)
    #expect(!Strip.isClean(url))
    let copy = try Strip.copy(of: url, into:
        dir.appendingPathComponent("out"))
    #expect(Strip.isClean(copy))
    #expect(props(copy)[kCGImagePropertyOrientation] as? Int == 6)
    if ext != "heic" { #expect(try pixels(copy) == pixels(url)) }
}

@Test func stripMetadataWritesACleanCopyBesideTheOriginal() async throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("IMG_1.JPG")
    try photo(url, .jpeg)
    let original = try Data(contentsOf: url)
    let copy = try await Strip.beside(url)
    #expect(copy == dir.appendingPathComponent("IMG_1-stripped.JPG"))
    #expect(Strip.isClean(copy))
    #expect(try Data(contentsOf: url) == original)
    let again = try await Strip.beside(url)
    #expect(again.lastPathComponent == "IMG_1-stripped 2.JPG")
}

/// A clean first page must not hide a tagged second one (multi-page
/// TIFF, MPF JPEG): the copy keeps one image and nothing else.
@Test func extraImagesInAPhotoAreDroppedFromTheStrippedCopy() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let single = dir.appendingPathComponent("one.tif")
    try photo(single, .tiff)
    let src = try #require(CGImageSourceCreateWithURL(single as CFURL, nil))
    let img = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
    let gps = try #require(CGImageSourceCopyPropertiesAtIndex(src, 0, nil))
    let url = dir.appendingPathComponent("two.tif")
    let dst = try #require(CGImageDestinationCreateWithURL(
        url as CFURL, UTType.tiff.identifier as CFString, 2, nil))
    CGImageDestinationAddImage(dst, img, nil)
    CGImageDestinationAddImage(dst, img, gps)
    #expect(CGImageDestinationFinalize(dst))

    #expect(!Strip.isClean(url))
    let copy = try Strip.copy(of: url, into:
        dir.appendingPathComponent("out"))
    let out = try #require(CGImageSourceCreateWithURL(copy as CFURL, nil))
    #expect(CGImageSourceGetCount(out) == 1)
    #expect(Strip.isClean(copy))
}

// Drops act on what `DropRules.operation(_:into:)` resolves; perform
// itself is not called here because its Transfer registers on the shared
// undo manager, which the FileOps undo test drives in parallel.
@Test func aStrippedDragCopyDropsAsItsOriginalSet() throws {
    UserDefaults.standard.register(defaults: [DragOut.key: true])
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let jpg = dir.appendingPathComponent("IMG_3.JPG")
    let raw = dir.appendingPathComponent("IMG_3.CR3")
    try photo(jpg, .jpeg)
    try Data("raw".utf8).write(to: raw)
    let set = entry([jpg, raw])

    let dragged = try #require(DragOut.writer(for: set) as URL?)
    defer {
        try? FileManager.default.removeItem(
            at: dragged.deletingLastPathComponent())
    }
    #expect(dragged != jpg)
    #expect(dragged.lastPathComponent == "IMG_3.JPG")
    #expect(Strip.isClean(dragged))
    #expect(DragOut.extras(for: set).isEmpty)
    #expect(DragOut.originals([dragged]) == [jpg, raw])
    // Dropped back into the photo's own folder it is already there; a
    // drop elsewhere moves the original set.
    #expect(DropRules.operation([dragged], into: dir) == nil)
    let sub = dir.appendingPathComponent("sub")
    try FileManager.default.createDirectory(
        at: sub, withIntermediateDirectories: false)
    #expect(DropRules.operation([dragged], into: sub) == .move)
    // A RAW is dragged as is, with its set.
    let rawOnly = entry([raw, jpg])
    #expect(DragOut.writer(for: rawOnly) as URL? == raw)
    #expect(DragOut.extras(for: rawOnly) == [jpg])
}

// MARK: Data ImageIO doesn't know

private func chunk(_ type: String, _ body: Data) -> Data {
    func be(_ n: UInt32) -> Data {
        withUnsafeBytes(of: n.bigEndian) { Data($0) }
    }
    let d = Data(type.utf8) + body
    var c: UInt32 = 0xffff_ffff
    for b in d {
        c ^= UInt32(b)
        for _ in 0..<8 { c = c & 1 == 1 ? 0xedb8_8320 ^ (c >> 1) : c >> 1 }
    }
    return be(UInt32(body.count)) + d + be(~c)
}

private func text(_ key: String, _ value: String) -> Data {
    chunk("tEXt", Data(key.utf8) + [0] + Data(value.utf8))
}

private func has(_ d: Data, _ s: String) -> Bool {
    d.range(of: Data(s.utf8)) != nil
}

/// A photo as an AI tool writes it: a prompt, a workflow, a description
/// and Content Credentials that ImageIO doesn't carry over.
private func aiPhoto(_ url: URL, _ type: UTType) throws {
    try photo(url, type)
    var d = try Data(contentsOf: url)
    let extra: Data, at: Int
    if type == .png {
        extra = text("parameters", "AI-PROMPT") + text("workflow", "AI-FLOW")
            + text("Description", "chunk words") + text("Title", "chunk title")
            + chunk("caBX", Data("AI-CREDENTIALS".utf8))
        at = 33  // after the signature and IHDR
    } else {
        func seg(_ m: UInt8, _ s: String) -> Data {
            Data([0xff, m, 0, UInt8(s.utf8.count + 2)]) + Data(s.utf8)
        }
        extra = seg(0xeb, "JP..AI-CREDENTIALS") + seg(0xfe, "AI-PROMPT")
        at = 2
    }
    d.insert(contentsOf: extra, at: at)
    try d.write(to: url)
}

@Test(arguments: [("png", UTType.png), ("jpg", .jpeg)])
func editingKeepsPromptsAndContentCredentials(ext: String, type: UTType)
    async throws
{
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("ai.\(ext)")
    try aiPhoto(url, type)
    let original = try Data(contentsOf: url), before = try pixels(url)
    let marks = ["AI-PROMPT", "AI-CREDENTIALS"]
        + (ext == "png" ? ["AI-FLOW", "chunk title"] : [])

    // One field, then all of them, then cleared again.
    let old = await MediaFields.read(entry([url]))
    var one = old
    one.description = "new words"
    let changes = try await MediaFields.write(one, was: old, to: entry([url]))
    var got = await MediaFields.read(entry([url]))
    #expect(got.description == "new words" && got.title == old.title)
    var d = try Data(contentsOf: url)
    #expect(marks.allSatisfy { has(d, $0) })
    #expect(!has(d, "chunk words"))
    #expect(try pixels(url) == before)

    let was = got
    var every = edited()
    every.hasLocation = was.hasLocation
    _ = try await MediaFields.write(every, was: was, to: entry([url]))
    got = await MediaFields.read(entry([url]))
    #expect(got.title == "Pier" && got.creator == "Xavier")
    #expect(got.description == edited().description)
    d = try Data(contentsOf: url)
    #expect(has(d, "AI-PROMPT") && has(d, "AI-CREDENTIALS"))
    // Kept once, not once per edit.
    #expect(d.count < original.count + 8000)

    let full = got
    got.description = ""
    _ = try await MediaFields.write(got, was: full, to: entry([url]))
    #expect(await MediaFields.read(entry([url])).description == "")

    // Undo of the first edit puts back its original bytes.
    _ = try FileOps.revert(changes)
    #expect(try Data(contentsOf: url) == original)
}

@Test(arguments: [("png", UTType.png), ("jpg", .jpeg)])
func stripRemovesPromptsAndContentCredentials(ext: String, type: UTType)
    async throws
{
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("ai.\(ext)")
    try aiPhoto(url, type)
    let d = try Data(contentsOf: await Strip.beside(url))
    #expect(!has(d, "AI-") && !has(d, "chunk"))
}

/// AI tools save JPEGs named .png; those must not be re-encoded.
@Test func editingAJPEGNamedPNGKeepsItsPicture() async throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("ai.png")
    try aiPhoto(url, .jpeg)
    let before = try Data(contentsOf: url)
    let scan = before[try #require(before.range(of: Data([0xff, 0xda])))
        .lowerBound...]
    let old = await MediaFields.read(entry([url]))
    var f = old
    f.title = "Named wrong"
    _ = try await MediaFields.write(f, was: old, to: entry([url]))
    let after = try Data(contentsOf: url)
    #expect(after.suffix(scan.count) == scan && has(after, "AI-CREDENTIALS"))
    #expect(await MediaFields.read(entry([url])).title == "Named wrong")
}

/// Prompts and credentials can repeat the location, so they go with it.
@Test(arguments: [("png", UTType.png), ("jpg", .jpeg)])
func removingTheLocationLeavesNoOtherCopy(ext: String, type: UTType)
    async throws
{
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("ai.\(ext)")
    try aiPhoto(url, type)
    let old = await MediaFields.read(entry([url]))
    #expect(old.hasLocation)
    var f = old
    f.hasLocation = false
    _ = try await MediaFields.write(f, was: old, to: entry([url]))
    #expect(await !MediaFields.read(entry([url])).hasLocation)
    #expect(try !has(Data(contentsOf: url), "AI-"))
}
