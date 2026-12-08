import Foundation
import Testing
@testable import Filer

/// Relative path → file contents ("/" suffix marks folders).
private func tree(_ root: URL) -> [String: String] {
    var out: [String: String] = [:]
    let en = FileManager.default.enumerator(atPath: root.path)
    while let rel = en?.nextObject() as? String {
        let url = root.appendingPathComponent(rel)
        var dir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &dir)
        out[rel] = dir.boolValue ? "/"
            : (try? String(contentsOf: url, encoding: .utf8)) ?? "?"
    }
    return out
}

private func write(_ root: URL, _ files: [String: String]) throws {
    for (rel, text) in files {
        let url = root.appendingPathComponent(rel)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
}

/// Removes anything a test left in the real Trash.
private func emptyTrash(_ changes: [Change]) {
    for case .trashed(_, let t) in changes {
        try? FileManager.default.removeItem(at: t)
    }
}

@Test func uniqueNamesAreSetAware() {
    #expect(FileOps.uniqueNames(["a.jpg"], taken: ["a.jpg"]) == ["a 2.jpg"])
    #expect(FileOps.uniqueNames(["a.jpg"], taken: ["b.jpg"]) == ["a.jpg"])
    #expect(FileOps.uniqueNames(
        ["IMG_1.CR3", "IMG_1.JPG"],
        taken: ["IMG_1.CR3", "IMG_1.JPG", "IMG_1 2.JPG"])
        == ["IMG_1 3.CR3", "IMG_1 3.JPG"])
    #expect(FileOps.uniqueNames(["a 2.jpg"], taken: ["a 2.jpg"])
        == ["a 3.jpg"])
    #expect(FileOps.uniqueNames(["Folder"], taken: ["Folder"])
        == ["Folder 2"])
}

@Test func planNamesResolvesConflictsPerSet() {
    let groups = [["IMG_1.CR3", "IMG_1.JPG"], ["b.png"], ["c.txt"]]
    let taken: Set = ["IMG_1.JPG", "b.png", "c.txt"]
    var asked: [String] = []
    let plan = FileOps.planNames(groups, taken: taken) { name in
        asked.append(name)
        return name == "IMG_1.CR3" ? .keepBoth
            : name == "b.png" ? .replace : .skip
    }
    #expect(asked == ["IMG_1.CR3", "b.png", "c.txt"])
    #expect(plan[0]?.names == ["IMG_1 2.CR3", "IMG_1 2.JPG"])
    #expect(plan[0]?.replace == [])
    #expect(plan[1]?.names == ["b.png"])
    #expect(plan[1]?.replace == ["b.png"])
    #expect(plan[2] == nil)
}

@Test func moveThenUndoRestoresTheTree() throws {
    let root = try tempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    try write(root, ["a.jpg": "A", "dest/x.txt": "X", "sub/b.txt": "B"])
    let before = tree(root)
    let changes = try [
        FileOps.move(root.appendingPathComponent("a.jpg"),
                     to: root.appendingPathComponent("dest/a.jpg")),
        FileOps.move(root.appendingPathComponent("sub"),
                     to: root.appendingPathComponent("dest/sub")),
    ]
    #expect(tree(root)["dest/sub/b.txt"] == "B")
    let inverse = try FileOps.revert(changes)
    #expect(tree(root) == before)
    _ = try FileOps.revert(inverse)  // redo
    #expect(tree(root)["dest/a.jpg"] == "A")
}

@Test func moveNeverOverwrites() throws {
    let root = try tempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    try write(root, ["a.jpg": "A", "b.jpg": "B"])
    #expect(throws: (any Error).self) {
        try FileOps.move(root.appendingPathComponent("a.jpg"),
                         to: root.appendingPathComponent("b.jpg"))
    }
    #expect(tree(root) == ["a.jpg": "A", "b.jpg": "B"])
}

@Test func renameChangesCaseOnly() throws {
    let root = try tempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    try write(root, ["a.jpg": "A"])
    let c = try FileOps.move(root.appendingPathComponent("a.jpg"),
                             to: root.appendingPathComponent("A.jpg"))
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path)
        == ["A.jpg"])
    _ = try FileOps.revert([c])
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path)
        == ["a.jpg"])
}

