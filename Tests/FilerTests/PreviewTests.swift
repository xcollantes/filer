import AppKit
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import Filer

@MainActor private final class Seen { var size = CGSize.zero }

/// The side preview takes the picture's shape and stays under its height.
@Test(arguments: [(90, 160), (160, 90)])
@MainActor func previewTakesThePicturesShape(w: Int, h: Int) async throws {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("filer-shape-\(UUID()).png")
    defer { try? FileManager.default.removeItem(at: url) }
    let ctx = try #require(CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let dst = try #require(CGImageDestinationCreateWithURL(
        url as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dst, try #require(ctx.makeImage()), nil)
    #expect(CGImageDestinationFinalize(dst))

    let seen = Seen(), want = Double(w) / Double(h)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400,
                                              height: 600),
                          styleMask: [], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: ScrollView {
        Color.red
            .onGeometryChange(for: CGSize.self) { $0.size } action: {
                seen.size = $0
            }
            .modifier(OwnShape(item: Listing.item(url), maxHeight: 300))
    })
    window.orderBack(nil)
    defer { window.close() }
    func right() -> Bool {
        seen.size.height > 0
            && abs(seen.size.width / seen.size.height - want) < 0.02
    }
    for _ in 0..<500 where !right() {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(right(), "\(seen.size)")
    #expect(seen.size.height <= 301 && seen.size.width <= 401)
    #expect(seen.size.height > 299 || seen.size.width > 380, "fills its room")
}
