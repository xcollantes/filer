import AppKit
import Testing
@testable import Filer

@Test func settingsFileRoundTripsAsJSON() throws {
    var f = SettingsFile()
    let none: Shortcut? = nil
    let copyPath: Shortcut? = Shortcut(key: "c", mods: [.command, .shift])
    f.shortcuts = ["Edit/Copy Path": copyPath, "Go/Applications": none]
    f.favorites = ["/Applications"]
    f.settings = ["blurImages": .bool(true), "imageEditor": .text("/x.app")]
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("filer-settings-\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: url) }
    try f.write(url)
    #expect(try SettingsFile.read(url) == f)
    // Readable: a cleared shortcut is an explicit null.
    let text = try String(contentsOf: url, encoding: .utf8)
    #expect(text.contains("\"Go\\/Applications\" : null"))
}

@Test func settingsFileFromAnotherAppIsRefused() throws {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("filer-other-\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: url) }
    let json = #"{"app":"Other","version":1,"shortcuts":{},"#
        + #""favorites":[],"quickMove":[],"settings":{}}"#
    try Data(json.utf8).write(to: url)
    #expect(throws: (any Error).self) { try SettingsFile.read(url) }
}

@Test @MainActor func importSkipsGoneCommandsAndResolvesClashes() throws {
    let suite = "filer-test-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = Shortcuts(store: defaults)
    let cut = try #require(Command.all.first { $0.title == "Cut" })
    let copy = try #require(Command.all.first { $0.title == "Copy" })
    // A command renamed or removed since the export, and Copy taking ⌘X.
    let skipped = store.replace(with: [
        "Edit/Old Command": Shortcut(key: "q", mods: .command),
        copy.id: cut.fallback,
    ])
    #expect(skipped == ["Edit/Old Command"])
    #expect(store.shortcut(for: copy) == cut.fallback)
    #expect(store.shortcut(for: cut) == nil)
    // Commands not in the file keep their defaults.
    let paste = try #require(Command.all.first { $0.title == "Paste" })
    #expect(store.shortcut(for: paste) == paste.fallback)
}
