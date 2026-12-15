import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Filer

/// A solid `w`×`h` image of `color`, with a date taken.
private func solid(_ url: URL, _ type: UTType, w: Int, h: Int,
                   _ color: CGColor) throws
{
    let ctx = try #require(CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    ctx.setFillColor(color)
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    let dst = try #require(CGImageDestinationCreateWithURL(
        url as CFURL, type.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dst, try #require(ctx.makeImage()), [
        kCGImagePropertyExifDictionary: [
            kCGImagePropertyExifDateTimeOriginal: "2024:05:06 07:08:09",
        ],
    ] as CFDictionary)
    #expect(CGImageDestinationFinalize(dst))
}

/// The mean red, green and blue (0–255) of `rect`, y from the top.
private func mean(_ url: URL, _ rect: CGRect) throws
    -> (r: Double, g: Double, b: Double)
{
    let s = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    let img = try #require(CGImageSourceCreateImageAtIndex(s, 0, nil))
    let ctx = try #require(CGContext(
        data: nil, width: img.width, height: img.height,
        bitsPerComponent: 8, bytesPerRow: img.width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width,
                             height: img.height))
    let px = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
    var sum = (0.0, 0.0, 0.0)
    for y in Int(rect.minY)..<Int(rect.maxY) {
        for x in Int(rect.minX)..<Int(rect.maxX) {
            let i = (y * img.width + x) * 4
            sum.0 += Double(px[i])
            sum.1 += Double(px[i + 1])
            sum.2 += Double(px[i + 2])
        }
    }
    let n = Double(rect.width * rect.height)
    return (sum.0 / n, sum.1 / n, sum.2 / n)
}

private let corner = CGRect(x: 200, y: 160, width: 200, height: 40)
private let topLeft = CGRect(x: 0, y: 0, width: 120, height: 40)
private let gray = CGColor(gray: 0.5, alpha: 1)

@Test func textWatermarkGoesOnACopyInTheBottomRightCorner() async throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let src = dir.appendingPathComponent("x.jpg")
    try solid(src, .jpeg, w: 400, h: 200, gray)
    let taken = MediaFields.readImage(src).date
    #expect(taken != nil)
    let before = try mean(src, corner).r

    let white = try await Convert.image(
        src, to: .jpeg, ext: "jpg", mark: .text("© Filer 2026", white: true))
    #expect(white.lastPathComponent == "x watermark.jpg")
    let s = try #require(CGImageSourceCreateWithURL(white as CFURL, nil))
    let p = try #require(CGImageSourceCopyPropertiesAtIndex(s, 0, nil)
        as? [CFString: Any])
    #expect(p[kCGImagePropertyPixelWidth] as? Int == 400)
    #expect(p[kCGImagePropertyPixelHeight] as? Int == 200)
    #expect(MediaFields.readImage(white).date == taken)
    #expect(try mean(white, corner).r > before + 2)
    #expect(abs(try mean(white, topLeft).r - mean(src, topLeft).r) < 1)

    let black = try await Convert.image(
        src, to: .jpeg, ext: "jpg", mark: .text("© Filer 2026", white: false))
    #expect(black.lastPathComponent == "x watermark 2.jpg")
    #expect(try mean(black, corner).r < before - 2)
    #expect(FileManager.default.fileExists(atPath: src.path))
}

@Test func biggerTextSizeCoversMoreOfThePhoto() async throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let src = dir.appendingPathComponent("x.png")
    try solid(src, .png, w: 800, h: 400, gray)
    let half = CGRect(x: 0, y: 200, width: 800, height: 200)
    var brightness: [Double] = []
    for (_, size) in Watermark.sizes {
        let out = try await Convert.image(src, to: .png, ext: "png",
            mark: .text("WM", white: true, size: size))
        brightness.append(try mean(out, half).r)
    }
    #expect(brightness == brightness.sorted())
    #expect(Set(brightness).count == Watermark.sizes.count)
}

@Test func imageWatermarkStampsTheLogo() async throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let src = dir.appendingPathComponent("x.png")
    try solid(src, .png, w: 400, h: 200, gray)
    let logo = dir.appendingPathComponent("logo.png")
    try solid(logo, .png, w: 40, h: 20, CGColor(red: 1, green: 0, blue: 0,
                                                alpha: 1))
    let out = try await Convert.image(src, to: .png, ext: "png",
                                      mark: .image(logo))
    #expect(out.lastPathComponent == "x watermark.png")
    let c = try mean(out, CGRect(x: 300, y: 150, width: 100, height: 50))
    #expect(c.r - c.g > 20)
    #expect(abs(try mean(out, topLeft).r - mean(src, topLeft).r) < 1)
}

@Test func unreadableLogoThrowsAndWritesNothing() async throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let src = dir.appendingPathComponent("x.jpg")
    try solid(src, .jpeg, w: 400, h: 200, gray)
    let logo = dir.appendingPathComponent("logo.txt")
    try Data("not an image".utf8).write(to: logo)
    await #expect(throws: (any Error).self) {
        try await Convert.image(src, to: .jpeg, ext: "jpg",
                                mark: .image(logo))
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path)
        .sorted() == ["logo.txt", "x.jpg"])
}

@Test func watermarkKeepsTheFormatConvertCanWriteElseJPEG() {
    func item(_ name: String, _ type: UTType?) -> FileItem {
        FileItem(url: URL(fileURLWithPath: "/tmp/" + name), name: name,
                 isFolder: false, isPackage: false, size: 0,
                 modified: .distantPast, type: type)
    }
    func format(_ name: String, _ type: UTType?) -> String {
        let f = Watermark.format(for: item(name, type))
        return f.type.identifier + " " + f.ext
    }
    #expect(format("a.JPG", .jpeg) == "public.jpeg JPG")
    #expect(format("a.png", .png) == "public.png png")
    #expect(format("a.heic", .heic) == "public.heic heic")
    #expect(format("a.tif", .tiff) == "public.tiff tif")
    #expect(format("a.cr3", UTType("com.canon.cr3-raw-image")
        ?? .rawImage) == "public.jpeg jpg")
    #expect(format("a.gif", .gif) == "public.jpeg jpg")
}
