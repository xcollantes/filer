import Testing
import Foundation
@testable import Filer

@Test @MainActor func openingAFolderSelectsTheFirstImage() async throws {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("filer-sel-\(UUID())")
    try FileManager.default.createDirectory(
        at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    for n in ["a.txt", "b.jpg", "c.jpg"] {
        try Data(n.utf8).write(to: dir.appendingPathComponent(n))
    }
    let model = BrowserModel(folder: dir)
    for _ in 0..<250 where model.entries.isEmpty {
        try await Task.sleep(for: .milliseconds(20))
    }
    // The first image in display order (newest added first).
    #expect(model.selectedEntries.map(\.item.name)
        == [model.entries.first { $0.item.isImage }!.item.name])
    #expect(model.selectedEntries.first?.item.name != "a.txt")

    // Later refreshes keep a cleared selection cleared.
    model.selection = []
    try Data("d".utf8).write(to: dir.appendingPathComponent("d.jpg"))
    model.reload()
    for _ in 0..<250 where model.entries.count < 4 {
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(model.selection.isEmpty)
}
