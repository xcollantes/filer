import AVFoundation
import ImageIO
import Testing
@testable import Filer

/// Ten frames at 10 fps: nine black, then one white.
private func clip(_ url: URL) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: 128, AVVideoHeightKey: 64,
    ])
    let pixels = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: input, sourcePixelBufferAttributes: nil)
    writer.add(input)
    #expect(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    for i in 0..<10 {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 128, 64, kCVPixelFormatType_32BGRA, nil,
                            &made)
        let b = try #require(made)
        CVPixelBufferLockBaseAddress(b, [])
        memset(CVPixelBufferGetBaseAddress(b), i == 9 ? 255 : 0,
               CVPixelBufferGetDataSize(b))
        CVPixelBufferUnlockBaseAddress(b, [])
        while !input.isReadyForMoreMediaData {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(pixels.append(b, withPresentationTime: CMTime(
            value: CMTimeValue(i), timescale: 10)))
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: 10, timescale: 10))
    await writer.finishWriting()
    #expect(writer.status == .completed)
}

@Test func lastFrameIsSavedBesideTheVideo() async throws {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("filer-lastframe-\(UUID())")
    try FileManager.default.createDirectory(
        at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let src = dir.appendingPathComponent("x.mov")
    try await clip(src)

    let out = try await LastFrame.save(src)
    #expect(out.lastPathComponent == "x last frame.png")
    #expect(try red(out) > 200, "the white last frame, not a black one")

    let again = try await LastFrame.save(src)
    #expect(again.lastPathComponent == "x last frame 2.png")
}

/// The top left red value of a saved 128 × 64 frame.
private func red(_ url: URL) throws -> UInt8 {
    let s = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    let img = try #require(CGImageSourceCreateImageAtIndex(s, 0, nil))
    #expect(img.width == 128 && img.height == 64)
    var px = [UInt8](repeating: 0, count: 4)
    let ctx = try #require(CGContext(
        data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return px[0]
}

@Test func currentFrameIsTheOneShowing() async throws {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("filer-frame-\(UUID())")
    try FileManager.default.createDirectory(
        at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let src = dir.appendingPathComponent("x.mov")
    try await clip(src)
    func at(_ t: Double) async throws -> URL {
        try await LastFrame.save(src, at: CMTime(seconds: t,
                                                 preferredTimescale: 600))
    }
    let middle = try await at(0.5)
    #expect(middle.lastPathComponent == "x @ 0m00s.png")
    #expect(try red(middle) < 50)
    #expect(try red(await at(0.95)) > 200)
    // Stopped at the very end, where no frame starts.
    let end = try await at(1)
    #expect(end.lastPathComponent == "x @ 0m01s.png")
    #expect(try red(end) > 200)
}

@Test @MainActor func shortClipsLoop() async throws {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("filer-loop-\(UUID())")
    try FileManager.default.createDirectory(
        at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let src = dir.appendingPathComponent("x.mov")
    try await clip(src)
    let player = AVPlayer(url: src), looper = Looper()
    looper.loop(player)
    var loops = 0, last = 0.0
    player.play()
    for _ in 0..<500 where loops < 2 {
        try await Task.sleep(for: .milliseconds(10))
        let now = player.currentTime().seconds
        if now < last - 0.5 { loops += 1 }
        last = now
    }
    #expect(loops == 2 && player.rate == 1)
    player.pause()
}
