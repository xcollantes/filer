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
    let s = try #require(CGImageSourceCreateWithURL(out as CFURL, nil))
    let img = try #require(CGImageSourceCreateImageAtIndex(s, 0, nil))
    #expect(img.width == 128 && img.height == 64)
    var px = [UInt8](repeating: 0, count: 4)
    let ctx = try #require(CGContext(
        data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    #expect(px[0] > 200, "the white last frame, not a black one")

    let again = try await LastFrame.save(src)
    #expect(again.lastPathComponent == "x last frame 2.png")
}
