import AVFoundation

/// Reading and writing `MediaFields` in MOV and MP4.
nonisolated extension MediaFields {
    /// QuickTime keys written per field; the common key finds the old
    /// value in any format (MP4 stores 3GPP user data instead).
    private static func keys(_ f: Field)
        -> (write: AVMetadataIdentifier?, common: [AVMetadataKey])
    {
        switch f {
        case .description: (.quickTimeMetadataDescription,
                            [.commonKeyDescription])
        case .title: (.quickTimeMetadataTitle, [.commonKeyTitle])
        case .keywords: (.quickTimeMetadataKeywords, [.commonKeySubject])
        case .creator: (.quickTimeMetadataAuthor,
                        [.commonKeyAuthor, .commonKeyCreator,
                         .commonKeyArtist])
        case .copyright: (.quickTimeMetadataCopyright,
                          [.commonKeyCopyrights])
        case .date: (.quickTimeMetadataCreationDate,
                     [.commonKeyCreationDate])
        case .location: (nil, [.commonKeyLocation])
        }
    }

    static func readVideo(_ url: URL) async -> MediaFields {
        let items = (try? await AVURLAsset(url: url).load(.commonMetadata))
            ?? []
        func first(_ f: Field) async -> AVMetadataItem? {
            keys(f).common.lazy.compactMap {
                AVMetadataItem.metadataItems(from: items, withKey: $0,
                                             keySpace: .common).first
            }.first
        }
        func text(_ f: Field) async -> String {
            guard let item = await first(f) else { return "" }
            return (try? await item.load(.stringValue)) ?? ""
        }
        var f = MediaFields()
        f.description = await text(.description)
        f.title = await text(.title)
        f.keywords = await text(.keywords)
        f.keywords = f.keywordList.joined(separator: ", ")
        f.creator = await text(.creator)
        f.copyright = await text(.copyright)
        if let item = await first(.date) {
            let s = await text(.date)
            f.date = (try? await item.load(.dateValue)) ?? date(s)
        }
        f.hasLocation = await first(.location) != nil
        return f
    }

    /// Passthrough export (no re-encode) with the edited metadata, shown
    /// in the toolbar HUD; then swapped in like a photo.
    @MainActor static func writeVideo(_ f: MediaFields, _ changed: [Field],
                                      _ url: URL) async throws -> Change
    {
        let asset = AVURLAsset(url: url)
        let drop = Set(changed.flatMap { keys($0).common })
        var items: [AVMetadataItem] = []
        for item in try await asset.load(.metadata) {
            if item.commonKey.map(drop.contains) != true {
                items.append(item)
            }
        }
        let iso = ISO8601DateFormatter()
        iso.timeZone = .current
        for field in changed {
            guard let id = keys(field).write else { continue }
            let value = field == .date ? f.date.map(iso.string) ?? ""
                : field == .keywords ? f.keywordList.joined(separator: ",")
                : f.value(field)
            guard !value.isEmpty else { continue }
            let item = AVMutableMetadataItem()
            item.identifier = id
            item.value = value as NSString
            item.extendedLanguageTag = "und"
            items.append(item)
        }
        guard let session = AVAssetExportSession(
            asset: asset, presetName: AVAssetExportPresetPassthrough)
        else { throw CocoaError(.fileWriteUnknown) }
        session.metadata = items
        let tmp = try scratch(for: url)
            .appendingPathComponent(url.lastPathComponent)
        let type: AVFileType = url.pathExtension.lowercased() == "mp4"
            ? .mp4 : .mov
        let job = Job(title: "Saving \(url.lastPathComponent)", total: 100)
        Jobs.shared.running.append(job)
        defer { Jobs.shared.running.removeAll { $0 === job } }
        let export = Task { try await session.export(to: tmp, as: type) }
        let watch = Task {
            for await case .exporting(let p) in
                session.states(updateInterval: 0.1)
            {
                job.progress.setCurrent(Int64(p.fractionCompleted * 100))
                if job.progress.isCancelled { export.cancel() }
            }
        }
        defer { watch.cancel() }
        try await export.value
        try check(await readVideo(tmp), f, changed)
        return try replace(url, with: tmp)
    }
}
