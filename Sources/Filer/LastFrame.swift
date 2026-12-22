import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// File › Save Last Frame: a video's final picture as a PNG beside it.
nonisolated enum LastFrame {
    /// Writes "clip last frame.png" (numbered when taken), upright and at
    /// full size, and returns it.
    // shortcut: HDR video is saved as SDR.
    @concurrent static func save(_ url: URL) async throws -> URL {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video)
            .first else { throw CocoaError(.fileReadCorruptFile) }
        // The picture's own end: the sound may run longer.
        let end = try await track.load(.timeRange).end
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        // Just inside the end, where the last frame is still showing.
        let img = try await gen.image(
            at: end - CMTime(value: 1, timescale: 1000)).image
        let tmp = try MediaFields.scratch(for: url)
            .appendingPathComponent("frame.png")
        guard let dst = CGImageDestinationCreateWithURL(
            tmp as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(dst, img, nil)
        guard CGImageDestinationFinalize(dst) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return try Convert.place(
            tmp, beside: url, named: url.deletingPathExtension()
                .lastPathComponent + " last frame.png")
    }
}
