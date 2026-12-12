import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Filer

/// A 64×32 JPEG tagged to show a quarter turn (so 32×64 upright), with
/// a date taken. HEVC wants more than a handful of pixels.
private func sideways(_ url: URL) throws {
    let ctx = try #require(CGContext(
        data: nil, width: 64, height: 32, bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let dst = try #require(CGImageDestinationCreateWithURL(
        url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dst, try #require(ctx.makeImage()), [
        kCGImagePropertyOrientation: 6,
        kCGImagePropertyExifDictionary: [
            kCGImagePropertyExifDateTimeOriginal: "2024:05:06 07:08:09",
        ],
    ] as CFDictionary)
    #expect(CGImageDestinationFinalize(dst))
}

@Test func convertWritesAnUprightCopyWithItsMetadata() async throws {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("filer-convert-\(UUID())")
    try FileManager.default.createDirectory(
        at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let src = dir.appendingPathComponent("x.jpg")
    try sideways(src)
    let taken = MediaFields.readImage(src).date
    #expect(taken != nil)
    for (type, ext) in Convert.formats.dropFirst() {
        let out = try await Convert.image(src, to: type, ext: ext)
        #expect(out.lastPathComponent == "x.\(ext)")
        let s = try #require(CGImageSourceCreateWithURL(out as CFURL, nil))
        #expect(CGImageSourceGetType(s) as String? == type.identifier)
        let p = try #require(CGImageSourceCopyPropertiesAtIndex(s, 0, nil)
            as? [CFString: Any])
        #expect(p[kCGImagePropertyPixelWidth] as? Int == 32, "\(ext)")
        #expect(p[kCGImagePropertyPixelHeight] as? Int == 64, "\(ext)")
        #expect((p[kCGImagePropertyOrientation] as? Int ?? 1) == 1, "\(ext)")
        #expect(MediaFields.readImage(out).date == taken, "\(ext)")
    }
    let again = try await Convert.image(src, to: .png, ext: "png")
    #expect(again.lastPathComponent == "x 2.png")
    #expect(FileManager.default.fileExists(atPath: src.path))
}

@Test func convertOffersOnlyOtherImageFormats() {
    func item(_ name: String, _ type: UTType?, folder: Bool = false)
        -> FileItem
    {
        FileItem(url: URL(fileURLWithPath: "/tmp/" + name), name: name,
                 isFolder: folder, isPackage: false, size: 0,
                 modified: .distantPast, type: type)
    }
    let jpeg = item("a.jpg", .jpeg)
    #expect(!Convert.can(jpeg, to: .jpeg))
    #expect(Convert.can(jpeg, to: .png))
    #expect(Convert.can(item("a.cr3", UTType("com.canon.cr3-raw-image")
        ?? .rawImage), to: .jpeg))
    #expect(!Convert.can(item("docs", .folder, folder: true), to: .jpeg))
    #expect(!Convert.can(item("a.mov", .quickTimeMovie), to: .jpeg))
}
