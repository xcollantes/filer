import Foundation
import ImageIO
import UniformTypeIdentifiers

/// File › Convert to JPEG / PNG / HEIC / TIFF: a copy beside the
/// original, upright, with its metadata.
nonisolated enum Convert {
    /// The Convert menu items' tags index this list.
    static let formats: [(type: UTType, ext: String)] = [
        (.jpeg, "jpg"), (.png, "png"), (.heic, "heic"), (.tiff, "tiff"),
    ]

    static func can(_ item: FileItem, to type: UTType) -> Bool {
        item.isImage && item.type?.conforms(to: type) == false
    }

    /// Writes the image at `url` as `type` beside it ("IMG_1.png", or
    /// "IMG_1 2.png" when taken) and returns the new file. RAW files are
    /// developed with ImageIO's defaults. The orientation is applied to
    /// the pixels, so every viewer shows it upright; EXIF, GPS, IPTC and
    /// XMP come along. Never overwrites.
    // shortcut: first frame only, 8-bit, drops HDR gain maps, and
    // transparency turns dark in JPEG; flatten onto white if logos need it.
    @concurrent static func image(_ url: URL, to type: UTType, ext: String)
        async throws -> URL
    {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil)
                as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int,
              let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: max(w, h),
              ] as CFDictionary)
        else { throw CocoaError(.fileReadCorruptFile) }
        let meta = CGImageSourceCopyMetadataAtIndex(src, 0, nil)
            .flatMap(CGImageMetadataCreateMutableCopy)
            ?? CGImageMetadataCreateMutable()
        // The pixels are upright now, and the old size may be swapped.
        CGImageMetadataSetValueMatchingImageProperty(
            meta, kCGImagePropertyTIFFDictionary,
            kCGImagePropertyTIFFOrientation, 1 as CFNumber)
        for path in ["exif:PixelXDimension", "exif:PixelYDimension"] {
            CGImageMetadataRemoveTagWithPath(meta, nil, path as CFString)
        }
        let tmp = try MediaFields.scratch(for: url)
            .appendingPathComponent("converted." + ext)
        guard let dst = CGImageDestinationCreateWithURL(
            tmp as CFURL, type.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImageAndMetadata(dst, img, meta, [
            kCGImageDestinationLossyCompressionQuality: 0.9,
        ] as CFDictionary)
        guard CGImageDestinationFinalize(dst) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let dir = url.deletingLastPathComponent()
        let taken = Set((try? FileManager.default
            .contentsOfDirectory(atPath: dir.path)) ?? [])
        let name = FileOps.uniqueNames(
            [url.deletingPathExtension().lastPathComponent + "." + ext],
            taken: taken)[0]
        let out = dir.appendingPathComponent(name)
        try FileOps.move(tmp, to: out)
        return out
    }
}
