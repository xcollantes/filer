import AppKit
import Testing
@testable import Filer

private func board() -> NSPasteboard {
    NSPasteboard(name: .init("filer-test-\(UUID().uuidString)"))
}

@Test func pasteMovesOnlyWhileTheCutIsCurrent() {
    #expect(Clip.shouldMove(changeCount: 5, cutCount: 5, forceMove: false))
    #expect(!Clip.shouldMove(changeCount: 6, cutCount: 5, forceMove: false))
    #expect(!Clip.shouldMove(changeCount: 5, cutCount: nil,
                             forceMove: false))
    #expect(Clip.shouldMove(changeCount: 9, cutCount: nil, forceMove: true))
}

@Test func copyWritesFileURLsThatReadBack() {
    let pb = board()
    defer { pb.releaseGlobally() }
    let urls = [URL(fileURLWithPath: "/tmp/a.jpg"),
                URL(fileURLWithPath: "/tmp/b.CR3")]
    let count = Clip.write(urls, to: pb)
    #expect(count == pb.changeCount)
    #expect(Clip.hasFiles(pb))
    #expect(Clip.fileURLs(pb) == urls)
}

@Test func pastedImageBytesAreSavedUnchanged() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 3, pixelsHigh: 2,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
        bitsPerPixel: 0)!
    let png = rep.representation(using: .png, properties: [:])!
    let pb = board()
    defer { pb.releaseGlobally() }
    pb.clearContents()
    pb.setData(png, forType: .png)
    #expect(!Clip.hasFiles(pb))
    #expect(Clip.hasImage(pb))
    let saved = try #require(try Clip.saveImage(from: pb, into: dir))
    #expect(saved.pathExtension == "png")
    #expect(saved.lastPathComponent.hasPrefix("Pasted Image "))
    #expect(try Data(contentsOf: saved) == png)
}

@Test func tiffIsPastedAsPNG() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let image = NSImage(size: NSSize(width: 4, height: 4))
    image.lockFocus()
    NSColor.red.setFill()
    NSRect(x: 0, y: 0, width: 4, height: 4).fill()
    image.unlockFocus()
    let pb = board()
    defer { pb.releaseGlobally() }
    pb.clearContents()
    pb.setData(image.tiffRepresentation!, forType: .tiff)
    let saved = try #require(try Clip.saveImage(from: pb, into: dir))
    #expect(saved.pathExtension == "png")
    #expect(NSImage(contentsOf: saved) != nil)
}

@Test func dropRules() {
    let a = URL(fileURLWithPath: "/v/photos/a.jpg")
    let folder = URL(fileURLWithPath: "/v/photos/sub")
    let dest = URL(fileURLWithPath: "/v/other")
    typealias R = DropRules
    #expect(R.operation([a], into: dest, option: false, command: false,
                        sameVolume: true) == .move)
    #expect(R.operation([a], into: dest, option: false, command: false,
                        sameVolume: false) == .copy)
    #expect(R.operation([a], into: dest, option: true, command: false,
                        sameVolume: true) == .copy)
    #expect(R.operation([a], into: dest, option: false, command: true,
                        sameVolume: false) == .move)
    // A folder never goes into itself or its own subfolder.
    #expect(R.operation([folder], into: folder, option: false,
                        command: false, sameVolume: true) == nil)
    #expect(R.operation([folder], into: folder.appendingPathComponent("x"),
                        option: true, command: false, sameVolume: true)
        == nil)
    // Moving into the folder it is already in does nothing.
    #expect(R.operation([a], into: a.deletingLastPathComponent(),
                        option: false, command: false, sameVolume: true)
        == nil)
    #expect(R.operation([a], into: a.deletingLastPathComponent(),
                        option: true, command: false, sameVolume: true)
        == .copy)
}
