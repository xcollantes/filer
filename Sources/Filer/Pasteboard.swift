import AppKit
import UniformTypeIdentifiers

/// Cut / copy / paste decisions. Menu validation only looks at types and
/// the change count; contents are read inside `paste:` alone, so macOS
/// never shows its paste-privacy prompt.
enum Clip {
    /// The pasteboard change count right after our ⌘X, and what was cut.
    static var cut: (count: Int, urls: [URL])?

    static let imageTypes: [(NSPasteboard.PasteboardType, String)] = [
        (.png, "png"), (.init(UTType.jpeg.identifier), "jpg"),
        (.init(UTType.heic.identifier), "heic"), (.tiff, "png"),
    ]

    @discardableResult
    static func write(_ urls: [URL], to pb: NSPasteboard = .general) -> Int {
        pb.clearContents()
        pb.writeObjects(urls.map { $0 as NSURL })
        return pb.changeCount
    }

    static func shouldMove(changeCount: Int, cutCount: Int?,
                           forceMove: Bool) -> Bool
    {
        forceMove || cutCount == changeCount
    }

    /// URLs currently cut (for dimming), if the cut is still current.
    static var cutURLs: Set<URL> {
        guard let cut, cut.count == NSPasteboard.general.changeCount
        else { return [] }
        return Set(cut.urls)
    }

    static func hasFiles(_ pb: NSPasteboard = .general) -> Bool {
        pb.types?.contains(.fileURL) ?? false
    }

    static func hasImage(_ pb: NSPasteboard = .general) -> Bool {
        let types = pb.types ?? []
        return imageTypes.contains { types.contains($0.0) }
    }

    static func fileURLs(_ pb: NSPasteboard = .general) -> [URL] {
        pb.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true,
        ]) as? [URL] ?? []
    }

    /// Saves pasted image bytes unchanged (TIFF becomes PNG) as
    /// "Pasted Image <date>.<ext>".
    static func saveImage(from pb: NSPasteboard, into dir: URL) throws
        -> URL?
    {
        let types = pb.types ?? []
        guard let (type, ext) = imageTypes.first(where: {
            types.contains($0.0)
        }), var data = pb.data(forType: type) else { return nil }
        if type == .tiff {
            guard let png = NSBitmapImageRep(data: data)?
                .representation(using: .png, properties: [:])
            else { return nil }
            data = png
        }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let taken = Set((try? FileManager.default
            .contentsOfDirectory(atPath: dir.path)) ?? [])
        let name = FileOps.uniqueNames(
            ["Pasted Image \(f.string(from: Date())).\(ext)"],
            taken: taken)[0]
        let url = dir.appendingPathComponent(name)
        try data.write(to: url, options: .withoutOverwriting)
        return url
    }

    static func copyPaths(_ urls: [URL]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(urls.map(\.path).joined(separator: "\n"),
                     forType: .string)
    }
}

/// What a drop does: ⌥ copies, ⌘ moves, otherwise the same volume
/// moves and another volume copies.
enum DropRules {
    enum Op { case copy, move }

    static func operation(_ sources: [URL], into dest: URL, option: Bool,
                          command: Bool, sameVolume: Bool) -> Op?
    {
        let d = dest.standardizedFileURL.path
        for s in sources.map({ $0.standardizedFileURL.path }) {
            if d == s || d.hasPrefix(s + "/") { return nil }
        }
        let op: Op = option ? .copy : command ? .move
            : sameVolume ? .move : .copy
        let allHere = sources.allSatisfy {
            $0.deletingLastPathComponent().standardizedFileURL.path == d
        }
        return op == .move && allHere ? nil : op
    }

    /// The operation for a drop from `info` onto `dest`, using the
    /// modifier keys held right now.
    static func operation(_ sources: [URL], into dest: URL) -> Op? {
        let mods = NSEvent.modifierFlags
        let same = sources.first.map { Transfer.sameVolume($0, dest) }
        return operation(sources, into: dest, option: mods.contains(.option),
                         command: mods.contains(.command),
                         sameVolume: same ?? true)
    }

    /// Performs a drop of `urls` into `dest`; false if refused.
    @discardableResult
    static func perform(_ urls: [URL], into dest: URL) -> Bool {
        guard let op = operation(urls, into: dest) else { return false }
        Task {
            await Transfer.run(FileSets.groupURLs(urls), to: dest,
                               move: op == .move)
        }
        return true
    }
}
