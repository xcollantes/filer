import Foundation
import ImageIO
import UniformTypeIdentifiers

/// File › Image › Convert to JPEG / PNG / HEIC / TIFF: a copy beside the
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
    /// XMP come along. With a `mark`, it is drawn on and the name gains
    /// " watermark" ("IMG_1 watermark.jpg"). Never overwrites.
    // shortcut: first frame only, 8-bit, drops HDR gain maps, and
    // transparency turns dark in JPEG (a converted or watermarked PNG
    // logo too); flatten onto white if logos need it.
    @concurrent static func image(_ url: URL, to type: UTType, ext: String,
                                  mark: Watermark? = nil) async throws -> URL
    {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil)
                as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int,
              let upright = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: max(w, h),
              ] as CFDictionary)
        else { throw CocoaError(.fileReadCorruptFile) }
        let img = try mark?.draw(on: upright) ?? upright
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
        return try place(tmp, beside: url, named: url.deletingPathExtension()
            .lastPathComponent + (mark == nil ? "" : " watermark")
            + "." + ext)
    }

    /// Moves a finished `tmp` next to `url` as `name`, numbered when taken.
    static func place(_ tmp: URL, beside url: URL, named name: String) throws
        -> URL
    {
        let dir = url.deletingLastPathComponent()
        let taken = Set((try? FileManager.default
            .contentsOfDirectory(atPath: dir.path)) ?? [])
        let out = dir.appendingPathComponent(
            FileOps.uniqueNames([name], taken: taken)[0])
        try FileOps.move(tmp, to: out)
        return out
    }
}
