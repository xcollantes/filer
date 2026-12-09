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
    for _ in 0..<50 where model.entries.isEmpty {
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(model.selectedEntries.map(\.item.name) == ["b.jpg"])

    // Later refreshes keep a cleared selection cleared.
    model.selection = []
    try Data("d".utf8).write(to: dir.appendingPathComponent("d.jpg"))
    model.reload()
    for _ in 0..<50 where model.entries.count < 4 {
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(model.selection.isEmpty)
}
