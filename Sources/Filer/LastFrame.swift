import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// File › Save Last Frame and Save Current Frame: one picture of a video
/// as a PNG beside it.
nonisolated enum LastFrame {
    /// Writes "clip last frame.png", or "clip @ 0m03s.png" for the frame
    /// showing at `time` (numbered when taken), upright and at full size,
    /// and returns it.
    // shortcut: HDR video is saved as SDR.
    @concurrent static func save(_ url: URL, at time: CMTime? = nil)
        async throws -> URL {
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
        let last = end - CMTime(value: 1, timescale: 1000)
        let img = try await gen.image(at: min(time ?? last, last)).image
        let tmp = try MediaFields.scratch(for: url)
            .appendingPathComponent("frame.png")
        guard let dst = CGImageDestinationCreateWithURL(
            tmp as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(dst, img, nil)
        guard CGImageDestinationFinalize(dst) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let suffix = time.map {
            let s = Int($0.seconds)
            return String(format: " @ %dm%02ds.png", s / 60, s % 60)
        } ?? " last frame.png"
        return try Convert.place(
            tmp, beside: url, named: url.deletingPathExtension()
                .lastPathComponent + suffix)
    }
}