@Test func trashThenUndoUsesTheRealTrash() throws {
    let root = try tempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    try write(root, ["keep.txt": "K", "gone.jpg": "G"])
    let before = tree(root)
    let c = try FileOps.trash(root.appendingPathComponent("gone.jpg"))
    guard case .trashed(_, let t) = c else { Issue.record(); return }
    #expect(FileManager.default.fileExists(atPath: t.path))
    #expect(FileOps.putBackPath(t) == root.appendingPathComponent(
        "gone.jpg").path)
    #expect(tree(root) == ["keep.txt": "K"])
    let inverse = try FileOps.revert([c])
    #expect(tree(root) == before)
    // Redo re-trashes; clean up the real Trash afterwards.
    let redo = try FileOps.revert(inverse)
    #expect(tree(root) == ["keep.txt": "K"])
    for case .moved(_, let to) in redo {
        try? FileManager.default.removeItem(at: to)
    }
}

@Test func undoingACreationTrashesIt() throws {
    let root = try tempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = try FileOps.newFolder(in: root)
    #expect(folder.lastPathComponent == "untitled folder")
    #expect(try FileOps.newFolder(in: root).lastPathComponent
        == "untitled folder 2")
    let inverse = try FileOps.revert([.created(folder)])
    #expect(!FileManager.default.fileExists(atPath: folder.path))
    emptyTrash(inverse)
}

@Test func copyEngineClonesAFolderAndNeverOverwrites() async throws {
    let root = try tempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    try write(root, ["src/a.txt": "A", "src/deep/b.txt": "B", "dst": "D"])
    let p = CopyProgress()
    try await CopyEngine.copy(root.appendingPathComponent("src"),
                              to: root.appendingPathComponent("out"),
                              progress: p)
    #expect(tree(root)["out/deep/b.txt"] == "B")
    await #expect(throws: (any Error).self) {
        try await CopyEngine.copy(root.appendingPathComponent("src"),
                                  to: root.appendingPathComponent("dst"),
                                  progress: CopyProgress())
    }
    #expect(tree(root)["dst"] == "D")
}

@Test func copyProgressOnlyGrowsAndCancelLeavesNothing() async throws {
    let root = try tempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let src = root.appendingPathComponent("big.bin")
    let size = 128 << 20
    try Data(count: size).write(to: src)

    let p = CopyProgress()
    let sampler = Task { @concurrent in
        var s: [Int64] = []
        while !Task.isCancelled {
            s.append(p.done)
            try? await Task.sleep(for: .milliseconds(1))
        }
        return s
    }
    try await CopyEngine.copy(src, to: root.appendingPathComponent("c.bin"),
                              progress: p, clone: false)
    sampler.cancel()
    let samples = await sampler.value
    #expect(samples.count > 1)
    #expect(samples == samples.sorted())
    #expect(p.done == size)

    let p2 = CopyProgress()
    let canceller = Task { @concurrent in
        while p2.done < 1 << 20, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(1))
        }
        p2.cancel()
    }
    let dst = root.appendingPathComponent("cancelled.bin")
    await #expect(throws: CancellationError.self) {
        try await CopyEngine.copy(src, to: dst, progress: p2, clone: false)
    }
    canceller.cancel()
    #expect(!FileManager.default.fileExists(atPath: dst.path))
    let left = try src.resourceValues(forKeys: [.fileSizeKey]).fileSize
    #expect(left == size)
}

@Test func sharedUndoManagerUndoesAndRedoesAMove() throws {
    let root = try tempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    try write(root, ["a.jpg": "A", "dest/x.txt": "X"])
    let before = tree(root)
    let um = Undo.manager
    um.groupsByEvent = false
    defer { um.groupsByEvent = true; um.removeAllActions() }
    um.beginUndoGrouping()
    Undo.record([try FileOps.move(root.appendingPathComponent("a.jpg"),
                                  to: root.appendingPathComponent(
                                      "dest/a.jpg"))], name: "Move")
    um.endUndoGrouping()
    #expect(um.undoActionName == "Move")
    um.undo()
    #expect(tree(root) == before)
    #expect(um.canRedo)
    um.redo()
    #expect(tree(root)["dest/a.jpg"] == "A")
}
